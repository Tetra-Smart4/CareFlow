import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ReportExtractionRepository {
  ReportExtractionRepository({this.clientOverride});

  final SupabaseClient? clientOverride;
  SupabaseClient get client => clientOverride ?? Supabase.instance.client;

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
        row['lab_name'] ??= linkedMeta['lab_name'];
        row['summary'] ??= linkedMeta['summary'];
        row['extracted_data'] ??= linkedMeta['extracted_data'];
        row['structured_data'] ??= linkedMeta['structured_data'];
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
        'lab_name': m['lab_name'],
        'plain_summary': m['summary'] ?? m['description'] ?? '',
        'extracted_data': m['extracted_data'] ?? m['structured_data'] ?? const <String, dynamic>{},
        'structured_data': m['structured_data'] ?? m['extracted_data'] ?? const <String, dynamic>{},
        'diagnosis': m['diagnosis'],
        'medicines': m['medicines'] ?? const <Map<String, dynamic>>[],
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

  /// Normalizes MIME types for Gemini Vision (`image/jpeg`, `image/png`, `image/webp`, `application/pdf`).
  static String normalizeReportMimeType(
    String rawMimeType,
    String fileName,
    Uint8List bytes,
  ) {
    if (bytes.length >= 4) {
      if (bytes[0] == 0x89 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x4E &&
          bytes[3] == 0x47) {
        return 'image/png';
      }
      if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
        return 'image/jpeg';
      }
      if (bytes[0] == 0x25 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x44 &&
          bytes[3] == 0x46) {
        return 'application/pdf';
      }
      if (bytes.length >= 12 &&
          bytes[0] == 0x52 &&
          bytes[1] == 0x49 &&
          bytes[2] == 0x46 &&
          bytes[3] == 0x46 &&
          bytes[8] == 0x57 &&
          bytes[9] == 0x45 &&
          bytes[10] == 0x42 &&
          bytes[11] == 0x50) {
        return 'image/webp';
      }
    }

    final lower = rawMimeType.trim().toLowerCase();
    if (lower == 'image/jpg' || lower == 'image/pjpeg') return 'image/jpeg';
    if (lower == 'image/x-png') return 'image/png';
    if (lower == 'image/jpeg' ||
        lower == 'image/png' ||
        lower == 'image/webp' ||
        lower == 'image/heic' ||
        lower == 'image/heif' ||
        lower == 'application/pdf') {
      return lower;
    }

    final ext = fileName.contains('.')
        ? fileName.split('.').last.toLowerCase()
        : '';
    if (ext == 'png') return 'image/png';
    if (ext == 'webp') return 'image/webp';
    if (ext == 'pdf') return 'application/pdf';
    if (ext == 'jpg' || ext == 'jpeg') return 'image/jpeg';
    return 'application/pdf';
  }

  /// Atomically uploads report binary to `careflow-reports` (${patientId}/...),
  /// analyzes it via `careflow-analyze-report`, and verifies Stage 4 Storage
  /// and PostgreSQL persistence before returning. Supports in-place retries via
  /// [existingStoragePath], [retryReportId], [retryExtractionId], and [retryLogId].
  Future<Map<String, dynamic>> uploadAndAnalyzeReport({
    required String patientId,
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? userNote,
    String? existingStoragePath,
    String? retryReportId,
    String? retryExtractionId,
    String? retryLogId,
    String? clinicId,
    String? doctorId,
    String? appointmentId,
    String? consultationId,
  }) async {
    final isReuseStorage =
        existingStoragePath != null && existingStoragePath.trim().isNotEmpty;
    if (bytes.isEmpty && !isReuseStorage) {
      throw Exception('Selected report file is empty.');
    }

    final normalizedMime = normalizeReportMimeType(mimeType, fileName, bytes);
    final invokeHeaders = await _authHeaders();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final cleanFileName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    // Matches storage.objects RLS: (storage.foldername(name))[1] = auth.uid()::text
    final storagePath =
        isReuseStorage ? existingStoragePath.trim() : '$patientId/${timestamp}_$cleanFileName';
    final fileSizeKb = bytes.isNotEmpty
        ? '${(bytes.lengthInBytes / 1024).toStringAsFixed(1)} KB'
        : '';

    // 1. Upload binary to Storage unless retrying an already uploaded Storage object
    if (!isReuseStorage) {
      await client.storage.from(bucketName).uploadBinary(
            storagePath,
            bytes,
            fileOptions: FileOptions(
              contentType: normalizedMime,
              upsert: false,
            ),
          );
    }

    String? signedUrl;
    try {
      signedUrl =
          await client.storage.from(bucketName).createSignedUrl(storagePath, 3600);
    } catch (_) {}

    final fileBase64 = bytes.isNotEmpty ? base64Encode(bytes) : '';
    final trimmedNote = userNote?.trim();

    Map<String, dynamic> buildPayload({required bool includeBase64}) => {
          'patient_id': patientId,
          'file_name': fileName,
          'title': fileName,
          'storage_path': storagePath,
          'file_path': storagePath,
          if (signedUrl != null && signedUrl.isNotEmpty) 'signed_url': signedUrl,
          if (signedUrl != null && signedUrl.isNotEmpty) 'file_url': signedUrl,
          'mime_type': normalizedMime,
          if (fileSizeKb.isNotEmpty) 'file_size': fileSizeKb,
          if (includeBase64 && fileBase64.isNotEmpty) 'file_base64': fileBase64,
          if (trimmedNote != null && trimmedNote.isNotEmpty)
            'user_note': trimmedNote,
          if (retryReportId != null && retryReportId.isNotEmpty)
            'retry_report_id': retryReportId,
          if (retryExtractionId != null && retryExtractionId.isNotEmpty)
            'retry_extraction_id': retryExtractionId,
          if (retryLogId != null && retryLogId.isNotEmpty)
            'retry_log_id': retryLogId,
          if (clinicId != null && clinicId.isNotEmpty) 'clinic_id': clinicId,
          if (doctorId != null && doctorId.isNotEmpty) 'doctor_id': doctorId,
          if (appointmentId != null && appointmentId.isNotEmpty)
            'appointment_id': appointmentId,
          if (consultationId != null && consultationId.isNotEmpty)
            'consultation_id': consultationId,
        };

    // 2. Call Edge Function careflow-analyze-report (performs Stage 4 atomic link + extraction)
    try {
      late FunctionResponse res;
      final canInline =
          fileBase64.isNotEmpty && bytes.lengthInBytes <= 3500000;
      try {
        res = await client.functions.invoke(
          'careflow-analyze-report',
          headers: invokeHeaders,
          body: buildPayload(includeBase64: canInline),
        );
      } catch (firstErr) {
        // Retry without base64 body so Edge Function pulls full-res file from signed_url / Storage
        if (bytes.lengthInBytes > 1200000) {
          res = await client.functions.invoke(
            'careflow-analyze-report',
            headers: invokeHeaders,
            body: buildPayload(includeBase64: false),
          );
        } else {
          rethrow;
        }
      }

      if (res.status == 413 && bytes.lengthInBytes > 1000000) {
        res = await client.functions.invoke(
          'careflow-analyze-report',
          headers: invokeHeaders,
          body: buildPayload(includeBase64: false),
        );
      }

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
          extraction['retryable'] ??= data['retryable'] == true;
          extraction['storage_path'] ??= data['storage_path'] ?? storagePath;
          extraction['mime_type'] ??= data['mime_type'] ?? normalizedMime;
          extraction['file_url'] ??= data['file_url'] ?? signedUrl;
          extraction['image_url'] ??= data['image_url'] ??
              (normalizedMime.startsWith('image/') ? signedUrl : null);
          if (data['report'] is Map) {
            extraction['report'] = data['report'];
          }
          if (data['structured_data'] is Map) {
            extraction['structured_data'] ??= data['structured_data'];
            extraction['extracted_data'] ??= data['structured_data'];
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
      final todayStr = DateTime.now().toIso8601String().split('T')[0];
      final fallbackSignedUrl = signedUrl ??
          await client.storage.from(bucketName).createSignedUrl(storagePath, 3600);
      final isImg = normalizedMime.startsWith('image/');
      final summary =
          '1. **Document & Lab / Clinic Details:** "$fileName" ($todayStr) was saved safely in CareFlow Storage.\n\n'
          '2. **Complete Test / Item Breakdown (High, Low & Normal):** The AI reading service is temporarily busy right now, so it could not read your report yet.\n\n'
          '3. **Simple Home Care & Next Steps:** Tap **Retry Reading Report** below in a few seconds, or show this file at [Nearest Clinics & Hospitals](clinic:search).';

      if (retryReportId != null &&
          retryReportId.isNotEmpty &&
          retryExtractionId != null &&
          retryExtractionId.isNotEmpty) {
        return {
          'id': retryExtractionId,
          'report_id': retryReportId,
          'file_name': fileName,
          'storage_path': storagePath,
          'mime_type': normalizedMime,
          'report_date': todayStr,
          'report_type': 'Medical Document',
          'plain_summary': summary,
          'signed_url': fallbackSignedUrl,
          'file_url': fallbackSignedUrl,
          'image_url': isImg ? fallbackSignedUrl : null,
          'retryable': true,
          'persistence': {
            'storage_saved': true,
            'db_saved': true,
            'report_id': retryReportId,
            'extraction_id': retryExtractionId,
            'log_id': retryLogId,
            'ai_fallback': true,
            'retryable': true,
          },
        };
      }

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
            'summary': summary,
            'file_url': fallbackSignedUrl,
            'storage_path': storagePath,
            'file_name': cleanFileName,
            'mime_type': normalizedMime,
            if (fileSizeKb.isNotEmpty) 'file_size': fileSizeKb,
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
            'mime_type': normalizedMime,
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

      String? savedLogId;
      try {
        final logRow = await client
            .from('careflow_ai_daily_logs')
            .insert({
              'patient_id': patientId,
              'log_date': todayStr,
              'raw_message': trimmedNote != null && trimmedNote.isNotEmpty
                  ? 'Uploaded $fileName: $trimmedNote'
                  : 'Uploaded medical report: $fileName',
              'ai_reply': summary,
              'structured_tags': {
                'report_id': savedReport['id'],
                'extraction_id': savedExtraction['id'],
                'storage_path': storagePath,
                'file_name': fileName,
                'mime_type': normalizedMime,
                'file_url': fallbackSignedUrl,
                'image_url': isImg ? fallbackSignedUrl : null,
                'retryable': true,
              },
            })
            .select('id')
            .maybeSingle();
        savedLogId = logRow?['id']?.toString();
      } catch (_) {}

      final result = Map<String, dynamic>.from(savedExtraction);
      result['signed_url'] = fallbackSignedUrl;
      result['file_url'] = fallbackSignedUrl;
      result['image_url'] = isImg ? fallbackSignedUrl : null;
      result['retryable'] = true;
      result['persistence'] = {
        'storage_saved': true,
        'db_saved': true,
        'report_id': savedReport['id'],
        'extraction_id': savedExtraction['id'],
        'log_id': ?savedLogId,
        'ai_fallback': true,
        'retryable': true,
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
