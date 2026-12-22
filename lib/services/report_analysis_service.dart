import 'dart:typed_data';
import '../repositories/report_extraction_repository.dart';

class ReportAnalysisService {
  final ReportExtractionRepository _repository = ReportExtractionRepository();

  static String normalizeMimeType(
    String rawMimeType,
    String fileName,
    Uint8List bytes,
  ) =>
      ReportExtractionRepository.normalizeReportMimeType(
        rawMimeType,
        fileName,
        bytes,
      );

  /// Loads unified medical reports (merged `careflow_reports` and
  /// `careflow_report_extractions` with fresh signed URLs) for [patientId].
  Future<List<Map<String, dynamic>>> loadPatientReports({
    required String patientId,
  }) =>
      _repository.listReports(patientId: patientId);

  /// Uploads to `careflow-reports` (${patientId}/...), runs Gemini Flash
  /// analysis, and verifies Stage 4 Storage + DB persistence before returning.
  Future<Map<String, dynamic>> uploadAndAnalyze({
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
    String language = 'en',
    String detailLevel = 'simple',
    void Function(String stage)? onStageChanged,
  }) =>
      _repository.uploadAndAnalyzeReport(
        patientId: patientId,
        fileName: fileName,
        bytes: bytes,
        mimeType: mimeType,
        userNote: userNote,
        existingStoragePath: existingStoragePath,
        retryReportId: retryReportId,
        retryExtractionId: retryExtractionId,
        retryLogId: retryLogId,
        clinicId: clinicId,
        doctorId: doctorId,
        appointmentId: appointmentId,
        consultationId: consultationId,
        language: language,
        detailLevel: detailLevel,
        onStageChanged: onStageChanged,
      );

  /// Indexes a completed consultation summary into `careflow_reports` and
  /// `careflow_report_extractions`.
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
  }) =>
      _repository.archiveConsultationSummary(
        patientId: patientId,
        clinicId: clinicId,
        doctorProfileId: doctorProfileId,
        consultationId: consultationId,
        appointmentId: appointmentId,
        diagnosis: diagnosis,
        summaryText: summaryText,
        metrics: metrics,
        flags: flags,
      );

  /// Fetches the Doctor's 30-Second Clinical Brief.
  Future<Map<String, dynamic>> fetchDoctorBrief({required String patientId}) =>
      _repository.getDoctorBrief(patientId: patientId);
}
