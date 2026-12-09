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
    final rows = List<Map<String, dynamic>>.from(result);
    if (rows.isEmpty) return rows;

    try {
      final docIds = rows
          .map((r) => r['doctor_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      final clinIds = rows
          .map((r) => r['clinic_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();

      final docNames = <String, String>{};
      if (docIds.isNotEmpty) {
        final profs = await client
            .from('profiles')
            .select('id, full_name')
            .inFilter('id', docIds);
        for (final p in List<Map<String, dynamic>>.from(profs)) {
          docNames[p['id'].toString()] = (p['full_name'] ?? '').toString().trim();
        }
      }

      final clinicNames = <String, String>{};
      if (clinIds.isNotEmpty) {
        final clins = await client
            .from('clinics')
            .select('id, name')
            .inFilter('id', clinIds);
        for (final c in List<Map<String, dynamic>>.from(clins)) {
          clinicNames[c['id'].toString()] = (c['name'] ?? '').toString().trim();
        }
      }

      return rows.map((r) {
        final dName = docNames[r['doctor_id']?.toString() ?? ''] ?? '';
        final cName = clinicNames[r['clinic_id']?.toString() ?? ''] ?? '';
        return {
          ...r,
          if ((r['doctor_name'] ?? '').toString().trim().isEmpty &&
              dName.isNotEmpty)
            'doctor_name': dName,
          if ((r['clinic_name'] ?? '').toString().trim().isEmpty &&
              cName.isNotEmpty)
            'clinic_name': cName,
        };
      }).toList();
    } catch (_) {
      return rows;
    }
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
