import '../repositories/medication_repository.dart';

class MedicationReminderService {
  final MedicationRepository _repo = MedicationRepository();

  Future<void> scheduleDoseReminder({
    required String medicine,
    required DateTime time,
  }) async {}

  Future<void> markTaken(String doseId) async {
    await _repo.updateDoseStatus(doseId, 'taken');
  }

  Future<void> markMissed(String doseId) async {
    await _repo.updateDoseStatus(doseId, 'missed');
  }
}
