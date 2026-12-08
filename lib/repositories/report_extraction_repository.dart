import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ReportExtractionRepository {
  SupabaseClient get client => Supabase.instance.client;

  static const String bucketName = 'careflow-reports';

  /// Loads unified medical reports for [patientId] by merging
  /// `careflow_report_extractions` and `careflow_reports`, injecting fresh
  /// signed URLs from Supabase Storage `careflow-reports`.
  Future<List<Map<String, dynamic>>> listReports({
    required String patientId,
  }) async {
    final extractionsFuture = client
        .from('careflow_report_extractions')
        .select()
        .eq('patient_id', patientId)
        .order('report_date', ascending: false);

    List<Map<String, dynamic>> reportsMeta = [];
    try {
      final rawMeta = await client
          .from('careflow_reports')
          .select()
          .eq('patient_id', patientId)
          .order('report_date', ascending: false);
      reportsMeta = List<Map<String, dynamic>>.from(rawMeta);
    } catch (_) {}

    List<Map<String, dynamic>> extractions = [];
    try {
      final rawExt = await extractionsFuture;
      extractions = List<Map<String, dynamic>>.from(rawExt);
    } catch (_) {}

    final metaById = <String, Map<String, dynamic>>{};
    final metaByPath = <String, Map<String, dynamic>>{};
    for (final m in reportsMeta) {
      final id = m['id']?.toString() ?? '';
      if (id.isNotEmpty) metaById[id] = m;
      final path = m['storage_path']?.toString() ?? '';
      if (path.isNotEmpty) metaByPath[path] = m;
    }

    final seenReportIds = <String>{};
    final seenPaths = <String>{};
    final unified = <Map<String, dynamic>>[];

    for (final ext in extractions) {
      final row = Map<String, dynamic>.from(ext);
      final reportId = row['report_id']?.toString() ?? '';
      final storagePath = row['storage_path']?.toString() ?? '';
      final linkedMeta = (reportId.isNotEmpty ? metaById[reportId] : null) ??
          (storagePath.isNotEmpty ? metaByPath[storagePath] : null);

      if (linkedMeta != null) {
        row['report_id'] ??= linkedMeta['id'];
        row['title'] ??= linkedMeta['title'];
        row['consultation_id'] ??= linkedMeta['consultation_id'];
        row['mime_type'] ??= linkedMeta['mime_type'];
        row['file_size'] ??= linkedMeta['file_size'];
        row['file_url'] ??= linkedMeta['file_url'];
      }
      if (reportId.isNotEmpty) seenReportIds.add(reportId);
      if (storagePath.isNotEmpty) seenPaths.add(storagePath);
      if (linkedMeta?['id'] != null) {
        seenReportIds.add(linkedMeta!['id'].toString());
      }
      unified.add(row);
    }

    // Include any careflow_reports rows that do not have an extraction row yet
    for (final m in reportsMeta) {
      final id = m['id']?.toString() ?? '';
      final path = m['storage_path']?.toString() ?? '';
      final extId = m['extraction_id']?.toString() ?? '';
      if (seenReportIds.contains(id) ||
          (path.isNotEmpty && seenPaths.contains(path)) ||
          (extId.isNotEmpty && unified.any((u) => u['id']?.toString() == extId))) {
        continue;
      }
      unified.add({
        'id': id,
        'report_id': id,
        'patient_id': m['patient_id'],
        'consultation_id': m['consultation_id'],
        'clinic_id': m['clinic_id'],
        'doctor_id': m['doctor_id'],
        'title': m['title'],
        'file_name': m['file_name'] ?? m['title'] ?? 'Medical Report',
        'storage_path': m['storage_path'],
        'mime_type': m['mime_type'],
        'file_url': m['file_url'],
        'file_size': m['file_size'],
        'report_date': m['report_date'],
        'report_type': m['report_type'] ?? 'Medical Report',
        'plain_summary': m['description'] ?? '',
        'extracted_metrics': const <Map<String, dynamic>>[],
        'flagged_findings': const <String>[],
        'created_at': m['created_at'],
      });
    }

    // Generate fresh signed URLs for Storage paths cleanly
    for (final item in unified) {
      final path = item['storage_path']?.toString() ?? '';
      if (path.isNotEmpty) {
        try {
          item['signed_url'] =
              await client.storage.from(bucketName).createSignedUrl(path, 3600);
        } catch (_) {}
      }
    }

    unified.sort((a, b) {
      final dateA = (a['report_date'] ?? a['created_at'] ?? '').toString();
      final dateB = (b['report_date'] ?? b['created_at'] ?? '').toString();
      return dateB.compareTo(dateA);
    });

    return unified;
  }

  Future<Map<String, String>?> _authHeaders() async {
    if (client.accessToken != null) return null;
    var session = client.auth.currentSession;
    if (session == null) {
      throw const AuthException('Please sign in again before uploading reports.');
    }
    if (session.isExpired && session.refreshToken != null) {
      final refreshed = await client.auth.refreshSession();
      session = refreshed.session ?? session;
    }
    return {'Authorization': 'Bearer ${session.accessToken}'};
  }

  /// Atomically uploads report binary to `careflow-reports` (${patientId}/...),
  /// analyzes it via `careflow-analyze-report`, and verifies Stage 4 Storage
  /// and PostgreSQL persistence before returning.
  Future<Map<String, dynamic>> uploadAndAnalyzeReport({
    required String patientId,
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? clinicId,
    String? doctorId,
    String? appointmentId,
    String? consultationId,
  }) async {
    if (bytes.isEmpty) {
      throw Exception('Selected report file is empty.');
    }

    final invokeHeaders = await _authHeaders();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final cleanFileName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    // Matches storage.objects RLS: (storage.foldername(name))[1] = auth.uid()::text
    final storagePath = '$patientId/${timestamp}_$cleanFileName';
    final fileSizeKb = '${(bytes.lengthInBytes / 1024).toStringAsFixed(1)} KB';

    // 1. Upload binary to Storage (fail loudly on any Storage error)
    await client.storage.from(bucketName).uploadBinary(
          storagePath,
          bytes,
          fileOptions: FileOptions(
            contentType: mimeType,
            upsert: false,
          ),
        );

    final fileBase64 = base64Encode(bytes);

    // 2. Call Edge Function careflow-analyze-report (performs Stage 4 atomic link + extraction)
    try {
      final res = await client.functions.invoke(
        'careflow-analyze-report',
        headers: invokeHeaders,
        body: {
          'patient_id': patientId,
          'file_name': fileName,
          'title': fileName,
          'storage_path': storagePath,
          'mime_type': mimeType,
          'file_size': fileSizeKb,
          'file_base64': fileBase64,
          if (clinicId != null && clinicId.isNotEmpty) 'clinic_id': clinicId,
          if (doctorId != null && doctorId.isNotEmpty) 'doctor_id': doctorId,
          if (appointmentId != null && appointmentId.isNotEmpty)
            'appointment_id': appointmentId,
          if (consultationId != null && consultationId.isNotEmpty)
            'consultation_id': consultationId,
        },
      );

      Map<String, dynamic>? data;
      if (res.data is Map) {
        data = Map<String, dynamic>.from(res.data as Map);
      } else if (res.data is String) {
        final decoded = jsonDecode(res.data as String);
        if (decoded is Map) {
          data = Map<String, dynamic>.from(decoded);
        }
      }

      if (res.status >= 200 &&
          res.status < 300 &&
          data != null &&
          data['success'] == true) {
        final persistence = data['persistence'] is Map
            ? Map<String, dynamic>.from(data['persistence'] as Map)
            : <String, dynamic>{};
        if (persistence['storage_saved'] == true &&
            persistence['db_saved'] == true) {
          final extraction = data['extraction'] is Map
              ? Map<String, dynamic>.from(data['extraction'] as Map)
              : Map<String, dynamic>.from(data);
          extraction['persistence'] = persistence;
          if (data['report'] is Map) {
            extraction['report'] = data['report'];
          }
          return extraction;
        }
        throw Exception(
          data['error']?.toString() ??
              'Report analysis completed without verified database persistence.',
        );
      }

      throw Exception(
        data?['error']?.toString() ??
            'careflow-analyze-report returned HTTP ${res.status}',
      );
    } catch (fnError) {
      debugPrint(
        '[ReportExtractionRepository] Edge Function error, verifying direct DB archive: $fnError',
      );
      // Since Storage upload already succeeded above, persist linked DB rows directly
      // only if PostgreSQL writes succeed; otherwise rethrow so UI never claims saved.
      final todayStr = DateTime.now().toIso8601String().split('T')[0];
      final signedUrl = await client.storage
          .from(bucketName)
          .createSignedUrl(storagePath, 3600);
      final summary =
          'Uploaded "$fileName" ($todayStr) was archived in Storage. Automated AI metric extraction was unavailable right now.';

      final savedReport = await client
          .from('careflow_reports')
          .insert({
            'patient_id': patientId,
            if (clinicId != null && clinicId.isNotEmpty) 'clinic_id': clinicId,
            if (doctorId != null && doctorId.isNotEmpty) 'doctor_id': doctorId,
            if (appointmentId != null && appointmentId.isNotEmpty)
              'appointment_id': appointmentId,
            if (consultationId != null && consultationId.isNotEmpty)
              'consultation_id': consultationId,
            'title': fileName,
            'report_type': 'Medical Document',
            'report_date': todayStr,
            'description': summary,
            'file_url': signedUrl,
            'storage_path': storagePath,
            'file_name': cleanFileName,
            'mime_type': mimeType,
            'file_size': fileSizeKb,
          })
          .select()
          .single();

      final savedExtraction = await client
          .from('careflow_report_extractions')
          .insert({
            'patient_id': patientId,
            'report_id': savedReport['id'],
            'file_name': fileName,
            'storage_path': storagePath,
            'mime_type': mimeType,
            'report_date': todayStr,
            'report_type': 'Medical Document',
            'plain_summary': summary,
            'extracted_metrics': <Map<String, dynamic>>[],
            'flagged_findings': <String>[],
          })
          .select()
          .single();

      await client
          .from('careflow_reports')
          .update({'extraction_id': savedExtraction['id']})
          .eq('id', savedReport['id']);

      final result = Map<String, dynamic>.from(savedExtraction);
      result['signed_url'] = signedUrl;
      result['persistence'] = {
        'storage_saved': true,
        'db_saved': true,
        'report_id': savedReport['id'],
        'extraction_id': savedExtraction['id'],
        'ai_fallback': true,
      };
      return result;
    }
  }

  /// Creates a searchable linked Consultation Summary report in `careflow_reports`
  /// and `careflow_report_extractions` immediately after a doctor saves a consultation.
  Future<void> archiveConsultationSummary({
    required String patientId,
    String? clinicId,
    String? doctorProfileId,
    String? consultationId,
    String? appointmentId,
    required String diagnosis,
    required String summaryText,
    List<Map<String, dynamic>> metrics = const [],
    List<String> flags = const [],
  }) async {
    final todayStr = DateTime.now().toIso8601String().split('T')[0];

    // Resolve public.doctors(id) if doctor_id FK references public.doctors.id
    String? doctorsTableId;
    if (doctorProfileId != null && doctorProfileId.isNotEmpty) {
      try {
        final dRow = await client
            .from('doctors')
            .select('id')
            .or('id.eq.$doctorProfileId,doctor_id.eq.$doctorProfileId')
            .limit(1)
            .maybeSingle();
        doctorsTableId = dRow?['id']?.toString();
      } catch (_) {}
    }

    final reportTitle = 'Consultation Summary — $diagnosis';
    final savedReport = await client
        .from('careflow_reports')
        .insert({
          'patient_id': patientId,
          if (clinicId != null && clinicId.isNotEmpty) 'clinic_id': clinicId,
          if (doctorsTableId != null && doctorsTableId.isNotEmpty)
            'doctor_id': doctorsTableId,
          if (appointmentId != null && appointmentId.isNotEmpty)
            'appointment_id': appointmentId,
          if (consultationId != null && consultationId.isNotEmpty)
            'consultation_id': consultationId,
          'title': reportTitle,
          'report_type': 'Consultation Summary',
          'report_date': todayStr,
          'description': summaryText,
          'file_url': 'consultation://$consultationId',
          'mime_type': 'application/json',
        })
        .select('id')
        .single();

    final savedExtraction = await client
        .from('careflow_report_extractions')
        .insert({
          'patient_id': patientId,
          'report_id': savedReport['id'],
          'file_name': '$reportTitle ($todayStr)',
          'mime_type': 'application/json',
          'report_date': todayStr,
          'report_type': 'Consultation Summary',
          'plain_summary': summaryText,
          'extracted_metrics': metrics,
          'flagged_findings': flags,
        })
        .select('id')
        .single();

    await client
        .from('careflow_reports')
        .update({'extraction_id': savedExtraction['id']})
        .eq('id', savedReport['id']);
  }

  /// Calls the Doctor's 30-Second Clinical Brief Edge Function for [patientId].
  Future<Map<String, dynamic>> getDoctorBrief({required String patientId}) async {
    try {
      final res = await client.functions.invoke(
        'careflow-doctor-brief',
        body: {'patient_id': patientId},
      );

      if (res.data is Map) {
        return Map<String, dynamic>.from(res.data as Map);
      }
      if (res.data is String) {
        final decoded = jsonDecode(res.data as String);
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
      }
      return {'success': false, 'error': 'Unknown response'};
    } on FunctionException catch (fe) {
      if (fe.status == 403 || fe.details?.toString().contains('consent') == true) {
        return {
          'success': false,
          'error': 'CONSENT_REQUIRED',
          'message': 'Patient consent required to view AI Clinical Brief',
        };
      }
      return {'success': false, 'error': fe.details?.toString() ?? 'Failed'};
    } catch (e) {
      final errStr = e.toString().toLowerCase();
      if (errStr.contains('403') || errStr.contains('consent')) {
        return {
          'success': false,
          'error': 'CONSENT_REQUIRED',
          'message': 'Patient consent required to view AI Clinical Brief',
        };
      }
      return {'success': false, 'error': e.toString()};
    }
  }
}
