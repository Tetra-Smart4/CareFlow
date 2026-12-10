import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/constants/app_constants.dart';

class AiDailyLogRepository {
  AiDailyLogRepository({
    this._client,
    this._logger,
    this.requestTimeout = defaultChatTimeout,
  });

  static const Duration defaultChatTimeout = Duration(seconds: 45);

  final SupabaseClient? _client;
  final void Function(String message)? _logger;
  final Duration requestTimeout;

  SupabaseClient get client => _client ?? Supabase.instance.client;

  void _logError(String message) {
    if (_logger != null) {
      _logger(message);
    } else {
      debugPrint(message);
    }
  }

  Map<String, dynamic> _errorResponse({
    required String effectiveDate,
    required String errorType,
    required String errorMessage,
    int? errorStatus,
  }) {
    final isGenuineOffline =
        errorStatus == 0 || errorType.contains('FunctionsFetchException');
    final friendlyReply = isGenuineOffline
        ? 'Connection issue: It looks like there is no internet connection right now. Please check your Wi-Fi or mobile data and try again.'
        : '$kAiAssistantName is taking a little extra time right now. Please try sending your question again in a moment.';

    return {
      'intent': 'general_question',
      'reply': friendlyReply,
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
      'retryable': !isGenuineOffline || errorStatus == 0,
      'error_status': errorStatus,
      'error_type': errorType,
      'error_message': errorMessage,
      'persistence': {
        'db_saved': false,
        'chat_saved': false,
      },
    };
  }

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
      final logs = List<Map<String, dynamic>>.from(res);
      await _hydrateImageSignedUrls(logs);
      return logs;
    } on PostgrestException catch (e, st) {
      _logError(
        '[AiDailyLogRepository] listLogs failed '
        '(PostgrestException code: ${e.code}, message: ${e.message}, details: ${e.details})\n$st',
      );
      return [];
    } catch (e, st) {
      _logError(
        '[AiDailyLogRepository] listLogs failed (${e.runtimeType}): $e\n$st',
      );
      return [];
    }
  }

  /// Refreshes signed URLs on uploaded image report messages stored inside `structured_tags`
  /// so image previews inside chat bubbles continue rendering after URL expiry.
  Future<void> _hydrateImageSignedUrls(
    List<Map<String, dynamic>> logs,
  ) async {
    for (final row in logs) {
      final rawTags = row['structured_tags'];
      if (rawTags is! Map) continue;
      final tags = Map<String, dynamic>.from(rawTags);
      final storagePath = (tags['storage_path'] ?? '').toString().trim();
      final mimeType = (tags['mime_type'] ?? '').toString().toLowerCase();
      final isImagePath = mimeType.startsWith('image/') ||
          RegExp(r'\.(png|jpe?g|webp|heic|heif)$', caseSensitive: false)
              .hasMatch(storagePath);

      if (storagePath.isEmpty || !isImagePath) continue;

      try {
        final signedUrl = await client.storage
            .from('careflow-reports')
            .createSignedUrl(storagePath, 3600);
        if (signedUrl.isNotEmpty) {
          tags['image_url'] = signedUrl;
          tags['file_url'] = signedUrl;
          row['structured_tags'] = tags;
          row['image_url'] = signedUrl;
          row['file_url'] = signedUrl;
          row['storage_path'] = storagePath;
          row['mime_type'] = mimeType;
        }
      } catch (_) {}
    }
  }

  /// Sends a message to the Supabase Edge Function `careflow-health-chat`.
  /// Enforces a 45-second default timeout so Edge Function cold starts or fallback
  /// paths are never prematurely aborted client-side.
  Future<Map<String, dynamic>> sendChatMessage({
    required String message,
    String? targetDate,
    String? editLogId,
    List<Map<String, String>>? history,
    Map<String, dynamic>? location,
    Duration? timeoutOverride,
  }) async {
    final nowLocal = DateTime.now();
    final effectiveDate =
        targetDate ?? nowLocal.toIso8601String().split('T')[0];

    final hour = nowLocal.hour % 12 == 0 ? 12 : nowLocal.hour % 12;
    final min = nowLocal.minute.toString().padLeft(2, '0');
    final amPm = nowLocal.hour >= 12 ? 'PM' : 'AM';
    final localTimeReadable =
        '$effectiveDate $hour:$min $amPm (${nowLocal.timeZoneName})';

    final effectiveTimeout = timeoutOverride ?? requestTimeout;
    final abortCompleter = Completer<void>();

    try {
      Map<String, String>? invokeHeaders;
      // When using sb_publishable_* keys, supabase-dart omits the Bearer header
      // if no session exists; verify and refresh the user JWT upfront so
      // careflow-health-chat receives a valid Authorization token.
      if (client.accessToken == null) {
        var session = client.auth.currentSession;
        if (session == null) {
          const msg = 'No active Supabase auth session for careflow-health-chat';
          _logError(
            '[AiDailyLogRepository] careflow-health-chat failed '
            '(AuthSessionMissingException, status: 401): $msg',
          );
          return _errorResponse(
            effectiveDate: effectiveDate,
            errorStatus: 401,
            errorType: 'AuthSessionMissingException',
            errorMessage: msg,
          );
        }

        if (session.isExpired && session.refreshToken != null) {
          final refreshed = await client.auth.refreshSession();
          session = refreshed.session ?? session;
        }

        invokeHeaders = {
          'Authorization': 'Bearer ${session.accessToken}',
        };
      }

      final payload = <String, dynamic>{
        'message': message,
        'local_time': localTimeReadable,
      };
      if (targetDate != null) {
        payload['target_date'] = targetDate;
      }
      if (editLogId != null && editLogId.isNotEmpty) {
        payload['edit_log_id'] = editLogId;
      }
      if (history != null && history.isNotEmpty) {
        payload['history'] = history;
      }
      if (location != null && location.isNotEmpty) {
        payload['location'] = location;
      }

      final res = await client.functions
          .invoke(
            'careflow-health-chat',
            headers: invokeHeaders,
            body: payload,
            abortSignal: abortCompleter.future,
          )
          .timeout(
            effectiveTimeout,
            onTimeout: () {
              if (!abortCompleter.isCompleted) {
                abortCompleter.complete();
              }
              throw TimeoutException(
                'careflow-health-chat timed out after ${effectiveTimeout.inSeconds}s',
                effectiveTimeout,
              );
            },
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

      final rawReply = parsed?['reply'] ?? parsed?['response'];
      if (res.status >= 200 &&
          res.status < 300 &&
          parsed != null &&
          rawReply != null &&
          rawReply.toString().trim().isNotEmpty) {
        parsed['reply'] ??= rawReply;
        parsed['intent'] ??= parsed['mode'];
        parsed['should_log_to_timeline'] ??= parsed['log_to_timeline'];
        return parsed;
      }

      _logError(
        '[AiDailyLogRepository] careflow-health-chat returned invalid/empty reply '
        '(status: ${res.status}, data: ${res.data})',
      );
      return _errorResponse(
        effectiveDate: effectiveDate,
        errorStatus: res.status,
        errorType: 'InvalidFunctionResponse',
        errorMessage: 'Unexpected status ${res.status} or empty reply: ${res.data}',
      );
    } on TimeoutException catch (e, st) {
      if (!abortCompleter.isCompleted) {
        abortCompleter.complete();
      }
      _logError(
        '[AiDailyLogRepository] careflow-health-chat timed out '
        '(TimeoutException, status: 408): ${e.message ?? e}\n$st',
      );
      return _errorResponse(
        effectiveDate: effectiveDate,
        errorStatus: 408,
        errorType: 'TimeoutException',
        errorMessage: e.message ?? 'Edge Function request timed out',
      );
    } on FunctionException catch (e, st) {
      _logError(
        '[AiDailyLogRepository] careflow-health-chat failed '
        '(${e.runtimeType}, status: ${e.status}, reason: ${e.reasonPhrase}, details: ${e.details})\n$st',
      );
      return _errorResponse(
        effectiveDate: effectiveDate,
        errorStatus: e.status,
        errorType: '${e.runtimeType}',
        errorMessage: '${e.details ?? e.reasonPhrase ?? e}',
      );
    } on AuthException catch (e, st) {
      final parsedStatus = int.tryParse(e.statusCode ?? '');
      _logError(
        '[AiDailyLogRepository] careflow-health-chat auth failed '
        '(${e.runtimeType}, statusCode: ${e.statusCode}, code: ${e.code}, message: ${e.message})\n$st',
      );
      return _errorResponse(
        effectiveDate: effectiveDate,
        errorStatus: parsedStatus ?? 401,
        errorType: '${e.runtimeType}',
        errorMessage: e.message,
      );
    } catch (e, st) {
      if (abortCompleter.isCompleted) {
        _logError(
          '[AiDailyLogRepository] careflow-health-chat aborted on timeout '
          '(TimeoutException, status: 408): $e\n$st',
        );
        return _errorResponse(
          effectiveDate: effectiveDate,
          errorStatus: 408,
          errorType: 'TimeoutException',
          errorMessage: 'Edge Function request timed out after ${effectiveTimeout.inSeconds}s',
        );
      }
      _logError(
        '[AiDailyLogRepository] careflow-health-chat failed (${e.runtimeType}): $e\n$st',
      );
      return _errorResponse(
        effectiveDate: effectiveDate,
        errorType: '${e.runtimeType}',
        errorMessage: e.toString(),
      );
    }
  }

  /// Updates a user's saved message in `careflow_ai_daily_logs`.
  Future<bool> editMessage({
    required String logId,
    required String newMessage,
  }) async {
    final trimmed = newMessage.trim();
    if (trimmed.isEmpty) return false;
    try {
      final res = await client.rpc(
        'careflow_edit_ai_chat_message',
        params: {'p_log_id': logId, 'p_new_message': trimmed},
      );
      if (res is Map && res['success'] == true) return true;
    } catch (e) {
      _logError('[AiDailyLogRepository] editMessage RPC fallback: $e');
    }
    try {
      await client
          .from('careflow_ai_daily_logs')
          .update({
            'raw_message': trimmed,
            'edited_at': DateTime.now().toUtc().toIso8601String(),
            'is_edited': true,
          })
          .eq('id', logId);
      return true;
    } catch (e) {
      _logError('[AiDailyLogRepository] editMessage failed: $e');
      return false;
    }
  }

  /// Deletes an individual user or AI message (or the full turn) from `careflow_ai_daily_logs`.
  Future<bool> deleteMessage({
    required String logId,
    String target = 'both',
  }) async {
    try {
      final res = await client.rpc(
        'careflow_delete_ai_chat_message',
        params: {'p_log_id': logId, 'p_target': target},
      );
      if (res is Map && res['success'] == true) return true;
    } catch (e) {
      _logError('[AiDailyLogRepository] deleteMessage RPC fallback: $e');
    }
    try {
      if (target == 'user') {
        await client
            .from('careflow_ai_daily_logs')
            .update({'raw_message': ''})
            .eq('id', logId);
      } else if (target == 'ai') {
        await client
            .from('careflow_ai_daily_logs')
            .update({'ai_reply': null})
            .eq('id', logId);
      } else {
        await client.from('careflow_ai_daily_logs').delete().eq('id', logId);
      }
      return true;
    } catch (e) {
      _logError('[AiDailyLogRepository] deleteMessage failed: $e');
      return false;
    }
  }

  /// Deletes the entire conversation thread (or filtered date) from `careflow_ai_daily_logs`.
  Future<bool> deleteChatThread({
    required String patientId,
    String? logDate,
    String? conversationId,
  }) async {
    try {
      final res = await client.rpc(
        'careflow_delete_ai_chat_thread',
        params: {
          'p_log_date': logDate,
          'p_conversation_id': conversationId,
        },
      );
      if (res is Map && res['success'] == true) return true;
    } catch (e) {
      _logError('[AiDailyLogRepository] deleteChatThread RPC fallback: $e');
    }
    try {
      var query = client
          .from('careflow_ai_daily_logs')
          .delete()
          .eq('patient_id', patientId);
      if (conversationId != null && conversationId.isNotEmpty) {
        query = query.eq('conversation_id', conversationId);
      } else if (logDate != null && logDate.isNotEmpty) {
        query = query.eq('log_date', logDate);
      }
      await query;
      return true;
    } catch (e) {
      _logError('[AiDailyLogRepository] deleteChatThread failed: $e');
      return false;
    }
  }

  /// Loads approved clinics & hospitals for clickable medicine/clinic/emergency links.
  Future<List<Map<String, dynamic>>> fetchNearbyClinics({
    String? specialtyHint,
    int limit = 25,
  }) async {
    try {
      final res = await client
          .from('clinics')
          .select(
            'id, name, address, city, state, pincode, phone, clinic_type, latitude, longitude, rating, status, is_approved',
          )
          .or('status.eq.approved,is_approved.eq.true')
          .limit(limit);
      final list = List<Map<String, dynamic>>.from(res).where((c) {
        final st = (c['status'] ?? '').toString().toLowerCase();
        if (st == 'rejected' || st == 'suspended') return false;
        return st == 'approved' || c['is_approved'] == true;
      }).toList();
      if (specialtyHint != null && specialtyHint.trim().isNotEmpty) {
        final hint = specialtyHint.trim().toLowerCase();
        list.sort((a, b) {
          final matchA = (a['clinic_type'] ?? a['name'] ?? '')
                  .toString()
                  .toLowerCase()
                  .contains(hint)
              ? 0
              : 1;
          final matchB = (b['clinic_type'] ?? b['name'] ?? '')
                  .toString()
                  .toLowerCase()
                  .contains(hint)
              ? 0
              : 1;
          return matchA.compareTo(matchB);
        });
      }
      return list;
    } catch (e) {
      _logError('[AiDailyLogRepository] fetchNearbyClinics failed: $e');
      return [];
    }
  }

  /// Best-effort client caretaker notification during CareFlow AI emergency events.
  Future<Map<String, dynamic>> notifyEmergencyContactIfConfigured({
    required String emergencyMessage,
  }) async {
    try {
      final user = client.auth.currentUser;
      if (user == null) return const {'notified': false};

      List<Map<String, dynamic>> contacts = [];
      try {
        final rows = await client
            .from('emergency_contacts')
            .select()
            .eq('patient_id', user.id)
            .limit(3);
        contacts = List<Map<String, dynamic>>.from(rows);
      } catch (_) {}

      if (contacts.isEmpty) {
        try {
          final rows = await client
              .from('careflow_emergency_contacts')
              .select()
              .eq('patient_id', user.id)
              .limit(3);
          contacts = List<Map<String, dynamic>>.from(rows);
        } catch (_) {}
      }

      if (contacts.isEmpty) return const {'notified': false};
      final primary = contacts.first;
      final caretakerName = (primary['name'] ?? 'Emergency Contact').toString().trim();
      final caretakerPhone = (primary['phone'] ?? '').toString().trim();

      String patientName = 'CareFlow Patient';
      try {
        final prof = await client
            .from('profiles')
            .select('full_name')
            .eq('id', user.id)
            .maybeSingle();
        if (prof?['full_name'] != null &&
            prof!['full_name'].toString().trim().isNotEmpty) {
          patientName = prof['full_name'].toString().trim();
        }
      } catch (_) {}

      var notified = false;
      for (final c in contacts) {
        final uid = c['caretaker_user_id']?.toString().trim();
        if (uid != null && uid.isNotEmpty) {
          await client.from('careflow_notifications').insert({
            'user_id': uid,
            'title': 'Emergency Alert',
            'body':
                'Emergency Alert: $patientName reported an urgent situation ("${emergencyMessage.trim()}") in CareFlow AI. Please check on them right away.',
            'type': 'emergency_alert',
            'is_read': false,
          });
          notified = true;
        }
      }

      return {
        'notified': notified,
        'caretaker_notified': notified,
        'caretaker_name': caretakerName,
        'caretaker_phone': caretakerPhone,
      };
    } catch (_) {
      return const {'notified': false};
    }
  }
}
