import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/supabase_config.dart';

class AuthGuard {
  const AuthGuard();

  bool canEnter({bool? authenticated}) {
    if (authenticated != null) return authenticated;
    if (!SupabaseConfig.isConfigured) return true;
    try {
      return Supabase.instance.client.auth.currentUser != null;
    } catch (_) {
      return false;
    }
  }
}
