import '../repositories/queue_repository.dart';

class QueueService {
  final repository = QueueRepository();

  Future<List<Map<String, dynamic>>> load({
    String? doctorId,
    String? clinicId,
    String? status,
  }) =>
      repository.list(
        doctorId: doctorId,
        clinicId: clinicId,
        status: status,
      );

  Future<Map<String, dynamic>> checkIn(Map<String, dynamic> values) =>
      repository.checkIn(values);

  Future<void> updateStatus(String id, String status) =>
      repository.updateStatus(id, status);

  Future<Map<String, dynamic>?> callNextPatient(String doctorId) =>
      repository.callNextPatient(doctorId);
}
