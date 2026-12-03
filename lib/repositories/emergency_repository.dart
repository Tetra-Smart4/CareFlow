import 'package:supabase_flutter/supabase_flutter.dart';

class EmergencyRepository {
  SupabaseClient get client => Supabase.instance.client;

  /// Loads emergency contacts from `careflow_emergency_contacts`
  Future<List<Map<String, dynamic>>> list({
    String? patientId,
    String? orderBy,
  }) async {
    try {
      var query = client.from('careflow_emergency_contacts').select();
      if (patientId != null && patientId.isNotEmpty) {
        query = query.eq('patient_id', patientId);
      }
      final result = orderBy == null
          ? await query.order('created_at', ascending: false)
          : await query.order(orderBy);
      return List<Map<String, dynamic>>.from(result);
    } catch (_) {
      return [];
    }
  }

  Future<Map<String, dynamic>> create(Map<String, dynamic> values) async {
    final res = await client
        .from('careflow_emergency_contacts')
        .insert(values)
        .select()
        .single();
    return Map<String, dynamic>.from(res);
  }

  Future<void> delete(String id) async {
    await client.from('careflow_emergency_contacts').delete().eq('id', id);
  }
}
