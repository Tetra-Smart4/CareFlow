import 'package:supabase_flutter/supabase_flutter.dart';

class NotificationRepository {
  SupabaseClient get client => Supabase.instance.client;

  Future<List<Map<String, dynamic>>> list({String? userId}) async {
    final targetUserId = userId ?? client.auth.currentUser?.id;
    try {
      var q = client.from('careflow_notifications').select();
      if (targetUserId != null) q = q.eq('user_id', targetUserId);
      final data = await q.order('created_at', ascending: false);
      return List<Map<String, dynamic>>.from(data);
    } catch (_) {
      var q = client.from('notifications').select();
      if (targetUserId != null) q = q.eq('user_id', targetUserId);
      final data = await q.order('created_at', ascending: false);
      return List<Map<String, dynamic>>.from(data);
    }
  }

  Future<void> markRead(String id) async {
    await markAsRead(id);
  }

  Future<void> markAsRead(String id) async {
    try {
      await client
          .from('careflow_notifications')
          .update({'is_read': true})
          .eq('id', id);
    } catch (_) {
      await client.from('notifications').update({'is_read': true}).eq('id', id);
    }
  }

  Future<void> markAllAsRead({String? userId}) async {
    final targetUserId = userId ?? client.auth.currentUser?.id;
    if (targetUserId == null) return;
    try {
      await client
          .from('careflow_notifications')
          .update({'is_read': true})
          .eq('user_id', targetUserId)
          .eq('is_read', false);
    } catch (_) {
      await client
          .from('notifications')
          .update({'is_read': true})
          .eq('user_id', targetUserId)
          .eq('is_read', false);
    }
  }

  Future<Map<String, dynamic>> create(Map<String, dynamic> values) async {
    try {
      final data = await client
          .from('careflow_notifications')
          .insert(values)
          .select()
          .single();
      return Map<String, dynamic>.from(data);
    } catch (_) {
      final data = await client
          .from('notifications')
          .insert(values)
          .select()
          .single();
      return Map<String, dynamic>.from(data);
    }
  }

  /// Sends a notification directly to a patient account via RPC (with table fallback).
  Future<void> notifyPatient({
    required String patientId,
    required String title,
    required String body,
    String type = 'general',
    String? referenceId,
  }) async {
    try {
      await client.rpc(
        'careflow_clinic_notify_patient',
        params: {
          'p_patient_id': patientId,
          'p_title': title,
          'p_body': body,
          'p_type': type,
          'p_reference_id': ?referenceId,
        },
      );
      return;
    } catch (_) {}

    try {
      await client.from('careflow_notifications').insert({
        'user_id': patientId,
        'title': title,
        'body': body,
        'message': body,
        'type': type,
        'reference_id': ?referenceId,
        'is_read': false,
      });
    } catch (_) {}
  }
}
