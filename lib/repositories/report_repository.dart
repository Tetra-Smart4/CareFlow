import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/report.dart';
import 'notification_repository.dart';

class ReportRepository {
  SupabaseClient get client => Supabase.instance.client;

  static const String bucketName = 'careflow-reports';

  Future<List<Report>> listForPatient(String patientId) async {
    try {
      final data = await client
          .from('careflow_reports')
          .select()
          .eq('patient_id', patientId)
          .order('report_date', ascending: false);

      final reports = (data as List).map((json) => Report.fromJson(json)).toList();
      return await _injectSignedUrls(reports);
    } catch (_) {
      return [];
    }
  }

  Future<List<Report>> listForClinic(String clinicId) async {
    try {
      final data = await client
          .from('careflow_reports')
          .select()
          .eq('clinic_id', clinicId)
          .order('report_date', ascending: false);

      final reports = (data as List).map((json) => Report.fromJson(json)).toList();
      return await _injectSignedUrls(reports);
    } catch (_) {
      return [];
    }
  }

  /// Fetch reports for a doctor.
  Future<List<Report>> listForDoctor(String doctorId) async {
    try {
      final data = await client
          .from('careflow_reports')
          .select()
          .eq('doctor_id', doctorId)
          .order('report_date', ascending: false);

      final reports = (data as List).map((json) => Report.fromJson(json)).toList();
      return await _injectSignedUrls(reports);
    } catch (_) {
      return [];
    }
  }

  Future<List<Report>> _injectSignedUrls(List<Report> reports) async {
    // In a real app, you might want to fetch signed URLs on-demand to avoid excessive API calls.
    // However, to enforce secure private access immediately, we'll generate them for the list.
    for (var r in reports) {
      if (r.storagePath != null && r.storagePath!.isNotEmpty) {
        try {
          r.fileUrl = await client.storage.from(bucketName).createSignedUrl(r.storagePath!, 3600);
        } catch (_) {}
      }
    }
    return reports;
  }

  Future<String?> refreshSignedUrl(String storagePath) async {
    try {
      return await client.storage.from(bucketName).createSignedUrl(storagePath, 3600);
    } catch (_) {
      return null;
    }
  }

  /// Upload file binary to Supabase Storage and create metadata record in database.
  Future<Report> uploadAndCreateReport({
    required String patientId,
    required String title,
    required String reportType,
    required String reportDate,
    String? description,
    String? clinicId,
    String? doctorId,
    String? doctorName,
    String? conditionTag,
    Map<String, dynamic>? structuredData,
    String? uploadedByRole,
    String? appointmentId,
    String? consultationId,
    String? mimeType,
    required Uint8List fileBytes,
    required String fileName,
  }) async {
    final cleanFileName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    // Standard folder ownership path ${patientId}/... matching storage.objects RLS
    final storagePath = '$patientId/${timestamp}_$cleanFileName';

    final lower = cleanFileName.toLowerCase();
    final resolvedMime = mimeType ??
        (lower.endsWith('.png')
            ? 'image/png'
            : (lower.endsWith('.jpg') || lower.endsWith('.jpeg'))
                ? 'image/jpeg'
                : 'application/pdf');

    // 1. Upload strictly to Supabase Storage bucket (propagate failures explicitly)
    await client.storage.from(bucketName).uploadBinary(
          storagePath,
          fileBytes,
          fileOptions: FileOptions(
            contentType: resolvedMime,
            upsert: false,
          ),
        );

    final fileUrl =
        await client.storage.from(bucketName).createSignedUrl(storagePath, 3600);
    final fileSizeKb = '${(fileBytes.lengthInBytes / 1024).toStringAsFixed(1)} KB';

    final isDocUpload = (uploadedByRole?.toLowerCase() == 'doctor') ||
        (doctorId != null && doctorId.isNotEmpty);
    final resolvedRole = isDocUpload ? 'doctor' : 'patient';

    // 2. Insert metadata record into careflow_reports
    final inserted = await client
        .from('careflow_reports')
        .insert({
          'patient_id': patientId,
          if (clinicId != null && clinicId.isNotEmpty) 'clinic_id': clinicId,
          if (doctorId != null && doctorId.isNotEmpty) 'doctor_id': doctorId,
          if (isDocUpload && doctorId != null && doctorId.isNotEmpty)
            'uploaded_by_doctor_id': doctorId,
          'uploaded_by_role': resolvedRole,
          if (doctorName != null && doctorName.trim().isNotEmpty)
            'doctor_name': doctorName.trim(),
          if (conditionTag != null && conditionTag.trim().isNotEmpty)
            'condition_tag': conditionTag.trim(),
          if (structuredData != null && structuredData.isNotEmpty)
            'structured_data': structuredData,
          if (appointmentId != null && appointmentId.isNotEmpty)
            'appointment_id': appointmentId,
          if (consultationId != null && consultationId.isNotEmpty)
            'consultation_id': consultationId,
          'title': title,
          'report_type': reportType,
          'report_date': reportDate,
          if (description != null && description.isNotEmpty)
            'description': description,
          'file_url': fileUrl,
          'storage_path': storagePath,
          'file_name': cleanFileName,
          'mime_type': resolvedMime,
          'file_size': fileSizeKb,
        })
        .select()
        .single();

    // 3. Notify the patient immediately in CareFlow
    await NotificationRepository().notifyPatient(
      patientId: patientId,
      title: 'New Medical Report Available',
      body: 'Your $reportType ("$title") has been uploaded to your health records.',
      type: 'report',
      referenceId: inserted['id']?.toString(),
    );

    return Report.fromJson(inserted);
  }

  Future<void> updateReportMetadata({
    required String reportId,
    required String title,
    String? conditionTag,
    String? description,
  }) async {
    await client.from('careflow_reports').update({
      'title': title.trim(),
      'condition_tag': conditionTag?.trim(),
      'description': description?.trim(),
    }).eq('id', reportId);
  }

  Future<void> deleteReport({
    required String reportId,
    String? storagePath,
  }) async {
    // FK report_id -> careflow_reports(id) ON DELETE CASCADE removes linked extraction.
    await client.from('careflow_reports').delete().eq('id', reportId);
    if (storagePath != null && storagePath.isNotEmpty) {
      try {
        await client.storage.from(bucketName).remove([storagePath]);
      } catch (e) {
        debugPrint('[ReportRepository] Storage cleanup warning for $storagePath: $e');
      }
    }
  }
}
