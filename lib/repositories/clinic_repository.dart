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

  /// Resolves the clinic ID associated with the currently logged-in clinic owner or staff user.
  Future<String?> getCurrentUserClinicId() async {
    final user = client.auth.currentUser;
    if (user == null) return null;

    try {
      final ownedClinic = await client
          .from('clinics')
          .select('id')
          .eq('id', user.id)
          .maybeSingle();
      if (ownedClinic != null && ownedClinic['id'] != null) {
        return ownedClinic['id'].toString();
      }
    } catch (_) {}

    try {
      final profile = await client
          .from('profiles')
          .select('role, clinic_id')
          .eq('id', user.id)
          .maybeSingle();
      if (profile != null) {
        final profileClinicId = profile['clinic_id']?.toString();
        if (profileClinicId != null && profileClinicId.isNotEmpty) {
          return profileClinicId;
        }
        final role = profile['role']?.toString().toLowerCase().trim();
        if (role == 'clinic' || role == 'admin') {
          return user.id;
        }
      }
    } catch (_) {}

    try {
      final association = await client
          .from('clinic_doctors')
          .select('clinic_id')
          .eq('doctor_id', user.id)
          .eq('active', true)
          .limit(1)
          .maybeSingle();
      if (association != null && association['clinic_id'] != null) {
        return association['clinic_id'].toString();
      }
    } catch (_) {}

    return user.id;
  }

  Future<List<Map<String, dynamic>>> listAll() async {
    try {
      final result = await client
          .from('clinics')
          .select()
          .order('created_at', ascending: false);
      return List<Map<String, dynamic>>.from(result);
    } catch (_) {
      return list(orderBy: 'name');
    }
  }

  Future<List<Map<String, dynamic>>> getPendingClinics() async {
    try {
      final result = await client
          .from('clinics')
          .select()
          .eq('status', 'pending')
          .order('created_at', ascending: false);
      return List<Map<String, dynamic>>.from(result);
    } catch (_) {
      final result = await client
          .from('clinics')
          .select()
          .eq('status', 'pending');
      return List<Map<String, dynamic>>.from(result);
    }
  }

  Future<Map<String, dynamic>> approveClinic(String clinicId) async {
    final res = await client.rpc(
      'careflow_admin_approve_clinic',
      params: {'p_clinic_id': clinicId},
    );
    if (res is Map) return Map<String, dynamic>.from(res);
    return {'success': true, 'status': 'approved'};
  }

  Future<Map<String, dynamic>> rejectClinic(
    String clinicId, {
    String? reason,
  }) async {
    final res = await client.rpc(
      'careflow_admin_reject_clinic',
      params: {
        'p_clinic_id': clinicId,
        'p_reason': reason ?? 'Rejected by platform administrator.',
      },
    );
    if (res is Map) return Map<String, dynamic>.from(res);
    return {'success': true, 'status': 'rejected'};
  }

  Future<Map<String, dynamic>> suspendClinic(
    String clinicId, {
    String? reason,
  }) async {
    final res = await client.rpc(
      'careflow_admin_suspend_clinic',
      params: {
        'p_clinic_id': clinicId,
        'p_reason': reason ?? 'Suspended by platform administrator.',
      },
    );
    if (res is Map) return Map<String, dynamic>.from(res);
    return {'success': true, 'status': 'suspended'};
  }

  Future<Map<String, dynamic>> reactivateClinic(String clinicId) async {
    final res = await client.rpc(
      'careflow_admin_reactivate_clinic',
      params: {'p_clinic_id': clinicId},
    );
    if (res is Map) return Map<String, dynamic>.from(res);
    return {'success': true, 'status': 'approved'};
  }
}
