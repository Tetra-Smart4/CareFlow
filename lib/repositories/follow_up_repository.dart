import 'package:supabase_flutter/supabase_flutter.dart';

class FollowUpRepository {
  SupabaseClient get client => Supabase.instance.client;

  /// Loads follow-ups from `careflow_followups`
  Future<List<Map<String, dynamic>>> list({
    String? patientId,
    String? doctorId,
    String? orderBy,
  }) async {
    var query = client.from('careflow_followups').select();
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

  /// Creates a follow-up in `careflow_followups`
  Future<Map<String, dynamic>> create(Map<String, dynamic> values) async {
    final res = await client
        .from('careflow_followups')
        .insert(values)
        .select()
        .single();
    return Map<String, dynamic>.from(res);
  }
}
