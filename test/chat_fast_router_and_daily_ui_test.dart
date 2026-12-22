import 'package:careflow/repositories/ai_daily_log_repository.dart';
import 'package:careflow/screens/patient/ai_assistant/ai_chat_screen.dart';
import 'package:careflow/services/ai_health_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _ErrorAiRepo extends AiDailyLogRepository {
  @override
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
    return {
      'is_error': true,
      'retryable': true,
      'route': 'ai_error',
      'mode': 'general_question',
      'response':
          'Sorry, CareFlow AI could not connect right now. Please tap **Retry** in a moment.',
      'persistence': {'db_saved': false, 'chat_saved': false},
    };
  }
}

void main() {
  test('IST date and greeting helpers compute UTC+05:30 accurately', () {
    // 2026-12-22 19:00 UTC = 2026-12-23 00:30 IST (next day!)
    final utcLate = DateTime.utc(2026, 12, 22, 19, 0);
    expect(AiDailyLogRepository.currentIstDateStr(utcLate), '2026-12-23');
    expect(AiDailyLogRepository.istGreetingForNow(utcLate), 'Good morning');

    // 2026-12-22 17:48 UTC = 2026-12-22 23:18 IST
    final utcEvening = DateTime.utc(2026, 12, 22, 17, 48);
    expect(AiDailyLogRepository.currentIstDateStr(utcEvening), '2026-12-22');
    expect(AiDailyLogRepository.istGreetingForNow(utcEvening), 'Good evening');
  });

  testWidgets('Fresh empty day shows warm welcome card, 4 starter chips, and Past Chats button', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: AiChatScreen(
          initialLoadingForTesting: false,
          initialLogsForTesting: [],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('ai_daily_welcome_greeting')), findsOneWidget);
    expect(find.text("Today's medicines"), findsOneWidget);
    expect(find.text('Explain my latest report'), findsOneWidget);
    expect(find.text('What time is it?'), findsOneWidget);
    expect(find.text('Find a nearby clinic'), findsOneWidget);
    expect(find.byKey(const Key('ai_open_past_chats_btn')), findsOneWidget);
  });

  testWidgets('AI error response shows honest Retry message, NOT fake drink clean water fallback', (tester) async {
    final service = AiHealthService(repository: _ErrorAiRepo());
    await tester.pumpWidget(
      MaterialApp(
        home: AiChatScreen(
          aiServiceForTesting: service,
          initialLoadingForTesting: false,
          initialLogsForTesting: const [],
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('ai_chat_input_field')),
      'Why do I feel tired?',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('ai_chat_send_btn')));
    await tester.pumpAndSettle();

    expect(find.textContaining('could not connect right now'), findsOneWidget);
    expect(find.textContaining('drink clean water'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
  });
}
