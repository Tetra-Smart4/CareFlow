import 'package:supabase_flutter/supabase_flutter.dart';

class PrescriptionRepository {
  SupabaseClient get client => Supabase.instance.client;

  Future<List<Map<String, dynamic>>> list({
    String? patientId,
    String? doctorId,
    String? orderBy,
  }) async {
    var query = client.from('careflow_prescriptions').select();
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

  Future<Map<String, dynamic>> create(Map<String, dynamic> values) async {
    final data = await client
        .from('careflow_prescriptions')
        .insert(values)
        .select()
        .single();
    return Map<String, dynamic>.from(data);
  }
}
