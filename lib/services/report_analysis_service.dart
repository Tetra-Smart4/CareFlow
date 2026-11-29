import 'dart:typed_data';
import '../repositories/report_extraction_repository.dart';

class ReportAnalysisService {
  final ReportExtractionRepository _repository = ReportExtractionRepository();

  /// Loads all past report extractions for a patient.
  Future<List<Map<String, dynamic>>> loadPatientReports({required String patientId}) =>
      _repository.listReports(patientId: patientId);

  /// Picks, uploads to Storage bucket, and runs Gemini 2.5 Flash report extraction.
  Future<Map<String, dynamic>> uploadAndAnalyze({
    required String patientId,
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
  }) =>
      _repository.uploadAndAnalyzeReport(
        patientId: patientId,
        fileName: fileName,
        bytes: bytes,
        mimeType: mimeType,
      );

  /// Fetches the Doctor's 30-Second Clinical Brief.
  Future<Map<String, dynamic>> fetchDoctorBrief({required String patientId}) =>
      _repository.getDoctorBrief(patientId: patientId);
}
