import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/config/supabase_config.dart';
import '../repositories/auth_repository.dart';

class AuthService {
  final AuthRepository _repo = AuthRepository();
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

  User? get currentUser =>
      SupabaseConfig.isConfigured ? _repo.currentUser : null;

  /// Returns the appropriate dashboard route for the currently authenticated
  /// user based on their persistent session and role in `profiles`.
  Future<String> getInitialRoute() async {
    final user = currentUser;
    if (user == null) return '/auth/roles';
    try {
      final profile = await Supabase.instance.client
          .from('profiles')
          .select('role')
          .eq('id', user.id)
          .maybeSingle();
      final role = profile?['role']?.toString().toLowerCase().trim();
      if (role == 'doctor') {
        return '/doctor/dashboard';
      } else if (role == 'clinic' || role == 'admin') {
        return '/admin/dashboard';
      } else {
        return '/patient/dashboard';
      }
    } catch (_) {
      return '/patient/dashboard';
    }
  }
}
