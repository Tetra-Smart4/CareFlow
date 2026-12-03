import '../repositories/prescription_repository.dart';

class PrescriptionService {
  final PrescriptionRepository repository = PrescriptionRepository();

  Future<List<Map<String, dynamic>>> load({
    String? patientId,
    String? doctorId,
  }) =>
      repository.list(patientId: patientId, doctorId: doctorId);

  Future<Map<String, dynamic>> create(Map<String, dynamic> values) =>
      repository.create(values);
}
