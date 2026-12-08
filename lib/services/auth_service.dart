import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/config/supabase_config.dart';
import '../repositories/auth_repository.dart';

class AuthResult {
  final bool success;
  final String? error;
  final String? destinationRoute;

  const AuthResult({
    required this.success,
    this.error,
    this.destinationRoute,
  });
}

class AuthService {
  final AuthRepository _repo = AuthRepository();

  SupabaseClient get _client => Supabase.instance.client;

  Future<bool> signIn(String email, String password) async {
    if (!SupabaseConfig.isConfigured) return true;
    await _repo.signIn(email, password);
    return true;
  }

  Future<bool> signUp(String email, String password) async {
    if (!SupabaseConfig.isConfigured) return true;
    await _repo.signUp(email, password);
    return true;
  }

  Future<void> signOut() async {
    if (SupabaseConfig.isConfigured) await _repo.signOut();
  }

  User? get currentUser {
    if (!SupabaseConfig.isConfigured) return null;
    try {
      return _repo.currentUser;
    } catch (_) {
      return null;
    }
  }

  /// Registers a patient account and immediately provisions `profiles` (role='patient')
  /// and `patients` rows.
  Future<AuthResult> registerPatient({
    required String email,
    required String password,
    required String fullName,
    String phone = '',
    DateTime? dateOfBirth,
    String? gender,
    String? address,
    String? city,
    String? state,
    String? pincode,
  }) async {
    try {
      final cleanEmail = email.trim().toLowerCase();
      final res = await _client.auth.signUp(
        email: cleanEmail,
        password: password,
        data: {
          'full_name': fullName.trim(),
          'role': 'patient',
        },
      );

      final user = res.user;
      if (user == null) {
        return const AuthResult(
          success: false,
          error: 'Signup completed without a user record.',
        );
      }

      if (res.session != null) {
        final dobStr = dateOfBirth == null
            ? null
            : '${dateOfBirth.year.toString().padLeft(4, '0')}-${dateOfBirth.month.toString().padLeft(2, '0')}-${dateOfBirth.day.toString().padLeft(2, '0')}';

        final profilePayload = <String, dynamic>{
          'id': user.id,
          'full_name': fullName.trim(),
          'email': cleanEmail,
          'role': 'patient',
          'status': 'active',
          if (phone.trim().isNotEmpty) 'phone': phone.trim(),
          if (dobStr != null) 'date_of_birth': dobStr,
          if (gender != null && gender.trim().isNotEmpty) 'gender': gender.trim(),
          if (address != null && address.trim().isNotEmpty) 'address': address.trim(),
          if (city != null && city.trim().isNotEmpty) 'city': city.trim(),
          if (state != null && state.trim().isNotEmpty) 'state': state.trim(),
          if (pincode != null && pincode.trim().isNotEmpty) 'pincode': pincode.trim(),
        };

        try {
          await _client.from('profiles').upsert(profilePayload);
        } catch (_) {
          // Minimal fallback if optional columns differ on older schema
          try {
            await _client.from('profiles').upsert({
              'id': user.id,
              'full_name': fullName.trim(),
              'email': cleanEmail,
              'role': 'patient',
              if (phone.trim().isNotEmpty) 'phone': phone.trim(),
            });
          } catch (_) {}
        }

        try {
          await _client.from('patients').upsert({'id': user.id});
        } catch (_) {}
      }

      return AuthResult(
        success: true,
        destinationRoute:
            res.session != null ? '/patient/dashboard' : '/auth/patient-login',
      );
    } on AuthException catch (e) {
      return AuthResult(success: false, error: e.message);
    } catch (e) {
      return AuthResult(success: false, error: e.toString());
    }
  }

  /// Registers a clinic account with `clinics.status = 'pending'` awaiting platform admin approval.
  Future<AuthResult> registerClinic({
    required String email,
    required String password,
    required String clinicName,
    required String contactName,
    required String phone,
    String? address,
    String? city,
    String? state,
    String? pincode,
    String? clinicType,
    String? about,
  }) async {
    try {
      final cleanEmail = email.trim().toLowerCase();
      final res = await _client.auth.signUp(
        email: cleanEmail,
        password: password,
        data: {
          'full_name': contactName.trim(),
          'clinic_name': clinicName.trim(),
          'role': 'clinic',
        },
      );

      final user = res.user;
      if (user == null) {
        return const AuthResult(
          success: false,
          error: 'Clinic registration did not return a user record.',
        );
      }

      if (res.session != null) {
        try {
          await _client.from('profiles').upsert({
            'id': user.id,
            'full_name': contactName.trim(),
            'email': cleanEmail,
            'role': 'clinic',
            'clinic_name': clinicName.trim(),
            'status': 'active',
            if (phone.trim().isNotEmpty) 'phone': phone.trim(),
            if (city != null && city.trim().isNotEmpty) 'city': city.trim(),
            if (state != null && state.trim().isNotEmpty) 'state': state.trim(),
            if (pincode != null && pincode.trim().isNotEmpty) 'pincode': pincode.trim(),
          });
        } catch (_) {}

        try {
          await _client.from('clinics').upsert({
            'id': user.id,
            'name': clinicName.trim(),
            'email': cleanEmail,
            'phone': phone.trim(),
            'status': 'pending',
            if (address != null && address.trim().isNotEmpty) 'address': address.trim(),
            if (city != null && city.trim().isNotEmpty) 'city': city.trim(),
            if (state != null && state.trim().isNotEmpty) 'state': state.trim(),
            if (pincode != null && pincode.trim().isNotEmpty) 'pincode': pincode.trim(),
            if (clinicType != null && clinicType.trim().isNotEmpty)
              'clinic_type': clinicType.trim(),
            if (about != null && about.trim().isNotEmpty) 'description': about.trim(),
          });
        } catch (_) {}
      }

      return AuthResult(
        success: true,
        destinationRoute:
            res.session != null ? '/clinic/pending' : '/auth/admin-login',
      );
    } on AuthException catch (e) {
      return AuthResult(success: false, error: e.message);
    } catch (e) {
      return AuthResult(success: false, error: e.toString());
    }
  }

  /// Fetches clinic approval status (`pending`, `approved`, `rejected`, `suspended`).
  Future<String> getClinicApprovalStatus(String userId) async {
    try {
      final clinic = await _client
          .from('clinics')
          .select('status')
          .eq('id', userId)
          .maybeSingle();
      final status = clinic?['status']?.toString().trim().toLowerCase();
      if (status != null && status.isNotEmpty) return status;
    } catch (_) {}
    return 'pending';
  }

  /// Fetches doctor approval status (`pending_admin`, `approved`, `rejected`, `suspended`).
  Future<String> getDoctorApprovalStatus(String userId) async {
    try {
      final doc = await _client
          .from('doctors')
          .select('approval_status')
          .eq('id', userId)
          .maybeSingle();
      final docStatus = doc?['approval_status']?.toString().trim().toLowerCase();
      if (docStatus != null && docStatus.isNotEmpty) {
        if (docStatus == 'active') return 'approved';
        return docStatus;
      }
    } catch (_) {}

    try {
      final profile = await _client
          .from('profiles')
          .select('status')
          .eq('id', userId)
          .maybeSingle();
      final pStatus = profile?['status']?.toString().trim().toLowerCase();
      if (pStatus == 'active') return 'approved';
      if (pStatus != null && pStatus.isNotEmpty) return pStatus;
    } catch (_) {}

    return 'pending_admin';
  }

  /// Fetches profile status (`active`, `suspended`, `rejected`, `pending`).
  Future<String> getProfileStatus(String userId) async {
    try {
      final profile = await _client
          .from('profiles')
          .select('status')
          .eq('id', userId)
          .maybeSingle();
      final status = profile?['status']?.toString().trim().toLowerCase();
      if (status != null && status.isNotEmpty) return status;
    } catch (_) {}
    return 'active';
  }

  /// Resolves the destination route for an authenticated user ID and DB role,
  /// enforcing clinic and doctor Platform Admin approval status.
  Future<String> resolveRouteForRole({
    required String userId,
    required String? role,
  }) async {
    final normalized = role?.trim().toLowerCase();
    if (normalized == 'platform_admin') {
      return '/admin/platform-dashboard';
    }
    if (normalized == 'doctor') {
      final docStatus = await getDoctorApprovalStatus(userId);
      if (docStatus == 'approved') {
        return '/doctor/dashboard';
      }
      return '/auth/doctor-login';
    }
    if (normalized == 'family') {
      return '/family/dashboard';
    }
    if (normalized == 'staff') {
      return '/staff/dashboard';
    }
    if (normalized == 'clinic' || normalized == 'admin') {
      final approvalStatus = await getClinicApprovalStatus(userId);
      if (approvalStatus == 'pending') return '/clinic/pending';
      if (approvalStatus == 'rejected' || approvalStatus == 'suspended') {
        return '/clinic/rejected';
      }
      return '/clinic/dashboard';
    }
    final pStatus = await getProfileStatus(userId);
    if (pStatus == 'suspended' || pStatus == 'rejected') {
      return '/auth/patient-login';
    }
    return '/patient/dashboard';
  }

  /// Returns the appropriate dashboard route for the currently authenticated
  /// user based on their persistent session and role in `profiles`.
  Future<String> getInitialRoute() async {
    final user = currentUser;
    if (user == null) return '/auth/roles';
    try {
      final profile = await _client
          .from('profiles')
          .select('role')
          .eq('id', user.id)
          .maybeSingle();
      final role = profile?['role']?.toString().toLowerCase().trim();
      return await resolveRouteForRole(userId: user.id, role: role);
    } catch (_) {
      return '/patient/dashboard';
    }
  }
}
