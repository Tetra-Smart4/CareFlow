import '../repositories/encounter_repository.dart';

class ConsultationService {
  final EncounterRepository repository = EncounterRepository();

  Future<List<Map<String, dynamic>>> load({
    String? patientId,
    String? doctorId,
  }) =>
      repository.list(patientId: patientId, doctorId: doctorId);

  Future<Map<String, dynamic>> create(Map<String, dynamic> values) =>
      repository.create(values);

  Future<Map<String, dynamic>> recordVitals(Map<String, dynamic> vitals) =>
      repository.recordVitals(vitals);

  Future<List<Map<String, dynamic>>> loadVitals({
    String? consultationId,
    String? patientId,
  }) =>
      repository.loadVitals(
        consultationId: consultationId,
        patientId: patientId,
      );
}
