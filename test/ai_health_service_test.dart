import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:careflow/repositories/ai_daily_log_repository.dart';
import 'package:careflow/screens/patient/ai_assistant/careflow_ai_widgets.dart';
import 'package:careflow/services/ai_health_service.dart';

void main() {
  group('AiHealthService & AiDailyLogRepository careflow-health-chat handling', () {
    test('logs AuthSessionMissingException and status 401 when no active session exists', () async {
      final logs = <String>[];
      final client = SupabaseClient(
        'http://127.0.0.1:59999',
        'sb_publishable_test_key',
      );
      addTearDown(client.dispose);

      final repo = AiDailyLogRepository(client: client, logger: logs.add);
      final service = AiHealthService(repository: repo, logger: logs.add);

      final res = await service.sendMessage(message: 'Hello');

      expect(res['is_error'], isTrue);
      expect(res['error_status'], equals(401));
      expect(res['error_type'], equals('AuthSessionMissingException'));
      expect(
        logs.any((l) => l.contains('status: 401') && l.contains('AuthSessionMissingException')),
        isTrue,
      );
      expect(
        logs.any((l) => l.contains('[AiHealthService]') && l.contains('status: 401')),
        isTrue,
      );
    });

    test('logs exact HTTP status code and FunctionException details on 401/500 failure', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final capturedHeaders = <Map<String, String>>[];
      server.listen((HttpRequest req) async {
        final headerMap = <String, String>{};
        req.headers.forEach((name, values) {
          headerMap[name.toLowerCase()] = values.join(', ');
        });
        capturedHeaders.add(headerMap);

        final body = await utf8.decoder.bind(req).join();
        final decoded = jsonDecode(body) as Map<String, dynamic>;
        final msg = decoded['message']?.toString() ?? '';

        req.response.headers.contentType = ContentType.json;
        if (msg == 'trigger_401') {
          req.response.statusCode = 401;
          req.response.write(jsonEncode({'error': 'Unauthorized: Invalid or expired token'}));
        } else if (msg == 'trigger_500') {
          req.response.statusCode = 500;
          req.response.write(jsonEncode({'error': 'Internal Server Error'}));
        } else if (msg == 'trigger_empty_reply') {
          req.response.statusCode = 200;
          req.response.write(jsonEncode({'intent': 'general_question', 'reply': ''}));
        } else {
          req.response.statusCode = 200;
          req.response.write(jsonEncode({
            'intent': 'casual_chat',
            'reply': 'Hi! How can I help today?',
            'should_log_to_timeline': false,
            'structured_tags': {
              'symptoms': <String>[],
              'severity': '',
              'triggers': <String>[],
              'meds_mentioned': <String>[],
              'summary': '',
            },
            'saved_memories': <Map<String, dynamic>>[],
            'log_date': '2026-12-04',
            'saved_log': null,
          }));
        }
        await req.response.close();
      });

      final logs = <String>[];
      final client = SupabaseClient(
        'http://127.0.0.1:${server.port}',
        'sb_publishable_test_key',
        accessToken: () async => 'user_jwt_token_123',
      );
      addTearDown(client.dispose);

      final repo = AiDailyLogRepository(client: client, logger: logs.add);
      final service = AiHealthService(repository: repo, logger: logs.add);

      // 1. Verify 401 FunctionException logging
      final res401 = await service.sendMessage(message: 'trigger_401');
      expect(res401['is_error'], isTrue);
      expect(res401['error_status'], equals(401));
      expect(
        logs.any(
          (l) =>
              l.contains('FunctionsHttpException') &&
              l.contains('status: 401') &&
              l.contains('Invalid or expired token'),
        ),
        isTrue,
      );

      // 2. Verify 500 FunctionException logging
      logs.clear();
      final res500 = await service.sendMessage(message: 'trigger_500');
      expect(res500['is_error'], isTrue);
      expect(res500['error_status'], equals(500));
      expect(
        logs.any(
          (l) =>
              l.contains('FunctionsHttpException') &&
              l.contains('status: 500') &&
              l.contains('Internal Server Error'),
        ),
        isTrue,
      );

      // 3. Verify empty reply on 200 is logged with status 200
      logs.clear();
      final resEmpty = await service.sendMessage(message: 'trigger_empty_reply');
      expect(resEmpty['is_error'], isTrue);
      expect(resEmpty['error_status'], equals(200));
      expect(
        logs.any((l) => l.contains('status: 200') && l.contains('invalid/empty reply')),
        isTrue,
      );

      // 4. Verify successful call and auth headers sent by supabase-dart
      logs.clear();
      final resOk = await service.sendMessage(message: 'Hello');
      expect(resOk['is_error'], isNull);
      expect(resOk['reply'], equals('Hi! How can I help today?'));
      expect(logs, isEmpty);

      expect(capturedHeaders.last['authorization'], equals('Bearer user_jwt_token_123'));
      expect(capturedHeaders.last['apikey'], equals('sb_publishable_test_key'));
    });

    test('logs FunctionsFetchException with status 0 on transport failure', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final closedPort = server.port;
      await server.close(force: true);

      final logs = <String>[];
      final client = SupabaseClient(
        'http://127.0.0.1:$closedPort',
        'sb_publishable_test_key',
        accessToken: () async => 'user_jwt_token_123',
      );
      addTearDown(client.dispose);

      final repo = AiDailyLogRepository(client: client, logger: logs.add);
      final service = AiHealthService(repository: repo, logger: logs.add);

      final res = await service.sendMessage(message: 'Hello');

      expect(res['is_error'], isTrue);
      expect(res['error_status'], equals(0));
      expect(res['error_type'], equals('FunctionsFetchException'));
      expect(
        logs.any((l) => l.contains('FunctionsFetchException') && l.contains('status: 0')),
        isTrue,
      );
    });

    test('editAndRegenerateMessage, deleteMessage & deleteChatThread hit Supabase endpoints cleanly', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final paths = <String>[];
      final bodies = <Map<String, dynamic>>[];

      server.listen((HttpRequest req) async {
        paths.add('${req.method} ${req.uri.path}');
        final rawBody = await utf8.decoder.bind(req).join();
        if (rawBody.isNotEmpty) {
          final dec = jsonDecode(rawBody);
          if (dec is Map) {
            bodies.add(Map<String, dynamic>.from(dec));
          }
        }
        req.response.headers.contentType = ContentType.json;
        req.response.statusCode = 200;
        if (req.uri.path.contains('/functions/v1/careflow-health-chat')) {
          req.response.write(jsonEncode({
            'mode': 'care_procedure',
            'response':
                '1. **Rest & Fluids:** Drink warm fluids.\n2. **Medicine:** Consider [Dolo 650](medicine:Dolo%20650) with doctor advice.',
            'log_to_timeline': false,
            'persistence': {'db_saved': true, 'chat_saved': true, 'memory_count': 1},
            'saved_log': {'id': 'log-edit-1', 'created_at': '2026-12-10T10:00:00Z'},
          }));
        } else {
          req.response.write(jsonEncode({'success': true, 'deleted_count': 1}));
        }
        await req.response.close();
      });

      final client = SupabaseClient(
        'http://127.0.0.1:${server.port}',
        'sb_publishable_test_key',
        accessToken: () async => 'user_jwt_token_123',
      );
      addTearDown(client.dispose);

      final service = AiHealthService(
        repository: AiDailyLogRepository(client: client),
      );

      final regen = await service.editAndRegenerateMessage(
        logId: 'log-edit-1',
        updatedMessage: 'I have diabetes and fever',
      );
      expect(regen['reply'], contains('[Dolo 650](medicine:Dolo%20650)'));
      expect(
        bodies.any((b) => b['edit_log_id'] == 'log-edit-1'),
        isTrue,
      );

      final delOne = await service.deleteMessage(logId: 'log-edit-1', target: 'ai');
      expect(delOne, isTrue);

      final delAll = await service.deleteChatThread(patientId: 'pat-1');
      expect(delAll, isTrue);

      expect(
        paths.any((p) => p.contains('careflow_edit_ai_chat_message')),
        isTrue,
      );
      expect(
        paths.any((p) => p.contains('careflow_delete_ai_chat_message')),
        isTrue,
      );
      expect(
        paths.any((p) => p.contains('careflow_delete_ai_chat_thread')),
        isTrue,
      );
    });

    test('enrichMedicineMarkdownLinks promotes plain OTC medicine mentions cleanly', () {
      const raw = 'Take Dolo 650 or Cetirizine after food.';
      final linked = enrichMedicineMarkdownLinks(raw);
      expect(linked, contains('[Dolo 650](medicine:Dolo%20650)'));
      expect(linked, contains('[Cetirizine](medicine:Cetirizine)'));

      const already = 'Take [Dolo 650](medicine:Dolo%20650) safely.';
      expect(enrichMedicineMarkdownLinks(already), equals(already));
    });

    test('sendMessage preserves emergency_info and nearby_hospitals cleanly', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((HttpRequest req) async {
        await utf8.decoder.bind(req).join();
        req.response.headers.contentType = ContentType.json;
        req.response.statusCode = 200;
        req.response.write(jsonEncode({
          'mode': 'emergency',
          'response': '1. **What To Do First:** Call 108 now.',
          'is_emergency': true,
          'emergency_info': {
            'ambulance_number': '108',
            'helpline_number': '112',
            'first_aid_steps': ['1. Keep still.', '2. Press clean cloth on bleeding.'],
            'caretaker_notified': true,
            'caretaker_name': 'Amma',
          },
          'nearby_hospitals': [
            {
              'id': 'h-1',
              'name': 'City Hospital',
              'phone': '+919876543210',
              'distance_km': 1.1,
            },
          ],
          'log_to_timeline': false,
          'persistence': {'db_saved': true, 'chat_saved': true},
        }));
        await req.response.close();
      });

      final client = SupabaseClient(
        'http://127.0.0.1:${server.port}',
        'sb_publishable_test_key',
        accessToken: () async => 'user_jwt_token_123',
      );
      addTearDown(client.dispose);

      final service = AiHealthService(
        repository: AiDailyLogRepository(client: client),
      );

      final res = await service.sendMessage(message: 'road accident emergency');
      expect(res['is_emergency'], isTrue);
      expect(res['emergency_info']['ambulance_number'], '108');
      expect(res['nearby_hospitals'], hasLength(1));
      expect(res['nearby_hospitals'][0]['phone'], '+919876543210');

      final fallbackNotify = await service.notifyEmergencyContactIfConfigured(
        emergencyMessage: 'road accident emergency',
      );
      expect(fallbackNotify['notified'], isFalse);
    });

    test('sendMessage automatically retries once on transient 503 and differentiates offline errors', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      var attempts = 0;
      server.listen((HttpRequest req) async {
        await utf8.decoder.bind(req).join();
        attempts++;
        req.response.headers.contentType = ContentType.json;
        if (attempts == 1) {
          req.response.statusCode = 503;
          req.response.write(jsonEncode({'error': 'High demand 503'}));
        } else {
          req.response.statusCode = 200;
          req.response.write(jsonEncode({
            'mode': 'care_procedure',
            'response':
                '1. **What To Do First:** Rest well and use a warm water bag.',
            'log_to_timeline': false,
            'persistence': {'db_saved': true, 'chat_saved': true},
          }));
        }
        await req.response.close();
      });

      final client = SupabaseClient(
        'http://127.0.0.1:${server.port}',
        'sb_publishable_test_key',
        accessToken: () async => 'user_jwt_token_123',
      );
      addTearDown(client.dispose);

      final service = AiHealthService(
        repository: AiDailyLogRepository(client: client),
      );

      final recovered = await service.sendMessage(message: 'periods cramps');
      expect(attempts, equals(2));
      expect(recovered['is_error'], isNull);
      expect(recovered['reply'], contains('warm water bag'));

      // Now close server to verify genuine socket offline shows Connection issue
      await server.close(force: true);
      final offlineRes = await service.sendMessage(message: 'periods cramps');
      expect(offlineRes['is_error'], isTrue);
      expect(offlineRes['error_status'], equals(0));
      expect(offlineRes['reply'].toString(), contains('Connection issue:'));
    });

    test('preserves person_scope third_person isolation and personal health summary payloads', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((HttpRequest req) async {
        final rawBody = await utf8.decoder.bind(req).join();
        final decoded = jsonDecode(rawBody) as Map<String, dynamic>;
        final msg = decoded['message']?.toString().toLowerCase() ?? '';
        req.response.headers.contentType = ContentType.json;
        req.response.statusCode = 200;

        if (msg.contains('sister')) {
          req.response.write(jsonEncode({
            'mode': 'care_procedure',
            'person_scope': 'third_person',
            'response': '1. **What To Do First:** Help her rest and stay warm.',
            'log_to_timeline': false,
            'symptoms': <String>[],
            'saved_memories': <Map<String, dynamic>>[],
            'persistence': {
              'db_saved': true,
              'chat_saved': true,
              'memory_saved': true,
              'log_saved': false,
              'memory_count': 0,
            },
          }));
        } else {
          req.response.write(jsonEncode({
            'mode': 'history_recall',
            'person_scope': 'first_person',
            'response':
                '1. **Your Saved Conditions & Recent Symptoms:** Diabetes.\n'
                '2. **Your Lab Reports & Key Numbers:** Platelets low.\n'
                '3. **Your Active Medicines & Doctor Visits:** Metformin 500 mg.\n'
                '4. **Simple Daily Advice For You:** Drink clean water daily.',
            'log_to_timeline': false,
            'persistence': {'db_saved': true, 'chat_saved': true},
          }));
        }
        await req.response.close();
      });

      final client = SupabaseClient(
        'http://127.0.0.1:${server.port}',
        'sb_publishable_test_key',
        accessToken: () async => 'user_jwt_token_123',
      );
      addTearDown(client.dispose);

      final service = AiHealthService(
        repository: AiDailyLogRepository(client: client),
      );

      final thirdPersonRes = await service.sendMessage(
        message: 'my sister got fever what should she do',
      );
      expect(thirdPersonRes['person_scope'], equals('third_person'));
      expect(thirdPersonRes['should_log_to_timeline'], isFalse);
      expect(thirdPersonRes['saved_memories'], isEmpty);
      expect(thirdPersonRes['persistence']['log_saved'], isFalse);
      expect(thirdPersonRes['persistence']['memory_count'], equals(0));

      final summaryRes = await service.sendMessage(message: 'say what about me');
      expect(summaryRes['person_scope'], equals('first_person'));
      expect(
        summaryRes['reply'].toString(),
        contains('Your Saved Conditions & Recent Symptoms'),
      );
      expect(
        summaryRes['reply'].toString(),
        contains('Your Lab Reports & Key Numbers'),
      );
      expect(
        summaryRes['reply'].toString(),
        contains('Your Active Medicines & Doctor Visits'),
      );
      expect(
        summaryRes['reply'].toString(),
        contains('Simple Daily Advice For You'),
      );
    });

    test('enforces 45s default client timeout on normal queries and falls back locally on personal summary timeouts/errors', () async {
      expect(
        AiDailyLogRepository.defaultChatTimeout,
        equals(const Duration(seconds: 45)),
      );
      expect(
        AiDailyLogRepository.isPersonalHealthSummaryQuery('say about me'),
        isTrue,
      );
      expect(
        AiDailyLogRepository.isPersonalHealthSummaryQuery('say what about me'),
        isTrue,
      );
      expect(
        AiDailyLogRepository.isPersonalHealthSummaryQuery('my sister health'),
        isFalse,
      );

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      var mode = 'timeout';
      server.listen((HttpRequest req) async {
        await utf8.decoder.bind(req).join();
        if (mode == 'timeout') {
          await Future<void>.delayed(const Duration(milliseconds: 350));
        }
        try {
          req.response.headers.contentType = ContentType.json;
          if (mode == 'error500') {
            req.response.statusCode = 500;
            req.response.write(jsonEncode({'error': 'Internal Server Error'}));
          } else {
            req.response.statusCode = 200;
            req.response.write(jsonEncode({
              'is_error': false,
              'mode': 'history_recall',
              'person_scope': 'first_person',
              'response':
                  '1. **Your Saved Conditions & Recent Symptoms:** Diabetes.\n'
                  '2. **Your Lab Reports & Key Numbers:** Hemoglobin 14.0 g/dL Normal.\n'
                  '3. **Your Active Medicines & Doctor Visits:** Metformin 500 mg.\n'
                  '4. **Simple Daily Advice For You:** Drink water daily.',
              'log_to_timeline': false,
              'persistence': {'db_saved': true, 'chat_saved': true, 'log_saved': false},
            }));
          }
          await req.response.close();
        } catch (_) {}
      });

      final client = SupabaseClient(
        'http://127.0.0.1:${server.port}',
        'sb_publishable_test_key',
        accessToken: () async => 'user_jwt_token_123',
      );
      addTearDown(client.dispose);

      final logs = <String>[];
      final repo = AiDailyLogRepository(
        client: client,
        logger: logs.add,
        requestTimeout: const Duration(milliseconds: 120),
      );
      final service = AiHealthService(repository: repo, logger: logs.add);
      service.updateCachedLogs([
        {
          'raw_message': 'my sister got fever',
          'person_scope': 'third_person',
          'structured_tags': {
            'is_third_person': true,
            'symptoms': ['Fever'],
          },
        },
        {
          'raw_message': 'I have cold today',
          'person_scope': 'first_person',
          'structured_tags': {
            'is_third_person': false,
            'symptoms': ['Cold'],
          },
        },
        {
          'raw_message': 'Uploaded blood_cbc.png',
          'structured_tags': {
            'lab_name': 'City Diagnostics',
            'report_type': 'Blood Test (CBC)',
            'report_date': '2026-12-10',
            'extracted_metrics': [
              {'test_name': 'Hemoglobin', 'result': '17.2', 'unit': 'g/dL', 'flag': 'HIGH'},
              {'test_name': 'Platelets', 'result': '1,32,000', 'unit': '/cumm', 'flag': 'LOW'},
            ],
          },
        },
      ]);

      // Non-summary query still returns retryable 408 error when request times out
      final timedOutNormal = await service.sendMessage(message: 'I have headache');
      expect(timedOutNormal['is_error'], isTrue);
      expect(timedOutNormal['error_status'], equals(408));
      expect(timedOutNormal['error_type'], equals('TimeoutException'));
      expect(timedOutNormal['retryable'], isTrue);
      expect(timedOutNormal['persistence']['db_saved'], isFalse);
      expect(
        timedOutNormal['reply'].toString(),
        contains('taking a little extra time right now'),
      );
      expect(timedOutNormal['reply'].toString(), isNot(contains('Connection issue:')));

      // Personal summary query ("say about me") NEVER returns timeout/Save Failed—
      // it immediately answers cleanly from cached logs & report records!
      final timeoutSummary = await service.sendMessage(message: 'say about me');
      expect(timeoutSummary['is_error'], isNot(isTrue));
      expect(timeoutSummary['local_fallback'], isTrue);
      expect(timeoutSummary['persistence']['db_saved'], isTrue);
      expect(timeoutSummary['reply'].toString(), isNot(contains('taking a little extra time right now')));
      expect(timeoutSummary['reply'].toString(), contains('Your Saved Conditions & Recent Symptoms:'));
      expect(timeoutSummary['reply'].toString(), contains('Cold'));
      expect(timeoutSummary['reply'].toString(), isNot(contains('Fever')));
      expect(timeoutSummary['reply'].toString(), contains('City Diagnostics'));
      expect(timeoutSummary['reply'].toString(), contains('Hemoglobin'));

      // Even on Edge Function 500 error, "say what about me" returns clean 4-section summary
      mode = 'error500';
      final errorSummary = await service.sendMessage(message: 'say what about me');
      expect(errorSummary['is_error'], isNot(isTrue));
      expect(errorSummary['local_fallback'], isTrue);
      expect(errorSummary['persistence']['db_saved'], isTrue);
      expect(errorSummary['reply'].toString(), contains('Your Lab Reports & Key Numbers:'));

      // When server recovers normally, normal remote response returns cleanly
      mode = 'ok';
      final recovered = await service.sendMessage(message: 'say what about me');
      expect(recovered['is_error'], isFalse);
      expect(recovered['should_log_to_timeline'], isFalse);
      expect(recovered['persistence']['db_saved'], isTrue);
      expect(recovered['reply'].toString(), contains('Diabetes'));
    });

    test(
      'Transient 500 error retries automatically without inserting broken partial rows and persists complete saved_log on recovery',
      () async {
        var attempt = 0;
        var postgrestWriteCount = 0;

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() async => await server.close(force: true));

        server.listen((HttpRequest request) async {
          if (request.uri.path.contains('/functions/v1/careflow-health-chat')) {
            attempt++;
            if (attempt == 1) {
              request.response.statusCode = 500;
              request.response.headers.contentType = ContentType.json;
              request.response.write(jsonEncode({'error': 'transient crash'}));
              await request.response.close();
              return;
            }
            request.response.statusCode = 200;
            request.response.headers.contentType = ContentType.json;
            request.response.write(
              jsonEncode({
                'is_error': false,
                'intent': 'general_question',
                'reply': '1. Drink warm water.\n2. Rest well.',
                'should_log_to_timeline': true,
                'log_date': '2026-12-11',
                'structured_tags': {'symptoms': ['mild cough']},
                'saved_memories': [],
                'saved_log': {
                  'id': 'log-retry-ok',
                  'patient_id': 'patient-123',
                  'log_date': '2026-12-11',
                  'raw_message': 'I have a mild cough',
                  'ai_reply': '1. Drink warm water.\n2. Rest well.',
                  'structured_tags': {'symptoms': ['mild cough']},
                },
                'persistence': {
                  'db_saved': true,
                  'chat_saved': true,
                  'log_saved': true,
                },
              }),
            );
            await request.response.close();
            return;
          }

          if (request.uri.path.contains('/rest/v1/careflow_ai_daily_logs') &&
              request.method != 'GET') {
            postgrestWriteCount++;
          }

          request.response.statusCode = 200;
          request.response.headers.contentType = ContentType.json;
          request.response.write('[]');
          await request.response.close();
        });

        final client = SupabaseClient(
          'http://127.0.0.1:${server.port}',
          'test-anon-key',
          accessToken: () async => 'test-access-token',
        );
        addTearDown(() async => await client.dispose());

        final repo = AiDailyLogRepository(client: client);
        final service = AiHealthService(repository: repo);

        final res = await service.sendMessage(message: 'I have a mild cough');

        expect(attempt, equals(2));
        expect(postgrestWriteCount, equals(0));
        expect(res['is_error'], isFalse);
        expect(res['persistence']['db_saved'], isTrue);
        expect(res['saved_log']['patient_id'], equals('patient-123'));
        expect(res['saved_log']['log_date'], equals('2026-12-11'));
        expect(res['saved_log']['raw_message'], equals('I have a mild cough'));
        expect(res['saved_log']['ai_reply'], isNotEmpty);
        expect(res['saved_log']['structured_tags'], isA<Map>());
      },
    );
  });
}
