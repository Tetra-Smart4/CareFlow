import 'package:supabase_flutter/supabase_flutter.dart';

class AuthRepository {
  SupabaseClient get client => Supabase.instance.client;

  static String normalizeEmail(String email) => email.trim().toLowerCase();

  Future<AuthResponse> signIn(String email, String password) =>
      client.auth.signInWithPassword(
        email: normalizeEmail(email),
        password: password,
      );

  Future<AuthResponse> signUp(
    String email,
    String password, {
    Map<String, dynamic>? data,
  }) =>
      client.auth.signUp(
        email: normalizeEmail(email),
        password: password,
        data: data,
      );

  Future<void> signOut() => client.auth.signOut();
  User? get currentUser => client.auth.currentUser;
}
