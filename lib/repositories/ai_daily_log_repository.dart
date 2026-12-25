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

  static const Duration defaultChatTimeout = Duration(seconds: 15);
  static const Duration _localFallbackQueryTimeout = Duration(seconds: 4);

  final SupabaseClient? _client;
  final void Function(String message)? _logger;
  final Duration requestTimeout;
  List<Map<String, dynamic>> _cachedLogs = const [];

  SupabaseClient get client => _client ?? Supabase.instance.client;

  /// Stores the active chat screen's loaded logs so personal health summaries
  /// can still answer cleanly if the Edge Function is offline or slow.
  void updateCachedLogs(List<Map<String, dynamic>> logs) {
    _cachedLogs = logs.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  static final RegExp _thirdPersonPattern = RegExp(
    r'\b(my\s+(?:sister|brother|friend|mother|mom|father|dad|wife|husband|son|daughter)|one\s+(?:girl|boy|friend)|a\s+(?:girl|boy|friend)|someone|somebody|for\s+her|for\s+him|she\s+got|he\s+got|his\s+health|her\s+health)\b',
    caseSensitive: false,
  );

  static final RegExp _foodDietPattern = RegExp(
    r'\b(food|foods|eat|eating|diet|meal|meals|breakfast|lunch|dinner|fruit|fruits|vegetable|vegetables|juice|drink|drinks|nutrition)\b',
    caseSensitive: false,
  );

  static final RegExp _personalSummaryPattern = RegExp(
    r'\b(say\s+what\s+about\s+me|say\s+about\s+me|tell\s+me\s+about\s+me|what\s+about\s+me|about\s+me|my\s+(?:overall\s+)?health|overall\s+health|what\s+(?:did|do)\s+i\s+(?:got|get|have)(?:\s+today)?|what\s+i\s+got|my\s+(?:health\s+)?status|my\s+(?:health\s+)?summary|my\s+(?:health\s+)?profile|how\s+am\s+i\s+(?:doing|today)?)\b',
    caseSensitive: false,
  );

  /// Returns true when [message] asks for a first-person health profile summary
  /// such as "say about me", "say what about me", or "my overall health".
  static bool isPersonalHealthSummaryQuery(String message) {
    final lower = message.toLowerCase().trim();
    if (lower.isEmpty) return false;
    if (_thirdPersonPattern.hasMatch(lower)) return false;
    if (_foodDietPattern.hasMatch(lower)) return false;
    return _personalSummaryPattern.hasMatch(lower);
  }

  void _logError(String message) {
    if (_logger != null) {
      _logger(message);
    } else {
      debugPrint(message);
    }
  }

  static String detectMessageLanguage(String raw, {String fallback = 'en'}) {
    final text = raw.trim();
    if (text.isEmpty) return fallback;
    if (RegExp(r'[\u0C00-\u0C7F]').hasMatch(text)) return 'te';
    if (RegExp(r'[\u0900-\u097F]').hasMatch(text)) return 'hi';
    final teHits = RegExp(
      r'\b(naku|naaku|nen|nenu|enti|emiti|ela|undi|undhi|unna|jwaram|daggu|jalubu|mandhu|mandulu|roju|samayam|cheppandi|tinali|neellu|raktham)\b',
      caseSensitive: false,
    ).allMatches(text).length;
    final hiHits = RegExp(
      r'\b(mujhe|mera|meri|kya|kaise|bukhar|khansi|dard|dawai|dava|khana|samay|tarikh|aaj|kal|batao|theek|nahi|paani|chahiye)\b',
      caseSensitive: false,
    ).allMatches(text).length;
    if (teHits > 0 && teHits >= hiHits) return 'te';
    if (hiHits > 0 && hiHits > teHits) return 'hi';
    return fallback;
  }

  static String _errorReplyForTimeout() {
    return '$kAiAssistantName timed out. Tap Retry to try again.';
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
        ? 'No internet connection right now. Tap Retry when back online.'
        : _errorReplyForTimeout();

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

  Future<Session?> _ensureFreshSession() async {
    if (client.accessToken != null) {
      return null;
    }
    var session = client.auth.currentSession;
    if (session == null) return null;
    final expiresAtMs =
        session.expiresAt != null ? session.expiresAt! * 1000 : null;
    final aboutToExpire = expiresAtMs != null &&
        DateTime.fromMillisecondsSinceEpoch(expiresAtMs)
            .isBefore(DateTime.now().add(const Duration(seconds: 30)));
    if ((session.isExpired || aboutToExpire) && session.refreshToken != null) {
      try {
        final refreshed = await client.auth.refreshSession();
        session = refreshed.session ?? session;
      } catch (e) {
        _logError('[AiDailyLogRepository] refreshSession failed: $e');
      }
    }
    return session;
  }

  /// Returns the current Asia/Kolkata (UTC+05:30) date as `YYYY-MM-DD`.
  static String currentIstDateStr([DateTime? now]) {
    final ist = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 5, minutes: 30));
    return '${ist.year.toString().padLeft(4, '0')}-${ist.month.toString().padLeft(2, '0')}-${ist.day.toString().padLeft(2, '0')}';
  }

  /// Returns a warm IST time-of-day greeting (`Good morning` / `afternoon` / `evening`).
  static String istGreetingForNow([DateTime? now]) {
    final ist = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 5, minutes: 30));
    if (ist.hour < 12) return 'Good morning';
    if (ist.hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  /// Fast single-column lookup for the patient's first name for daily greetings.
  Future<String?> fetchPatientFirstName(String patientId) async {
    try {
      await _ensureFreshSession();
      final row = await client
          .from('profiles')
          .select('full_name')
          .eq('id', patientId)
          .maybeSingle();
      final full = (row?['full_name'] ?? '').toString().trim();
      if (full.isEmpty) return null;
      return full.split(RegExp(r'\s+')).first;
    } catch (e) {
      _logError('[AiDailyLogRepository] fetchPatientFirstName skipped: $e');
      return null;
    }
  }

  /// Returns past chat dates grouped by `log_date` (newest first) with count & preview.
  Future<List<Map<String, dynamic>>> listPastChatDates({
    required String patientId,
  }) async {
    try {
      await _ensureFreshSession();
      final rows = await client
          .from('careflow_ai_daily_logs')
          .select('log_date, raw_message, created_at')
          .eq('patient_id', patientId)
          .order('log_date', ascending: false)
          .order('created_at', ascending: false)
          .limit(300);

      final grouped = <String, Map<String, dynamic>>{};
      for (final raw in List<Map<String, dynamic>>.from(rows)) {
        final date = (raw['log_date'] ?? '').toString().trim();
        if (date.isEmpty) continue;
        final existing = grouped[date];
        if (existing == null) {
          grouped[date] = {
            'date': date,
            'count': 1,
            'preview': (raw['raw_message'] ?? '').toString().trim(),
          };
        } else {
          existing['count'] = (existing['count'] as int) + 1;
        }
      }
      final list = grouped.values.toList()
        ..sort((a, b) => b['date'].toString().compareTo(a['date'].toString()));
      return list;
    } catch (e) {
      _logError('[AiDailyLogRepository] listPastChatDates failed: $e');
      return const [];
    }
  }

  /// Loads daily logs from `careflow_ai_daily_logs`.
  /// Can be filtered by [patientId] and [logDate] (YYYY-MM-DD).
  Future<List<Map<String, dynamic>>> listLogs({
    required String patientId,
    String? logDate,
  }) async {
    try {
      await _ensureFreshSession();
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
      updateCachedLogs(logs);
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
    String language = 'en',
    String detailLevel = 'simple',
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
        final session = await _ensureFreshSession();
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

        invokeHeaders = {
          'Authorization': 'Bearer ${session.accessToken}',
        };
      }

      final payload = <String, dynamic>{
        'message': message,
        'local_time': localTimeReadable,
        'language': language,
        'detail_level': detailLevel,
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
      if (isPersonalHealthSummaryQuery(message)) {
        return await buildLocalPersonalHealthSummary(
          effectiveDate: effectiveDate,
          history: history,
        );
      }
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
      if (isPersonalHealthSummaryQuery(message)) {
        return await buildLocalPersonalHealthSummary(
          effectiveDate: effectiveDate,
          history: history,
        );
      }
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
      if (isPersonalHealthSummaryQuery(message)) {
        return await buildLocalPersonalHealthSummary(
          effectiveDate: effectiveDate,
          history: history,
        );
      }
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
        if (isPersonalHealthSummaryQuery(message)) {
          return await buildLocalPersonalHealthSummary(
            effectiveDate: effectiveDate,
            history: history,
          );
        }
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
      if (isPersonalHealthSummaryQuery(message)) {
        return await buildLocalPersonalHealthSummary(
          effectiveDate: effectiveDate,
          history: history,
        );
      }
      return _errorResponse(
        effectiveDate: effectiveDate,
        errorType: '${e.runtimeType}',
        errorMessage: e.toString(),
      );
    }
  }

  /// Safely runs a read query for client-side fallback assembly without ever throwing.
  Future<List<Map<String, dynamic>>> _safeFallbackSelect(
    Future<dynamic> Function() queryFn,
  ) async {
    try {
      final rows = await queryFn().timeout(_localFallbackQueryTimeout);
      if (rows is List) {
        return rows
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    } catch (_) {}
    return const <Map<String, dynamic>>[];
  }

  bool _isThirdPersonLog(Map<String, dynamic> log) {
    if (log['person_scope']?.toString().toLowerCase() == 'third_person') {
      return true;
    }
    final rawTags = log['structured_tags'];
    if (rawTags is Map) {
      if (rawTags['is_third_person'] == true ||
          rawTags['person_scope']?.toString().toLowerCase() == 'third_person') {
        return true;
      }
    }
    final rawMsg = (log['raw_message'] ?? '').toString().trim();
    return _thirdPersonPattern.hasMatch(rawMsg);
  }

  /// Builds the 4-section personal health summary directly from loaded `_logs`
  /// and Supabase health tables whenever the remote AI Edge Function times out
  /// or cannot respond in time on summary queries ("say about me", etc.).
  Future<Map<String, dynamic>> buildLocalPersonalHealthSummary({
    required String effectiveDate,
    List<Map<String, String>>? history,
  }) async {
    String? patientId;
    SupabaseClient? activeClient;
    try {
      activeClient = _client ?? Supabase.instance.client;
      patientId = activeClient.auth.currentUser?.id;
    } catch (_) {
      activeClient = null;
      patientId = null;
    }

    var healthMemoryRows = const <Map<String, dynamic>>[];
    var conditionRows = const <Map<String, dynamic>>[];
    var reportRows = const <Map<String, dynamic>>[];
    var extractionRows = const <Map<String, dynamic>>[];
    var prescriptionRows = const <Map<String, dynamic>>[];
    var scheduledDoseRows = const <Map<String, dynamic>>[];
    var consultationRows = const <Map<String, dynamic>>[];
    var remoteLogs = const <Map<String, dynamic>>[];

    if (activeClient != null && patientId != null && patientId.isNotEmpty) {
      final db = activeClient;
      final uid = patientId;
      final results = await Future.wait<List<Map<String, dynamic>>>([
        _safeFallbackSelect(
          () => db
              .from('careflow_patient_health_memory')
              .select('category, condition_label, severity, is_active')
              .eq('patient_id', uid)
              .eq('is_active', true)
              .limit(20),
        ),
        _safeFallbackSelect(
          () => db
              .from('careflow_patient_conditions')
              .select('condition_name, severity, is_active')
              .eq('patient_id', uid)
              .limit(20),
        ),
        _safeFallbackSelect(
          () => db
              .from('careflow_reports')
              .select(
                'id, title, report_type, report_date, lab_name, summary, diagnosis, medicines, extracted_data, structured_data',
              )
              .eq('patient_id', uid)
              .order('report_date', ascending: false)
              .limit(10),
        ),
        _safeFallbackSelect(
          () => db
              .from('careflow_report_extractions')
              .select(
                'id, file_name, report_date, report_type, lab_name, diagnosis, medicines, plain_summary, extracted_metrics, flagged_findings',
              )
              .eq('patient_id', uid)
              .order('report_date', ascending: false)
              .limit(10),
        ),
        _safeFallbackSelect(
          () => db
              .from('careflow_prescriptions')
              .select('medicine_name, dosage, timing_label, frequency, status, medicines')
              .eq('patient_id', uid)
              .order('created_at', ascending: false)
              .limit(15),
        ),
        _safeFallbackSelect(
          () => db
              .from('careflow_scheduled_doses')
              .select('status')
              .eq('patient_id', uid)
              .order('scheduled_time', ascending: false)
              .limit(25),
        ),
        _safeFallbackSelect(
          () => db
              .from('careflow_consultations')
              .select('doctor_name, diagnosis, chief_complaint, consultation_date, created_at')
              .eq('patient_id', uid)
              .order('created_at', ascending: false)
              .limit(5),
        ),
        if (_cachedLogs.isEmpty)
          _safeFallbackSelect(
            () => db
                .from('careflow_ai_daily_logs')
                .select('id, log_date, raw_message, structured_tags, created_at')
                .eq('patient_id', uid)
                .order('created_at', ascending: false)
                .limit(15),
          )
        else
          Future<List<Map<String, dynamic>>>.value(const []),
      ]);

      healthMemoryRows = results[0];
      conditionRows = results[1];
      reportRows = results[2];
      extractionRows = results[3];
      prescriptionRows = results[4];
      scheduledDoseRows = results[5];
      consultationRows = results[6];
      remoteLogs = results[7];
    }

    final effectiveLogs = _cachedLogs.isNotEmpty ? _cachedLogs : remoteLogs;
    final firstPersonLogs = effectiveLogs.where((l) => !_isThirdPersonLog(l)).toList();

    // 1. Saved Conditions & Recent First-Person Symptoms
    final conditionSet = <String>{};
    for (final row in healthMemoryRows) {
      final label = (row['condition_label'] ?? '').toString().trim();
      final cat = (row['category'] ?? '').toString().trim().toLowerCase();
      if (label.isNotEmpty && cat != 'symptom') conditionSet.add(label);
    }
    for (final row in conditionRows) {
      if (row['is_active'] == false) continue;
      final label = (row['condition_name'] ?? '').toString().trim();
      if (label.isNotEmpty) conditionSet.add(label);
    }

    final symptomSet = <String>{};
    for (final log in firstPersonLogs) {
      final rawTags = log['structured_tags'];
      if (rawTags is Map && rawTags['symptoms'] is List) {
        for (final s in (rawTags['symptoms'] as List)) {
          final clean = s.toString().trim();
          if (clean.isNotEmpty) symptomSet.add(clean);
        }
      }
      final rawMsg = (log['raw_message'] ?? '').toString().trim();
      if (rawMsg.isNotEmpty &&
          !isPersonalHealthSummaryQuery(rawMsg) &&
          rawMsg.length <= 90) {
        for (final kw in const [
          'fever',
          'cold',
          'cough',
          'headache',
          'body ache',
          'sore throat',
          'stomach pain',
          'acidity',
          'weakness',
          'diabetes',
          'thyroid',
        ]) {
          if (rawMsg.toLowerCase().contains(kw)) {
            if (kw == 'diabetes' || kw == 'thyroid') {
              conditionSet.add('${kw[0].toUpperCase()}${kw.substring(1)}');
            } else {
              symptomSet.add('${kw[0].toUpperCase()}${kw.substring(1)}');
            }
          }
        }
      }
    }
    if (history != null) {
      for (final turn in history) {
        if (turn['role'] == 'user') {
          final text = (turn['text'] ?? '').trim();
          if (text.isNotEmpty &&
              !_thirdPersonPattern.hasMatch(text) &&
              !isPersonalHealthSummaryQuery(text)) {
            final lower = text.toLowerCase();
            for (final kw in const ['diabetes', 'thyroid']) {
              if (lower.contains(kw)) {
                conditionSet.add('${kw[0].toUpperCase()}${kw.substring(1)}');
              }
            }
            for (final kw in const ['fever', 'cold', 'cough', 'headache', 'weakness']) {
              if (lower.contains(kw)) {
                symptomSet.add('${kw[0].toUpperCase()}${kw.substring(1)}');
              }
            }
          }
        }
      }
    }

    final section1Parts = <String>[];
    if (conditionSet.isNotEmpty) {
      section1Parts.add('Saved conditions: **${conditionSet.take(6).join(', ')}**');
    }
    if (symptomSet.isNotEmpty) {
      section1Parts.add('Recent first-person symptoms: ${symptomSet.take(6).join(', ')}');
    }
    final section1 = section1Parts.isNotEmpty
        ? '${section1Parts.join('. ')}.'
        : 'No chronic conditions or recent personal symptom updates are recorded yet.';

    // 2. Lab Reports & Key Numbers (from DB tables OR uploaded report extraction in `_logs`)
    final cachedExtractions = <Map<String, dynamic>>[];
    for (final log in effectiveLogs.reversed) {
      final tags = log['structured_tags'];
      if (tags is Map && tags['report_extraction'] is Map) {
        cachedExtractions.add(Map<String, dynamic>.from(tags['report_extraction'] as Map));
      } else if (tags is Map &&
          (tags['extracted_metrics'] is List ||
              tags['lab_name'] != null ||
              tags['report_type'] != null)) {
        cachedExtractions.add(Map<String, dynamic>.from(tags));
      }
    }

    final mergedReports = extractionRows.isNotEmpty
        ? extractionRows
        : (cachedExtractions.isNotEmpty ? cachedExtractions : reportRows);

    var abnormalCount = 0;
    final abnormalTexts = <String>[];
    String section2;
    if (mergedReports.isNotEmpty) {
      final latest = mergedReports.first;
      final labName = (latest['lab_name'] ?? 'Diagnostic Lab').toString().trim();
      final rType = (latest['report_type'] ?? latest['title'] ?? 'Medical Report')
          .toString()
          .trim();
      final rDate = (latest['report_date'] ?? '').toString().trim();

      final rawMetrics = latest['extracted_metrics'] is List
          ? latest['extracted_metrics'] as List
          : (latest['extracted_data'] is Map &&
                  (latest['extracted_data'] as Map)['tests'] is List
              ? (latest['extracted_data'] as Map)['tests'] as List
              : const <dynamic>[]);
      for (final item in rawMetrics) {
        if (item is! Map) continue;
        final flag = (item['flag'] ?? item['status'] ?? 'Normal').toString().toUpperCase();
        if (flag == 'HIGH' || flag == 'LOW' || flag == 'ABNORMAL') {
          abnormalCount++;
          final name = (item['test_name'] ?? item['name'] ?? '').toString().trim();
          final val = (item['result'] ?? item['value'] ?? '').toString().trim();
          final unit = (item['unit'] ?? '').toString().trim();
          if (name.isNotEmpty) {
            abnormalTexts.add('**$name** is **$flag** ($val${unit.isNotEmpty ? ' $unit' : ''})');
          }
        }
      }
      if (abnormalTexts.isEmpty && latest['flagged_findings'] is List) {
        for (final f in (latest['flagged_findings'] as List)) {
          final clean = f.toString().trim();
          if (clean.isNotEmpty) {
            abnormalCount++;
            abnormalTexts.add(clean);
          }
        }
      }

      if (abnormalTexts.isNotEmpty) {
        section2 =
            'Latest **$rType**${labName.isNotEmpty ? ' from **$labName**' : ''}'
            '${rDate.isNotEmpty ? ' ($rDate)' : ''}: '
            '${abnormalTexts.take(4).join('; ')}.';
      } else {
        final plain = (latest['plain_summary'] ?? latest['summary'] ?? '')
            .toString()
            .trim();
        section2 = plain.isNotEmpty
            ? 'Latest **$rType**${labName.isNotEmpty ? ' from **$labName**' : ''}'
              '${rDate.isNotEmpty ? ' ($rDate)' : ''}: $plain'
            : 'Latest **$rType**${labName.isNotEmpty ? ' from **$labName**' : ''}'
              '${rDate.isNotEmpty ? ' ($rDate)' : ''} is saved in your CareFlow records.';
      }
    } else {
      section2 =
          'No blood test reports or prescriptions have been uploaded yet. Tap the `+` button to scan any lab report.';
    }

    // 3. Active Medicines & Doctor Visits
    final activeMeds = <String>{};
    for (final rx in prescriptionRows) {
      final st = (rx['status'] ?? 'active').toString().toLowerCase();
      if (st.isNotEmpty && st != 'active' && st != 'scheduled') continue;
      final name = (rx['medicine_name'] ?? '').toString().trim();
      final dose = (rx['dosage'] ?? '').toString().trim();
      if (name.isNotEmpty) {
        activeMeds.add('[$name](medicine:${Uri.encodeComponent(name)})${dose.isNotEmpty ? ' ($dose)' : ''}');
      }
      if (rx['medicines'] is List) {
        for (final item in (rx['medicines'] as List)) {
          if (item is! Map) continue;
          final iName = (item['medicine_name'] ?? item['name'] ?? '').toString().trim();
          final iDose = (item['dosage'] ?? '').toString().trim();
          if (iName.isNotEmpty) {
            activeMeds.add('[$iName](medicine:${Uri.encodeComponent(iName)})${iDose.isNotEmpty ? ' ($iDose)' : ''}');
          }
        }
      }
    }

    var takenDoses = 0;
    var pendingDoses = 0;
    var missedDoses = 0;
    for (final d in scheduledDoseRows) {
      final st = (d['status'] ?? '').toString().toLowerCase();
      if (st == 'taken') {
        takenDoses++;
      } else if (st == 'missed' || st == 'not_taken' || st == 'skipped') {
        missedDoses++;
      } else {
        pendingDoses++;
      }
    }

    final sec3Parts = <String>[];
    if (activeMeds.isNotEmpty) {
      sec3Parts.add('Active medicines: ${activeMeds.take(5).join(', ')}');
    }
    if (takenDoses > 0 || pendingDoses > 0 || missedDoses > 0) {
      sec3Parts.add(
        'Dose tracker: $takenDoses taken, $pendingDoses pending'
        '${missedDoses > 0 ? ', $missedDoses missed' : ''}',
      );
    }
    if (consultationRows.isNotEmpty) {
      final visit = consultationRows.first;
      final doc = (visit['doctor_name'] ?? 'a CareFlow doctor').toString().trim();
      final diag = (visit['diagnosis'] ?? visit['chief_complaint'] ?? 'Consultation')
          .toString()
          .trim();
      sec3Parts.add('Last visit with **$doc** for $diag');
    }
    final section3 = sec3Parts.isNotEmpty
        ? '${sec3Parts.join('. ')}.'
        : 'No active prescribed medicines or doctor visits are saved in your account yet.';

    // 4. Simple Daily Advice For You
    final haystack = '${conditionSet.join(' ')} ${symptomSet.join(' ')} $section2'.toLowerCase();
    final tips = <String>[];
    if (haystack.contains('platelet') && haystack.contains('low')) {
      tips.add('Eat fresh papaya, pomegranate, kiwi, and warm dal soup.');
    }
    if (haystack.contains('hemoglobin') && haystack.contains('high')) {
      tips.add('Drink 8 to 10 glasses of plain water daily.');
    }
    if (haystack.contains('diabet') || haystack.contains('sugar')) {
      tips.add('Eat balanced home meals with green vegetables and avoid sugary drinks.');
    }
    if (haystack.contains('cold') || haystack.contains('cough') || haystack.contains('fever')) {
      tips.add('Sip warm water, eat light warm food, and take proper rest.');
    }
    if (tips.isEmpty) {
      tips.add('Drink clean water regularly, eat fresh home-cooked meals, and rest 7 to 8 hours nightly.');
    }
    if (abnormalCount > 0 || missedDoses > 0) {
      tips.add(
        'Share your flagged numbers with a doctor at [Nearest Clinics & Hospitals](clinic:search).',
      );
    }

    final reply =
        '1. **Your Saved Conditions & Recent Symptoms:** $section1\n\n'
        '2. **Your Lab Reports & Key Numbers:** $section2\n\n'
        '3. **Your Active Medicines & Doctor Visits:** $section3\n\n'
        '4. **Simple Daily Advice For You:** ${tips.take(3).join(' ')}';

    return {
      'mode': 'history_recall',
      'intent': 'history_recall',
      'person_scope': 'first_person',
      'response': reply,
      'reply': reply,
      'log_to_timeline': false,
      'should_log_to_timeline': false,
      'structured_tags': {
        'symptoms': <String>[],
        'severity': '',
        'triggers': <String>[],
        'meds_mentioned': <String>[],
        'summary': 'Personal health summary',
        'person_scope': 'first_person',
        'is_third_person': false,
        'is_timeline_event': false,
        'mode': 'history_recall',
      },
      'saved_memories': const <Map<String, dynamic>>[],
      'log_date': effectiveDate,
      'local_fallback': true,
      'persistence': const {
        'db_saved': true,
        'chat_saved': true,
        'log_saved': false,
      },
    };
  }

  /// Updates a user's saved message in `careflow_ai_daily_logs`.
  Future<bool> editMessage({
    required String logId,
    required String newMessage,
  }) async {
    final trimmed = newMessage.trim();
    if (trimmed.isEmpty) return false;
    await _ensureFreshSession();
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
    await _ensureFreshSession();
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
    await _ensureFreshSession();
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
            'id, name, address, city, state, pincode, phone, contact_number, clinic_type, latitude, longitude, rating, status, is_approved',
          )
          .or('status.eq.approved,is_approved.eq.true')
          .limit(limit);
      final list = List<Map<String, dynamic>>.from(res).where((c) {
        final st = (c['status'] ?? '').toString().toLowerCase();
        if (st == 'rejected' || st == 'suspended') return false;
        return st == 'approved' || c['is_approved'] == true;
      }).map((c) {
        final bestPhone =
            (c['contact_number'] ?? c['phone'] ?? '').toString().trim();
        return {
          ...c,
          if (bestPhone.isNotEmpty) 'phone': bestPhone,
        };
      }).toList();

      // Attach primary doctor contact info per clinic (best-effort)
      final clinicIds =
          list.map((c) => (c['id'] ?? '').toString()).where((id) => id.isNotEmpty).toList();
      if (clinicIds.isNotEmpty) {
        try {
          final links = await client
              .from('clinic_doctors')
              .select('clinic_id, doctor_id')
              .inFilter('clinic_id', clinicIds);
          final linkRows = List<Map<String, dynamic>>.from(links);
          final docIds = linkRows
              .map((l) => (l['doctor_id'] ?? '').toString())
              .where((id) => id.isNotEmpty)
              .toSet()
              .toList();
          if (docIds.isNotEmpty) {
            final profs = await client
                .from('profiles')
                .select('id, full_name, phone')
                .inFilter('id', docIds);
            final profMap = <String, Map<String, dynamic>>{
              for (final p in List<Map<String, dynamic>>.from(profs))
                p['id'].toString(): p,
            };
            final docByClinic = <String, Map<String, dynamic>>{};
            for (final l in linkRows) {
              final cid = (l['clinic_id'] ?? '').toString();
              final did = (l['doctor_id'] ?? '').toString();
              if (!docByClinic.containsKey(cid) && profMap.containsKey(did)) {
                docByClinic[cid] = profMap[did]!;
              }
            }
            for (var i = 0; i < list.length; i++) {
              final cid = (list[i]['id'] ?? '').toString();
              final doc = docByClinic[cid];
              if (doc != null) {
                list[i] = {
                  ...list[i],
                  'doctor_name': (doc['full_name'] ?? '').toString().trim(),
                  'doctor_phone': (doc['phone'] ?? '').toString().trim(),
                };
              }
            }
          }
        } catch (_) {}
      }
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
