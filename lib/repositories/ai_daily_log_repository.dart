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
  /// Returns the AI intent, reply, structured tags, saved memories, and saved log.
  Future<Map<String, dynamic>> sendChatMessage({
    required String message,
    String? targetDate,
    List<Map<String, String>>? history,
  }) async {
    final nowLocal = DateTime.now();
    final effectiveDate =
        targetDate ?? nowLocal.toIso8601String().split('T')[0];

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
      if (history != null && history.isNotEmpty) {
        payload['history'] = history;
      }

      final res = await client.functions.invoke(
        'careflow-health-chat',
        body: payload,
      );

      Map<String, dynamic>? parsed;
      if (res.data is Map) {
        parsed = Map<String, dynamic>.from(res.data as Map);
      } else if (res.data is String) {
        final decoded = jsonDecode(res.data as String);
        if (decoded is Map) {
          parsed = Map<String, dynamic>.from(decoded);
        }
      }

      if (parsed != null &&
          parsed['reply'] != null &&
          parsed['reply'].toString().trim().isNotEmpty) {
        return parsed;
      }
    } catch (_) {
      // Handled below without fabricating timeline records or appending disclaimers.
    }

    return {
      'intent': 'general_question',
      'reply':
          'I could not reach $kAiAssistantName right now. Please check your connection and try again.',
      'should_log_to_timeline': false,
      'structured_tags': {
        'symptoms': <String>[],
        'severity': '',
        'triggers': <String>[],
        'meds_mentioned': <String>[],
        'summary': '',
      },
      'saved_memories': <Map<String, dynamic>>[],
      'log_date': effectiveDate,
      'is_error': true,
    };
  }
}
