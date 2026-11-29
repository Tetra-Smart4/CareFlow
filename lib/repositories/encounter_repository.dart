import 'package:supabase_flutter/supabase_flutter.dart';

class EncounterRepository {
  SupabaseClient get client => Supabase.instance.client;

  /// Loads consultations from `careflow_consultations`
  Future<List<Map<String, dynamic>>> list({
    String? patientId,
    String? doctorId,
    String? orderBy,
  }) async {
    var query = client.from('careflow_consultations').select();
    if (patientId != null && patientId.isNotEmpty) {
      query = query.eq('patient_id', patientId);
    }
    if (doctorId != null && doctorId.isNotEmpty) {
      query = query.eq('doctor_id', doctorId);
    }
    final result = orderBy == null
        ? await query.order('created_at', ascending: false)
        : await query.order(orderBy);
    return List<Map<String, dynamic>>.from(result);
  }

  /// Creates a consultation in `careflow_consultations`
  Future<Map<String, dynamic>> create(Map<String, dynamic> values) async {
    final res = await client
        .from('careflow_consultations')
        .insert(values)
        .select()
        .single();
    return Map<String, dynamic>.from(res);
  }

  /// Records vitals in `careflow_consultation_vitals`
  Future<Map<String, dynamic>> recordVitals(Map<String, dynamic> vitals) async {
    final res = await client
        .from('careflow_consultation_vitals')
        .insert(vitals)
        .select()
        .single();
    return Map<String, dynamic>.from(res);
  }

  /// Loads vitals for a consultation or patient
  Future<List<Map<String, dynamic>>> loadVitals({
    String? consultationId,
    String? patientId,
  }) async {
    var q = client.from('careflow_consultation_vitals').select();
    if (consultationId != null) q = q.eq('consultation_id', consultationId);
    if (patientId != null) q = q.eq('patient_id', patientId);
    final res = await q.order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(res);
  }
}
