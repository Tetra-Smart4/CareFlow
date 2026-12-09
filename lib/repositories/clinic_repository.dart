import 'package:supabase_flutter/supabase_flutter.dart';

class ClinicRepository {
  SupabaseClient get client => Supabase.instance.client;

  Future<List<Map<String, dynamic>>> list({String? orderBy}) async {
    final query = client.from('clinics').select();
    final result = orderBy == null ? await query : await query.order(orderBy);
    return List<Map<String, dynamic>>.from(result);
  }

  Future<Map<String, dynamic>?> getById(String id) async {
    final direct = await client.from('clinics').select().eq('id', id).maybeSingle();
    if (direct != null) return direct;
    try {
      return await client
          .from('clinics')
          .select()
          .or('owner_id.eq.$id,user_id.eq.$id')
          .limit(1)
          .maybeSingle();
    } catch (_) {
      return null;
    }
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
    List<Map<String, dynamic>> clinicsRows = [];
    try {
      final result = await client
          .from('clinics')
          .select()
          .or('status.eq.pending,is_approved.eq.false')
          .order('created_at', ascending: false);
      clinicsRows = List<Map<String, dynamic>>.from(result);
    } catch (_) {
      try {
        final result = await client
            .from('clinics')
            .select()
            .eq('status', 'pending');
        clinicsRows = List<Map<String, dynamic>>.from(result);
      } catch (_) {}
    }

    // Filter out explicitly approved/rejected/suspended rows cleanly
    final pendingMap = <String, Map<String, dynamic>>{};
    for (final raw in clinicsRows) {
      final row = Map<String, dynamic>.from(raw);
      final status = (row['status'] ?? 'pending').toString().trim().toLowerCase();
      final isApproved = row['is_approved'] == true;
      if (status == 'approved' ||
          status == 'rejected' ||
          status == 'suspended' ||
          isApproved) {
        continue;
      }
      final id = (row['id'] ?? row['owner_id'] ?? row['user_id'] ?? '').toString();
      if (id.isNotEmpty) {
        pendingMap[id] = row;
      }
    }

    // Fallback: inspect `profiles` where role='clinic' and status='pending' so no registration is missed
    try {
      final profileRows = await client
          .from('profiles')
          .select()
          .eq('role', 'clinic')
          .eq('status', 'pending');
      for (final p in profileRows) {
        final id = (p['id'] ?? '').toString();
        if (id.isEmpty) continue;
        if (pendingMap.containsKey(id)) {
          final existing = pendingMap[id]!;
          if ((existing['contact_person'] ?? '').toString().trim().isEmpty &&
              (p['full_name'] ?? '').toString().trim().isNotEmpty) {
            existing['contact_person'] = p['full_name'];
          }
          if ((existing['phone'] ?? '').toString().trim().isEmpty &&
              (p['phone'] ?? '').toString().trim().isNotEmpty) {
            existing['phone'] = p['phone'];
          }
          if ((existing['city'] ?? '').toString().trim().isEmpty &&
              (p['city'] ?? '').toString().trim().isNotEmpty) {
            existing['city'] = p['city'];
          }
        } else {
          pendingMap[id] = {
            'id': id,
            'owner_id': id,
            'user_id': id,
            'name': p['clinic_name'] ?? p['full_name'] ?? 'CareFlow Clinic',
            'clinic_name': p['clinic_name'] ?? p['full_name'],
            'contact_person': p['full_name'],
            'email': p['email'] ?? '',
            'phone': p['phone'] ?? '',
            'city': p['city'] ?? '',
            'status': 'pending',
            'is_approved': false,
          };
        }
      }
    } catch (_) {}

    return pendingMap.values.toList();
  }

  Future<List<Map<String, dynamic>>> getPendingClinicNotifications() async {
    try {
      final user = client.auth.currentUser;
      var query = client
          .from('careflow_notifications')
          .select()
          .eq('type', 'clinic_registration');
      if (user != null) {
        query = query.eq('user_id', user.id);
      }
      final result = await query.order('created_at', ascending: false).limit(20);
      return List<Map<String, dynamic>>.from(result);
    } catch (_) {
      return [];
    }
  }

  Future<Map<String, dynamic>> approveClinic(String clinicId) async {
    try {
      final res = await client.rpc(
        'careflow_admin_approve_clinic',
        params: {'p_clinic_id': clinicId},
      );
      if (res is Map) return Map<String, dynamic>.from(res);
      return {'success': true, 'status': 'approved', 'is_approved': true};
    } catch (_) {
      await client.from('clinics').update({
        'status': 'approved',
        'is_approved': true,
        'approved_at': DateTime.now().toUtc().toIso8601String(),
        'rejection_reason': null,
      }).eq('id', clinicId);
      await client
          .from('profiles')
          .update({'status': 'approved'})
          .eq('id', clinicId);
      return {'success': true, 'status': 'approved', 'is_approved': true};
    }
  }

  Future<Map<String, dynamic>> rejectClinic(
    String clinicId, {
    String? reason,
  }) async {
    final finalReason = (reason != null && reason.trim().isNotEmpty)
        ? reason.trim()
        : 'Rejected by platform administrator.';
    try {
      final res = await client.rpc(
        'careflow_admin_reject_clinic',
        params: {
          'p_clinic_id': clinicId,
          'p_reason': finalReason,
        },
      );
      if (res is Map) return Map<String, dynamic>.from(res);
      return {'success': true, 'status': 'rejected', 'is_approved': false};
    } catch (_) {
      await client.from('clinics').update({
        'status': 'rejected',
        'is_approved': false,
        'rejection_reason': finalReason,
      }).eq('id', clinicId);
      await client
          .from('profiles')
          .update({'status': 'rejected'})
          .eq('id', clinicId);
      return {'success': true, 'status': 'rejected', 'is_approved': false};
    }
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
