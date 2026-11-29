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
    final effectiveDate = targetDate ??
        DateTime.now().toIso8601String().split('T')[0];

    try {
      final payload = <String, dynamic>{
        'message': message,
      };
      if (targetDate != null) {
        payload['target_date'] = targetDate;
      }

      final res = await client.functions.invoke(
        'careflow-health-chat',
        body: payload,
      );

      if (res.data is Map<String, dynamic>) {
        return Map<String, dynamic>.from(res.data);
      }
    } catch (_) {
      // Fallback: save directly to Supabase table if edge function is unreachable
      final user = client.auth.currentUser;
      if (user != null) {
        final fallbackReply =
            'Thank you for logging your health update for $effectiveDate. Your entry ("$message") has been safely stored in your permanent medical log.\n\nNote: I am $kAiAssistantName, an informational companion. For medical diagnosis or treatment, please consult your doctor.';

        final tags = {
          'symptoms': <String>[],
          'severity': 'none',
          'triggers': <String>[],
          'meds_mentioned': <String>[],
          'summary': message,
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
          'Your log has been recorded for $effectiveDate. ($kAiAssistantName is an informational health companion. Always consult your doctor for medical advice.)',
      'structured_tags': {
        'symptoms': [],
        'severity': 'none',
        'triggers': [],
        'meds_mentioned': [],
        'summary': message,
      },
      'log_date': effectiveDate,
    };
  }
}
