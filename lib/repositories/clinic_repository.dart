import 'package:supabase_flutter/supabase_flutter.dart';

class ClinicRepository {
  SupabaseClient get client => Supabase.instance.client;

  Future<List<Map<String, dynamic>>> list({String? orderBy}) async {
    final query = client.from('clinics').select();
    final result = orderBy == null ? await query : await query.order(orderBy);
    return List<Map<String, dynamic>>.from(result);
  }

  Future<Map<String, dynamic>?> getById(String id) async {
    return await client.from('clinics').select().eq('id', id).maybeSingle();
  }
}
