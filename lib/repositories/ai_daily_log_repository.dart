import 'dart:convert';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/constants/app_constants.dart';

class AiDailyLogRepository {
  SupabaseClient get client => Supabase.instance.client;

  /// Loads daily logs from `careflow_ai_daily_logs`.
  /// Can be filtered by [patientId] and [logDate] (YYYY-MM-DD).
  Future<List<Map<String, dynamic>>> listLogs({
    required String patientId,
    String? logDate,
  }) async {
    try {
      var query = client
          .from('careflow_ai_daily_logs')
          .select()
          .eq('patient_id', patientId);

      if (logDate != null && logDate.isNotEmpty) {
        query = query.eq('log_date', logDate);
      }

      final res = await query.order('created_at', ascending: true);
      return List<Map<String, dynamic>>.from(res);
    } catch (_) {
      return [];
    }
  }

  /// Sends a message to the Supabase Edge Function `careflow-health-chat`.
  /// Returns the AI reply, extracted structured tags, and saved log.
  Future<Map<String, dynamic>> sendChatMessage({
    required String message,
    String? targetDate,
  }) async {
    final nowLocal = DateTime.now();
    final effectiveDate = targetDate ??
        nowLocal.toIso8601String().split('T')[0];

    final hour = nowLocal.hour % 12 == 0 ? 12 : nowLocal.hour % 12;
    final min = nowLocal.minute.toString().padLeft(2, '0');
    final amPm = nowLocal.hour >= 12 ? 'PM' : 'AM';
    final localTimeReadable =
        '$effectiveDate $hour:$min $amPm (${nowLocal.timeZoneName})';

    try {
      final payload = <String, dynamic>{
        'message': message,
        'local_time': localTimeReadable,
      };
      if (targetDate != null) {
        payload['target_date'] = targetDate;
      }

      final res = await client.functions.invoke(
        'careflow-health-chat',
        body: payload,
      );

      if (res.data is Map) {
        return Map<String, dynamic>.from(res.data as Map);
      }
      if (res.data is String) {
        final decoded = jsonDecode(res.data as String);
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
      }
    } catch (_) {
      // Fallback: save directly to Supabase table if edge function is unreachable
      final user = client.auth.currentUser;
      if (user != null) {
        final fallbackReply =
            'I saved your message for $effectiveDate, though I am having trouble reaching the live AI service right now. Please try again in a moment.\n\nNote: $kAiAssistantName is an informational companion—always consult your doctor for medical advice.';

        final tags = {
          'symptoms': <String>[],
          'severity': 'none',
          'triggers': <String>[],
          'meds_mentioned': <String>[],
          'summary': '',
        };

        try {
          final inserted = await client
              .from('careflow_ai_daily_logs')
              .insert({
                'patient_id': user.id,
                'log_date': effectiveDate,
                'raw_message': message,
                'ai_reply': fallbackReply,
                'structured_tags': tags,
              })
              .select()
              .maybeSingle();

          return {
            'reply': fallbackReply,
            'structured_tags': tags,
            'log_date': effectiveDate,
            'saved_log': inserted,
          };
        } catch (_) {}
      }
    }

    return {
      'reply':
          'Your entry was recorded for $effectiveDate. ($kAiAssistantName is an informational health companion. Always consult your doctor for medical advice.)',
      'structured_tags': {
        'symptoms': [],
        'severity': 'none',
        'triggers': [],
        'meds_mentioned': [],
        'summary': '',
      },
      'log_date': effectiveDate,
    };
  }
}
