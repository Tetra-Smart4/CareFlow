import '../repositories/appointment_repository.dart';

class AppointmentService {
  final repository = AppointmentRepository();

  Future<List<Map<String, dynamic>>> load({
    String? patientId,
    String? doctorId,
    String? clinicId,
    String? status,
  }) =>
      repository.list(
        patientId: patientId,
        doctorId: doctorId,
        clinicId: clinicId,
        status: status,
      );

  Future<Map<String, dynamic>> create(Map<String, dynamic> values) =>
      repository.create(values);

  Future<void> cancel(String id) => repository.cancel(id);

  Future<Map<String, dynamic>> checkInByQr(String qrToken) =>
      repository.checkInByQr(qrToken);
}
