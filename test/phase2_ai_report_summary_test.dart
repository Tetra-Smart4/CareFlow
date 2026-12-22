import 'package:careflow/repositories/ai_daily_log_repository.dart';
import 'package:careflow/repositories/report_extraction_repository.dart';
import 'package:careflow/screens/patient/reports/ai_report_summary_screen.dart';
import 'package:careflow/services/ai_health_service.dart';
import 'package:careflow/services/careflow_ai_preferences.dart';
import 'package:careflow/services/careflow_tts_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'dart:typed_data';

class _CapturingAiRepo extends AiDailyLogRepository {
  String? lastLanguage;
  String? lastDetailLevel;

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
    lastLanguage = language;
    lastDetailLevel = detailLevel;
    return {
      'is_error': false,
      'mode': 'general_question',
      'response': '1. **Simple Reply:** OK',
      'persistence': {'db_saved': true, 'chat_saved': true},
    };
  }
}

void main() {
  group('CareFlowTtsService & Preferences', () {
    test('sanitizeTextForSpeech strips markdown links, bold, and URLs cleanly', () {
      const raw =
          '1. **What Happened:** Your [Hemoglobin](medicine:Iron) is **LOW**. Visit [Nearest Clinics](clinic:search) https://example.com/report → check soon.';
      final clean = CareFlowTtsService.sanitizeTextForSpeech(raw);
      expect(clean.contains('**'), isFalse);
      expect(clean.contains('[clinic:search]'), isFalse);
      expect(clean.contains('clinic:search'), isFalse);
      expect(clean.contains('medicine:Iron'), isFalse);
      expect(clean.contains('https://'), isFalse);
      expect(clean.contains('Hemoglobin'), isTrue);
      expect(clean.contains('Nearest Clinics'), isTrue);
      expect(clean.contains('to check soon'), isTrue);
    });

    test('CareFlowAiPreferences normalizes language, detail level, and TTS locales', () {
      expect(CareFlowAiPreferences.normalizeLanguage('te-IN'), 'te');
      expect(CareFlowAiPreferences.normalizeLanguage('hindi'), 'hi');
      expect(CareFlowAiPreferences.normalizeLanguage('unknown'), 'en');
      expect(CareFlowAiPreferences.normalizeDetailLevel('detailed'), 'detailed');
      expect(CareFlowAiPreferences.normalizeDetailLevel('anything'), 'simple');
      expect(CareFlowAiPreferences.ttsLocaleForLanguage('te'), 'te-IN');
      expect(CareFlowAiPreferences.ttsLocaleForLanguage('hi'), 'hi-IN');
      expect(CareFlowAiPreferences.ttsLocaleForLanguage('en'), 'en-IN');
    });

    test('AiHealthService forwards language and detailLevel to repository', () async {
      final repo = _CapturingAiRepo();
      final service = AiHealthService(repository: repo);
      await service.sendMessage(
        message: 'Explain my sugar report',
        language: 'te',
        detailLevel: 'detailed',
      );
      expect(repo.lastLanguage, 'te');
      expect(repo.lastDetailLevel, 'detailed');
    });
  });

  group('AiReportSummaryScreen', () {
    testWidgets('renders draft banner, traffic-light red badge, formatted links, LOW amber chip, and medicine draft button', (tester) async {
      String? updatedStatus;
      Map<String, dynamic>? addedMed;

      final sampleReport = <String, dynamic>{
        'id': 'ext-1',
        'extraction_id': 'ext-1',
        'report_id': 'rep-1',
        'title': 'CBC Blood Report',
        'report_type': 'Blood Test',
        'report_date': '2026-12-20',
        'lab_name': 'City Diagnostics',
        'overall_status': 'red',
        'review_status': 'draft',
        'extraction_confidence': 'low',
        'plain_summary':
            '1. **What Happened:** Your hemoglobin is **LOW**. Visit [Nearest Clinics & Hospitals](clinic:search).',
        'numbered_steps': [
          'Show this report to a doctor today.',
          'Drink clean water and rest.',
        ],
        'extracted_metrics': [
          {
            'name': 'Hemoglobin',
            'canonical_test_key': 'hemoglobin',
            'value': '9.8',
            'unit': 'g/dL',
            'normal_range': '13.0 - 17.0',
            'status': 'LOW',
            'confidence': 'low',
            'simple_meaning': 'Low red blood cell protein.',
          },
        ],
        'biomarker_trends': [
          {
            'canonical_test_key': 'hemoglobin',
            'direction': 'down',
            'pct_change': -14.8,
            'previous_date': '2026-10-01',
          },
        ],
        'medicine_drafts': [
          {
            'name': 'Ferrous Ascorbate',
            'dosage': '100 mg',
            'food_timing': 'After food',
            'duration_days': 30,
            'confidence': 'low',
            'simple_purpose': 'Helps raise low iron.',
          },
        ],
      };

      await tester.pumpWidget(
        MaterialApp(
          home: AiReportSummaryScreen(
            initialReport: sampleReport,
            initialLanguageForTesting: 'en',
            initialDetailLevelForTesting: 'simple',
            onReviewStatusChangedForTesting: (id, status) async {
              updatedStatus = status;
            },
            onAddReminderTapForTesting: (med) async {
              addedMed = med;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Traffic-light red banner + emergency actions
      expect(find.byKey(const Key('traffic_light_banner_red')), findsOneWidget);
      expect(find.text('Please Visit a Doctor Soon'), findsOneWidget);
      expect(find.text('Call 108'), findsOneWidget);

      // No raw markdown syntax leaked
      expect(find.textContaining('clinic:search'), findsNothing);
      expect(find.textContaining('**What Happened:**'), findsNothing);

      // Draft banner & Confirm/Reject buttons
      expect(find.byKey(const Key('ai_draft_review_banner')), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirm_save_extraction_btn')));
      await tester.pumpAndSettle();
      expect(updatedStatus, 'confirmed');
      expect(find.byKey(const Key('ai_draft_review_banner')), findsNothing);

      // Scroll to lab metric & verify LOW chip is amber/orange (NOT blue!)
      final verticalList = find.byType(Scrollable).first;
      final lowChipFinder = find.byKey(const Key('metric_status_chip_Hemoglobin_LOW'));
      await tester.scrollUntilVisible(lowChipFinder, 200, scrollable: verticalList);
      final chipContainer = tester.widget<Container>(lowChipFinder);
      final decoration = chipContainer.decoration as BoxDecoration;
      expect(decoration.color, const Color(0xFFFFFBEB));
      expect(find.text('Check this number'), findsOneWidget);

      // Scroll to medicine draft & verify button
      final addMedBtn = find.byKey(const Key('add_medicine_reminder_btn_0'));
      await tester.scrollUntilVisible(addMedBtn, 200, scrollable: verticalList);
      await tester.tap(addMedBtn);
      await tester.pumpAndSettle();
      expect(addedMed?['name'], 'Ferrous Ascorbate');
    });

    testWidgets('renders green and amber verdict banners accurately', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: AiReportSummaryScreen(
            key: ValueKey('green_report'),
            initialReport: {
              'id': 'g1',
              'overall_status': 'green',
              'review_status': 'confirmed',
              'plain_summary': 'All counts look normal.',
            },
            initialLanguageForTesting: 'en',
            initialDetailLevelForTesting: 'simple',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('traffic_light_banner_green')), findsOneWidget);
      expect(find.text('Looks Normal'), findsOneWidget);

      await tester.pumpWidget(
        const MaterialApp(
          home: AiReportSummaryScreen(
            key: ValueKey('amber_report'),
            initialReport: {
              'id': 'a1',
              'overall_status': 'amber',
              'review_status': 'confirmed',
              'plain_summary': 'One count is slightly high.',
            },
            initialLanguageForTesting: 'en',
            initialDetailLevelForTesting: 'simple',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('traffic_light_banner_amber')), findsOneWidget);
      expect(find.text('Worth Watching'), findsOneWidget);
    });
  });

  group('ReportExtractionRepository error honesty', () {
    test('does NOT fabricate db_saved: true when edge function fails', () async {
      final repo = ReportExtractionRepository(
        clientOverride: SupabaseClient(
          'https://example.supabase.co',
          'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSJ9.fake',
        ),
      );
      // Fails cleanly with Auth/Storage/Function exception instead of returning a stub db_saved: true
      await expectLater(
        repo.uploadAndAnalyzeReport(
          patientId: 'p1',
          fileName: 'lab.pdf',
          bytes: Uint8List.fromList([0x25, 0x50, 0x44, 0x46]),
          mimeType: 'application/pdf',
        ),
        throwsA(isA<Object>()),
      );
    });
  });
}
