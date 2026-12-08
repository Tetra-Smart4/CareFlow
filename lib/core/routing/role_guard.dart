import 'package:supabase_flutter/supabase_flutter.dart';

import '../constants/role_constants.dart';

class RoleGuard {
  const RoleGuard();

  bool canEnter({required String currentRole, required String requiredRole}) =>
      _matches(currentRole, {requiredRole});

  bool canEnterAny({
    required String currentRole,
    required Set<String> allowedRoles,
  }) =>
      _matches(currentRole, allowedRoles);

  static bool _matches(String currentRole, Set<String> allowedRoles) {
    final normalized = currentRole.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    if (allowedRoles.contains(normalized)) return true;
    if ((normalized == RoleConstants.admin || normalized == RoleConstants.clinic) &&
        (allowedRoles.contains(RoleConstants.admin) ||
            allowedRoles.contains(RoleConstants.clinic))) {
      return true;
    }
    return false;
  }

  /// Resolves the signed-in user's role from `profiles.role` (or JWT metadata fallback).
  Future<String?> fetchCurrentRole() async {
    try {
      final client = Supabase.instance.client;
      final user = client.auth.currentUser;
      if (user == null) return null;
      final prof = await client
          .from('profiles')
          .select('role')
          .eq('id', user.id)
          .maybeSingle();
      final dbRole = prof?['role']?.toString().trim().toLowerCase();
      if (dbRole != null && dbRole.isNotEmpty) return dbRole;
      return user.userMetadata?['role']?.toString().trim().toLowerCase();
    } catch (_) {
      return null;
    }
  }
}
