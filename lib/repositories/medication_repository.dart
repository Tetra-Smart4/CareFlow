import 'package:supabase_flutter/supabase_flutter.dart';

class MedicationRepository {
  SupabaseClient get client => Supabase.instance.client;

  /// Loads scheduled doses from `careflow_scheduled_doses`
  Future<List<Map<String, dynamic>>> listScheduledDoses({
    String? patientId,
    String? status,
  }) async {
    try {
      var query = client.from('careflow_scheduled_doses').select();
      if (patientId != null && patientId.isNotEmpty) {
        query = query.eq('patient_id', patientId);
      }
      if (status != null && status.isNotEmpty) {
        query = query.eq('status', status.toLowerCase());
      }
      final result = await query.order('scheduled_time', ascending: true);
      return List<Map<String, dynamic>>.from(result);
    } catch (_) {
      return [];
    }
  }

  /// Mark dose Taken or Missed
  Future<void> updateDoseStatus(String doseId, String status) async {
    await client.from('careflow_scheduled_doses').update({
      'status': status.toLowerCase(),
      if (status.toLowerCase() == 'taken')
        'taken_at': DateTime.now().toIso8601String(),
    }).eq('id', doseId);
  }

  /// Load adherence history from `careflow_medication_adherence`
  Future<List<Map<String, dynamic>>> loadAdherence(String patientId) async {
    try {
      final res = await client
          .from('careflow_medication_adherence')
          .select()
          .eq('patient_id', patientId)
          .order('date', ascending: false);
      return List<Map<String, dynamic>>.from(res);
    } catch (_) {
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> list({String? orderBy}) async {
    return listScheduledDoses();
  }
}
