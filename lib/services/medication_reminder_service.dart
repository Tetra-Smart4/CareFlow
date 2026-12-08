import '../repositories/medication_adherence_repository.dart';
import '../repositories/medication_repository.dart';

class MedicationReminderService {
  final MedicationRepository _repo = MedicationRepository();
  final MedicationAdherenceRepository _adherenceRepo =
      MedicationAdherenceRepository();

  Future<void> scheduleDoseReminder({
    required String medicine,
    required DateTime time,
  }) async {}

  /// Mark dose as Taken via `careflow_confirm_dose_taken` RPC and keep
  /// `careflow_scheduled_doses` / adherence records synchronized.
  Future<void> markTaken({
    required String doseId,
    required String patientId,
    required String medicineName,
    String? dosage,
    String source = 'adherence',
  }) async {
    if (source == 'adherence') {
      await _adherenceRepo.confirmDoseTaken(doseId);
    } else {
      try {
        await _adherenceRepo.confirmDoseTaken(doseId);
      } catch (_) {}
    }

    try {
      await _repo.updateDoseStatus(doseId, 'taken');
    } catch (_) {}

    if (source != 'adherence') {
      await _repo.recordAdherence(
        patientId: patientId,
        medicineName: medicineName,
        status: 'taken',
        doseId: doseId,
        dosage: dosage,
      );
    }
  }

  /// Mark dose as Skipped / Not Taken via `careflow_report_dose_not_taken` RPC,
  /// synchronize adherence, and trigger caregiver/emergency escalation.
  Future<Map<String, dynamic>?> markSkipped({
    required String doseId,
    required String patientId,
    required String medicineName,
    String? dosage,
    String? scheduledTime,
    String? reason,
    String source = 'adherence',
  }) async {
    if (source == 'adherence') {
      await _adherenceRepo.reportDoseNotTaken(doseId, reason: reason);
    } else {
      try {
        await _adherenceRepo.reportDoseNotTaken(doseId, reason: reason);
      } catch (_) {}
    }

    try {
      await _repo.updateDoseStatus(doseId, 'not_taken');
    } catch (_) {}

    if (source != 'adherence') {
      await _repo.recordAdherence(
        patientId: patientId,
        medicineName: medicineName,
        status: 'not_taken',
        doseId: doseId,
        dosage: dosage,
      );
    }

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
