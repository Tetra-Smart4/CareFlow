import '../repositories/medication_repository.dart';

class MedicationReminderService {
  final MedicationRepository _repo = MedicationRepository();

  Future<void> scheduleDoseReminder({
    required String medicine,
    required DateTime time,
  }) async {}

  /// Mark scheduled dose as Taken and record adherence in `careflow_medication_adherence`
  Future<void> markTaken({
    required String doseId,
    required String patientId,
    required String medicineName,
    String? dosage,
  }) async {
    await _repo.updateDoseStatus(doseId, 'taken');
    await _repo.recordAdherence(
      patientId: patientId,
      medicineName: medicineName,
      status: 'taken',
      doseId: doseId,
      dosage: dosage,
    );
  }

  /// Mark scheduled dose as Skipped/Missed, record adherence, and trigger escalation to emergency contact
  Future<Map<String, dynamic>?> markSkipped({
    required String doseId,
    required String patientId,
    required String medicineName,
    String? dosage,
    String? scheduledTime,
  }) async {
    await _repo.updateDoseStatus(doseId, 'skipped');
    await _repo.recordAdherence(
      patientId: patientId,
      medicineName: medicineName,
      status: 'skipped',
      doseId: doseId,
      dosage: dosage,
    );
    return await _repo.logMissedDoseEscalation(
      patientId: patientId,
      medicineName: medicineName,
      doseId: doseId,
      scheduledTime: scheduledTime,
    );
  }

  Future<List<Map<String, dynamic>>> loadAdherence(String patientId) async {
    return _repo.loadAdherence(patientId);
  }
}
