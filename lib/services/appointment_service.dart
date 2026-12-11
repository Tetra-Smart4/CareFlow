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

  Future<List<String>> getAvailableSlots({
    required String doctorId,
    required DateTime date,
    String? clinicId,
  }) =>
      repository.getAvailableSlots(
        doctorId: doctorId,
        date: date,
        clinicId: clinicId,
      );

  Future<Map<String, dynamic>> bookAppointment({
    required String patientId,
    required String doctorId,
    required String clinicId,
    required String appointmentDate,
    required String appointmentTime,
    String? reason,
    num? fee,
  }) =>
      repository.bookAppointment(
        patientId: patientId,
        doctorId: doctorId,
        clinicId: clinicId,
        appointmentDate: appointmentDate,
        appointmentTime: appointmentTime,
        reason: reason,
        fee: fee,
      );

  Future<Map<String, dynamic>> checkIn(
    String appointmentId, {
    String? clinicId,
  }) =>
      repository.checkIn(appointmentId, clinicId: clinicId);

  Future<Map<String, dynamic>> create(Map<String, dynamic> values) =>
      repository.create(values);

  Future<void> cancel(String id) => repository.cancel(id);

  Future<Map<String, dynamic>> checkInByQr(
    String qrToken, {
    String? clinicId,
  }) =>
      repository.checkInByQr(qrToken, clinicId: clinicId);
}
