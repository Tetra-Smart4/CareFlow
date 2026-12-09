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

  /// Marks a dose permanently as `taken` (`taken_at` timestamp logged in
  /// `medication_dose_logs` & `careflow_medication_adherence`).
  Future<Map<String, dynamic>> markTaken({
    required String doseId,
    required String patientId,
    required String medicineName,
    String? prescriptionId,
    String? dosage,
    String? scheduledTime,
    String source = 'adherence',
  }) async {
    final rpcRes = await _adherenceRepo.logDosePermanent(
      doseId: source == 'adherence' || doseId.isNotEmpty ? doseId : null,
      prescriptionId: prescriptionId,
      patientId: patientId,
      medicineName: medicineName,
      dosage: dosage,
      scheduledTime: scheduledTime,
      status: 'taken',
    );

    try {
      await _repo.updateDoseStatus(doseId, 'taken');
    } catch (_) {}

    return rpcRes;
  }

  /// Marks a dose permanently as `missed` in `medication_dose_logs` &
  /// `careflow_medication_adherence`, looks up Emergency Contact / Caretaker,
  /// and sends `"Missed Medicine Alert: <Patient Name> has not taken..."`.
  Future<Map<String, dynamic>> markNotTaken({
    required String doseId,
    required String patientId,
    required String medicineName,
    String? prescriptionId,
    String? dosage,
    String? scheduledTime,
    String? reason,
    String source = 'adherence',
  }) async {
    final rpcRes = await _adherenceRepo.logDosePermanent(
      doseId: source == 'adherence' || doseId.isNotEmpty ? doseId : null,
      prescriptionId: prescriptionId,
      patientId: patientId,
      medicineName: medicineName,
      dosage: dosage,
      scheduledTime: scheduledTime,
      status: 'missed',
      reason: reason ?? 'Marked Not Taken by patient',
    );

    try {
      await _repo.updateDoseStatus(doseId, 'not_taken');
    } catch (_) {}

    if (rpcRes['caretaker_notified'] != true) {
      final fallbackContact = await _repo.logMissedDoseEscalation(
        patientId: patientId,
        medicineName: medicineName,
        dosage: dosage,
        doseId: doseId,
        scheduledTime: scheduledTime,
      );
      if (fallbackContact != null) {
        return {
          ...rpcRes,
          'caretaker_notified': true,
          'caretaker_name': fallbackContact['name']?.toString(),
          'caretaker_phone': fallbackContact['phone']?.toString(),
        };
      }
    }

    return rpcRes;
  }

  /// Backward-compatible wrapper calling [markNotTaken].
  Future<Map<String, dynamic>?> markSkipped({
    required String doseId,
    required String patientId,
    required String medicineName,
    String? dosage,
    String? scheduledTime,
    String? reason,
    String source = 'adherence',
  }) async {
    final res = await markNotTaken(
      doseId: doseId,
      patientId: patientId,
      medicineName: medicineName,
      dosage: dosage,
      scheduledTime: scheduledTime,
      reason: reason,
      source: source,
    );
    if (res['caretaker_notified'] == true) {
      return {
        'name': res['caretaker_name'] ?? 'Emergency Contact',
        'phone': res['caretaker_phone'] ?? '',
      };
    }
    return null;
  }

  Future<List<Map<String, dynamic>>> loadAdherence(String patientId) async {
    return _repo.loadAdherence(patientId);
  }
}
