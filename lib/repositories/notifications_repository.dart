import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/careflow_notification.dart';

/// Repository for the unified 12-type CareFlow Notification Hub:
/// `public.notifications`, `public.notification_preferences`, and
/// `public.doctor_follows`.
class NotificationsRepository {
  SupabaseClient? get _safeClient {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  String? get _currentUserId => _safeClient?.auth.currentUser?.id;

  bool _isSilentOnlyRow(Map<String, dynamic> row) {
    final payload = row['data_payload'];
    if (payload is Map) {
      return payload['silent_only'] == true;
    }
    return false;
  }

  /// Loads inbox notifications newest-first with pagination.
  /// Falls back cleanly to legacy `careflow_notifications` if needed.
  Future<List<CareFlowNotification>> fetchInbox({
    String? userId,
    int limit = 40,
    int offset = 0,
  }) async {
    final client = _safeClient;
    final uid = userId ?? _currentUserId;
    if (client == null || uid == null || uid.isEmpty) return [];

    try {
      final rows = await client
          .from('notifications')
          .select()
          .eq('user_id', uid)
          .order('created_at', ascending: false)
          .range(offset, offset + limit - 1);
      return List<Map<String, dynamic>>.from(rows)
          .where((r) => !_isSilentOnlyRow(r))
          .map(CareFlowNotification.fromJson)
          .toList();
    } catch (_) {
      try {
        final rows = await client
            .from('careflow_notifications')
            .select()
            .eq('user_id', uid)
            .order('created_at', ascending: false)
            .range(offset, offset + limit - 1);
        return List<Map<String, dynamic>>.from(rows)
            .map(CareFlowNotification.fromJson)
            .toList();
      } catch (e) {
        debugPrint('NotificationsRepository.fetchInbox error: $e');
        return [];
      }
    }
  }

  /// Counts unread rows in `public.notifications` for the bell badge.
  Future<int> fetchUnreadCount({String? userId}) async {
    final client = _safeClient;
    final uid = userId ?? _currentUserId;
    if (client == null || uid == null || uid.isEmpty) return 0;

    try {
      final rows = await client
          .from('notifications')
          .select('id, data_payload')
          .eq('user_id', uid)
          .eq('is_read', false);
      return List<Map<String, dynamic>>.from(rows)
          .where((r) => !_isSilentOnlyRow(r))
          .length;
    } catch (_) {
      try {
        final rows = await client
            .from('careflow_notifications')
            .select('id')
            .eq('user_id', uid)
            .eq('is_read', false);
        return (rows as List).length;
      } catch (_) {
        return 0;
      }
    }
  }

  /// Streams live unread counts via Supabase Realtime for `public.notifications`.
  Stream<int> watchUnreadCount({String? userId}) {
    final client = _safeClient;
    final uid = userId ?? _currentUserId;
    if (client == null || uid == null || uid.isEmpty) {
      return Stream<int>.value(0);
    }

    try {
      return client
          .from('notifications')
          .stream(primaryKey: ['id'])
          .eq('user_id', uid)
          .map(
            (rows) => rows
                .where((r) => r['is_read'] != true && !_isSilentOnlyRow(r))
                .length,
          )
          .handleError((_) {});
    } catch (_) {
      return Stream<int>.value(0);
    }
  }

  /// Marks a single notification read (`is_read = true, read_at = now()`).
  Future<void> markRead(String notificationId) async {
    final client = _safeClient;
    if (client == null || notificationId.isEmpty) return;

    final nowIso = DateTime.now().toUtc().toIso8601String();
    try {
      await client
          .from('notifications')
          .update({'is_read': true, 'read_at': nowIso})
          .eq('id', notificationId);
    } catch (_) {
      try {
        await client
            .from('careflow_notifications')
            .update({'is_read': true})
            .eq('id', notificationId);
      } catch (_) {}
    }
  }

  /// Marks all unread notifications read for the current user.
  Future<void> markAllRead({String? userId}) async {
    final client = _safeClient;
    final uid = userId ?? _currentUserId;
    if (client == null || uid == null || uid.isEmpty) return;

    try {
      await client.rpc('careflow_mark_all_notifications_read');
      return;
    } catch (_) {}

    final nowIso = DateTime.now().toUtc().toIso8601String();
    try {
      await client
          .from('notifications')
          .update({'is_read': true, 'read_at': nowIso})
          .eq('user_id', uid)
          .eq('is_read', false);
    } catch (_) {
      try {
        await client
            .from('careflow_notifications')
            .update({'is_read': true})
            .eq('user_id', uid)
            .eq('is_read', false);
      } catch (_) {}
    }
  }

  /// Loads `public.notification_preferences` or sensible defaults.
  Future<NotificationPreferences> loadPreferences({String? userId}) async {
    final client = _safeClient;
    final uid = userId ?? _currentUserId ?? '';
    if (client == null || uid.isEmpty) {
      return NotificationPreferences(userId: uid);
    }

    try {
      final row = await client
          .from('notification_preferences')
          .select()
          .eq('user_id', uid)
          .maybeSingle();
      if (row != null) {
        return NotificationPreferences.fromJson(
          Map<String, dynamic>.from(row),
        );
      }
    } catch (e) {
      debugPrint('loadPreferences fallback to defaults: $e');
    }
    return NotificationPreferences(userId: uid);
  }

  /// Persists `public.notification_preferences`.
  Future<void> savePreferences(NotificationPreferences prefs) async {
    final client = _safeClient;
    if (client == null || prefs.userId.isEmpty) return;
    await client.from('notification_preferences').upsert(prefs.toJson());
  }

  /// Returns whether the patient is following [doctorId] for availability alerts.
  Future<bool> isFollowingDoctor({
    required String doctorId,
    String? patientId,
  }) async {
    final client = _safeClient;
    final uid = patientId ?? _currentUserId;
    if (client == null || uid == null || uid.isEmpty || doctorId.isEmpty) {
      return false;
    }

    try {
      final row = await client
          .from('doctor_follows')
          .select('id')
          .eq('patient_id', uid)
          .eq('doctor_id', doctorId)
          .maybeSingle();
      return row != null;
    } catch (_) {
      return false;
    }
  }

  /// Toggles following [doctorId] and returns the updated state.
  Future<bool> toggleFollowDoctor({
    required String doctorId,
    required bool currentlyFollowing,
    String? patientId,
  }) async {
    final client = _safeClient;
    final uid = patientId ?? _currentUserId;
    if (client == null || uid == null || uid.isEmpty || doctorId.isEmpty) {
      return currentlyFollowing;
    }

    if (currentlyFollowing) {
      await client
          .from('doctor_follows')
          .delete()
          .eq('patient_id', uid)
          .eq('doctor_id', doctorId);
      return false;
    } else {
      await client.from('doctor_follows').upsert(
        {'patient_id': uid, 'doctor_id': doctorId},
        onConflict: 'patient_id,doctor_id',
      );
      return true;
    }
  }
}
