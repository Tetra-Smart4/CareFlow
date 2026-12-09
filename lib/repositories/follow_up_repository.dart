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
    final rows = List<Map<String, dynamic>>.from(result);
    if (rows.isEmpty) return rows;

    try {
      final docIds = rows
          .map((r) => r['doctor_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      if (docIds.isEmpty) return rows;

      final profs = await client
          .from('profiles')
          .select('id, full_name')
          .inFilter('id', docIds);
      final docNames = <String, String>{};
      for (final p in List<Map<String, dynamic>>.from(profs)) {
        docNames[p['id'].toString()] = (p['full_name'] ?? '').toString().trim();
      }

      return rows.map((r) {
        final dName = docNames[r['doctor_id']?.toString() ?? ''] ?? '';
        final clean = dName.isEmpty
            ? ''
            : (dName.toLowerCase().startsWith('dr.') ? dName : 'Dr. $dName');
        return {
          ...r,
          if ((r['doctor_name'] ?? '').toString().trim().isEmpty &&
              clean.isNotEmpty)
            'doctor_name': clean,
        };
      }).toList();
    } catch (_) {
      return rows;
    }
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
