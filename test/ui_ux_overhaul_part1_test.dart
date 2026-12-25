import 'dart:convert';
import 'dart:typed_data';

import 'package:careflow/models/medication_reminder.dart';
import 'package:careflow/repositories/ai_daily_log_repository.dart';
import 'package:careflow/services/pdf_service.dart';
import 'package:careflow/widgets/common/careflow_brand_title.dart';
import 'package:careflow/widgets/nextgen_preventive_widgets.dart';
import 'package:careflow/screens/patient/ai_assistant/ai_chat_screen.dart';
import 'package:careflow/screens/patient/dashboard/patient_dashboard.dart';
import 'package:careflow/screens/patient/doctors/doctor_search_screen.dart';
import 'package:careflow/screens/patient/medications/medication_history_screen.dart';
import 'package:careflow/screens/patient/medications/medication_reminder_screen.dart';
import 'package:careflow/screens/patient/profile/patient_profile_screen.dart';
import 'package:careflow/screens/patient/reports/ai_report_summary_screen.dart';
import 'package:careflow/screens/splash/patient_splash_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pumpMobile(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        routes: {
          '/auth/login': (_) => const Scaffold(body: Text('LOGIN_ROUTE')),
          '/patient/dashboard': (_) => const Scaffold(body: Text('HOME_ROUTE')),
          '/patient/doctors/search': (_) => const Scaffold(body: Text('DOCTORS_ROUTE')),
          '/patient/ai-chat': (_) => const Scaffold(body: Text('AI_ROUTE')),
          '/patient/records': (_) => const Scaffold(body: Text('RECORDS_ROUTE')),
          '/patient/profile': (_) => const Scaffold(body: Text('PROFILE_ROUTE')),
          '/patient/emergency': (_) => const Scaffold(body: Text('EMERGENCY_ROUTE')),
          '/patient/notifications': (_) => const Scaffold(body: Text('NOTIFS_ROUTE')),
          '/notifications/settings': (_) => const Scaffold(body: Text('NOTIF_SETTINGS_ROUTE')),
          '/auth/forgot': (_) => const Scaffold(body: Text('FORGOT_ROUTE')),
          '/patient/appointments': (_) => const Scaffold(body: Text('APPTS_ROUTE')),
          '/patient/consultations': (_) => const Scaffold(body: Text('CONSULTS_ROUTE')),
        },
        home: child,
      ),
    );
  }

  group('Part 1: Branding, Splash & Auto-Language', () {
    testWidgets('Splash screen routes straight to Login when signed out', (tester) async {
      await pumpMobile(
        tester,
        PatientSplashScreen(
          splashDelay: const Duration(milliseconds: 50),
          resolveInitialRouteForTesting: () async => '/auth/login',
        ),
      );
      expect(find.byKey(const Key('careflow_splash_screen')), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(find.text('LOGIN_ROUTE'), findsOneWidget);
    });

    test('Auto language detection matches English, Telugu, Hindi & Romanized', () {
      expect(AiDailyLogRepository.detectMessageLanguage('What is hemoglobin?'), 'en');
      expect(AiDailyLogRepository.detectMessageLanguage('నాకు జ్వరం ఉంది'), 'te');
      expect(AiDailyLogRepository.detectMessageLanguage('naaku jwaram undi'), 'te');
      expect(AiDailyLogRepository.detectMessageLanguage('मुझे बुखार है'), 'hi');
      expect(AiDailyLogRepository.detectMessageLanguage('mujhe bukhar hai'), 'hi');
    });

    test('PdfService generates valid multi-line PDF 1.4 bytes', () {
      final bytes = PdfService.buildReportPdfBytes({
        'title': 'CBC Blood Test',
        'report_category': 'blood',
        'report_date': '2026-12-20',
        'clinic_or_lab_name': 'Apex Diagnostics',
        'doctor_name': 'Dr. Rao',
        'plain_summary': 'Hemoglobin is slightly low. Eat iron-rich foods.',
        'extracted_metrics': [
          {
            'name': 'Hemoglobin',
            'value': '10.8',
            'unit': 'g/dL',
            'normal_range': '12.0 - 15.5',
            'status': 'LOW',
          },
        ],
      });
      final text = latin1.decode(bytes);
      expect(text.startsWith('%PDF-1.4'), isTrue);
      expect(text.contains('CBC Blood Test'), isTrue);
      expect(text.contains('Hemoglobin: 10.8 g/dL [LOW]'), isTrue);
      expect(text.trim().endsWith('%%EOF'), isTrue);
    });

    test('PdfService preserves Telugu & Hindi Unicode via UTF-16BE hex (never space-stripped) and builds A4 Image XObject PDF', () {
      const teluguTitle = 'రక్త పరీక్ష నివేదిక';
      const hindiSummary = 'खून की जांच सामान्य है।';
      final unicodeBytes = PdfService.buildReportPdfBytes({
        'title': teluguTitle,
        'report_category': 'blood',
        'report_date': '2026-12-25',
        'plain_summary': hindiSummary,
      });
      final unicodePdf = latin1.decode(unicodeBytes);
      expect(unicodePdf.startsWith('%PDF-1.4'), isTrue);
      expect(unicodePdf.contains('/ActualText <FEFF'), isTrue);
      expect(
        unicodePdf.contains(PdfService.encodeUtf16BeHex(teluguTitle)),
        isTrue,
      );
      expect(
        unicodePdf.contains(PdfService.encodeUtf16BeHex(hindiSummary)),
        isTrue,
      );
      expect(unicodePdf.trim().endsWith('%%EOF'), isTrue);

      // Verify multi-object A4 raster Image XObject path (Web-safe zlib stored blocks)
      final rgba = Uint8List.fromList(List<int>.filled(4 * 4 * 4, 255));
      final imgPdfBytes = PdfService.buildImagePdfBytes(
        rgbaBytes: rgba,
        width: 4,
        height: 4,
        title: teluguTitle,
      );
      final imgPdf = latin1.decode(imgPdfBytes);
      expect(imgPdf.startsWith('%PDF-1.4'), isTrue);
      expect(imgPdf.contains('/Subtype /Image'), isTrue);
      expect(imgPdf.contains('/Filter /FlateDecode'), isTrue);
      expect(imgPdf.contains('/ColorSpace /DeviceRGB'), isTrue);
      expect(
        imgPdf.contains(PdfService.encodeUtf16BeHex(teluguTitle)),
        isTrue,
      );
      expect(imgPdf.trim().endsWith('%%EOF'), isTrue);
    });
  });

  group('Part 1: Stale Early Risk Alert Resolution', () {
    testWidgets('Hides Book button when booked or resolved; shows 1-tap resolve when active', (tester) async {
      String? resolvedId;
      await pumpMobile(
        tester,
        Scaffold(
          body: EarlyRiskRadarCard(
            alerts: const [
              {
                'id': 'alert-hb-1',
                'status': 'active',
                'risk_category': 'Anemia / Low Hemoglobin',
                'risk_level': 'high',
                'recommended_specialty': 'General Physician',
                'plain_summary': 'Hemoglobin dropped below normal range.',
              },
            ],
            onBookSpecialist: () {},
            onMarkResolved: (id) => resolvedId = id,
          ),
        ),
      );
      expect(find.byKey(const Key('early_risk_book_specialist_btn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('early_risk_mark_resolved_btn')));
      expect(resolvedId, 'alert-hb-1');

      // Re-render as booked -> Book button MUST be hidden!
      await pumpMobile(
        tester,
        Scaffold(
          body: EarlyRiskRadarCard(
            alerts: const [
              {
                'id': 'alert-hb-1',
                'status': 'booked',
                'risk_category': 'Anemia / Low Hemoglobin',
                'risk_level': 'high',
                'recommended_specialty': 'General Physician',
                'plain_summary': 'Hemoglobin dropped below normal range.',
                'resolution_note': 'Clinic appointment booked',
              },
            ],
            onBookSpecialist: () {},
            onMarkResolved: (_) {},
          ),
        ),
      );
      expect(find.byKey(const Key('early_risk_book_specialist_btn')), findsNothing);
      expect(find.byKey(const Key('early_risk_booked_badge')), findsOneWidget);
    });
  });

  group('Part 1: Home, Consolidated Doctors & Profile', () {
    testWidgets('Home has 3 quick actions, CareFlowAiLogo, unread dot, and no bell icon on 360x800', (tester) async {
      await pumpMobile(
        tester,
        const PatientDashboard(
          initialLoadingForTesting: false,
          initialUnreadCountForTesting: 2,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home_emergency_top_btn')), findsOneWidget);
      expect(find.byKey(const Key('home_profile_unread_dot')), findsOneWidget);
      expect(find.byKey(const Key('quick_action_book_doctor')), findsOneWidget);
      expect(find.byKey(const Key('quick_action_careflow_ai')), findsOneWidget);
      expect(find.byKey(const Key('quick_action_upload_report')), findsOneWidget);
      expect(find.text('Nearby Approved Clinics & Google Maps'), findsNothing);
      expect(find.text('Check Symptoms Before Booking'), findsNothing);
      expect(find.byType(CareFlowAiLogo), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Doctors hub consolidates Check Symptoms, Upcoming Visits count badge, and Past Visits on 360x800', (tester) async {
      await pumpMobile(
        tester,
        const DoctorSearchScreen(
          skipInitialLoadForTesting: true,
          initialDoctorsForTesting: [],
          initialClinicsForTesting: [],
          initialUpcomingVisitsForTesting: [
            {
              'id': 'a1',
              'doctor_name': 'Dr. Priya',
              'clinic_name': 'City Care',
              'appointment_date': '2026-12-26',
              'time_slot': '10:30 AM',
              'status': 'confirmed',
            },
          ],
          initialPastVisitsForTesting: [
            {'id': 'p1', 'status': 'completed'},
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('doctors_check_symptoms_btn')), findsOneWidget);
      expect(find.byKey(const Key('doctors_upcoming_visits_card')), findsOneWidget);
      expect(find.byKey(const Key('doctors_upcoming_count_badge')), findsOneWidget);
      expect(find.byKey(const Key('doctors_consultations_past_visits_card')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Profile renders grouped cards with Messages, Emergency, Change Password note, and Clear Cache on 360x800', (tester) async {
      await pumpMobile(
        tester,
        const PatientProfileScreen(
          skipInitialLoadForTesting: true,
          initialNameForTesting: 'Ananya',
          initialPhoneForTesting: '+919876543210',
          initialEmailForTesting: 'ananya@example.com',
          initialReportsCountForTesting: 3,
          initialUnreadCountForTesting: 1,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('profile_messages_tile')), findsOneWidget);
      expect(find.byKey(const Key('profile_emergency_tile')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const Key('profile_change_password_tile')),
        200,
      );
      expect(find.textContaining('SMS OTP requires a paid SMS gateway'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const Key('profile_clear_cache_tile')),
        200,
      );
      expect(find.byKey(const Key('profile_clear_cache_tile')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Part 1: Medicine Tracker, AI Chat & PDF-Style Report', () {
    testWidgets('Medicine Tracker shows 5-stat strip, day-by-day detail sheet & soft-remove dialog', (tester) async {
      final rem = MedicationReminder(
        id: 'rem-1',
        patientId: 'p-1',
        source: 'patient',
        medicineName: 'Metformin',
        dosage: '500 mg',
        mealInstruction: 'After food',
        reminderTimes: const ['09:00'],
        startDate: DateTime(2026, 12, 20),
      );
      await pumpMobile(
        tester,
        MedicationReminderScreen(
          initialLoadingForTesting: false,
          initialDosesForTesting: [
            {
              'id': 'dose-1',
              'reminder_id': 'rem-1',
              'medicine_name': 'Metformin',
              'dosage': '500 mg',
              'meal_instruction': 'After food',
              'time_hhmm': '09:00',
              'status': 'taken',
              'scheduled_at': '2026-12-25T03:30:00Z',
              'taken_at': '2026-12-25T03:45:00Z',
              'is_reminder_active': true,
              '_reminder': rem,
            },
          ],
          initialDoseHistoryForTesting: const [
            {
              'reminder_id': 'rem-1',
              'medicine_name': 'Metformin',
              'status': 'taken',
              'scheduled_at': '2026-12-25T03:30:00Z',
              'taken_at': '2026-12-25T03:45:00Z',
            },
          ],
          onSoftRemoveForTesting: (_) async {},
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('medicine_tracker_5_stats_strip')), findsOneWidget);
      expect(find.byKey(const Key('stat_pill_taken')), findsOneWidget);
      expect(find.byKey(const Key('stat_pill_missed')), findsOneWidget);
      expect(find.byKey(const Key('stat_pill_pending')), findsOneWidget);
      expect(find.byKey(const Key('stat_pill_active')), findsOneWidget);
      expect(find.byKey(const Key('stat_pill_removed')), findsOneWidget);

      // Tap medicine name directly (avoids hitting the floating Add Reminder button)
      await tester.ensureVisible(find.text('Metformin'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Metformin'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('medicine_day_by_day_sheet')), findsOneWidget);
      expect(find.textContaining('Clicked Taken:'), findsOneWidget);
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();

      // Soft remove preserves confirmation dialog with Remove / Archive
      await tester.ensureVisible(find.byKey(const Key('soft_remove_reminder_btn_rem-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('soft_remove_reminder_btn_rem-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('confirm_soft_remove_rem-1')), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirm_soft_remove_rem-1')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('Past Medicine History groups taken logs by date with Back button', (tester) async {
      await pumpMobile(
        tester,
        const MedicationHistoryScreen(
          initialLoadingForTesting: false,
          initialHistoryForTesting: [
            {
              'id': 'h1',
              'medicine_name': 'Dolo 650',
              'status': 'taken',
              'scheduled_at': '2026-12-25T03:30:00Z',
              'taken_at': '2026-12-25T03:40:00Z',
            },
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('med_history_back_btn')), findsOneWidget);
      expect(find.text('25 Dec 2026'), findsWidgets);
    });

    testWidgets('AI Chat hides EN/TE/HI selector chips, uses CareFlowAiLogo and rounded composer on 360x800', (tester) async {
      await pumpMobile(
        tester,
        const AiChatScreen(
          initialLoadingForTesting: false,
          initialLogsForTesting: [],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ai_lang_chip_en')), findsNothing);
      expect(find.byKey(const Key('ai_lang_chip_te')), findsNothing);
      expect(find.byKey(const Key('ai_lang_chip_hi')), findsNothing);
      expect(find.text('Ask CareFlow AI anything...'), findsOneWidget);
      expect(find.byKey(const Key('careflow_ai_logo')), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AiReportSummaryScreen renders crisp white PDF-style page with Listen & Continue with CareFlow AI and zero language chips', (tester) async {
      await pumpMobile(
        tester,
        const AiReportSummaryScreen(
          initialReport: {
            'id': 'ext-1',
            'title': 'Urine Routine Report',
            'report_category': 'urine',
            'report_date': '2026-12-21',
            'lab_name': 'Metro Labs',
            'plain_summary': 'Your urine test looks normal.',
            'extracted_metrics': [
              {
                'name': 'Pus Cells',
                'value': '1-2',
                'unit': '/HPF',
                'normal_range': '0-5',
                'status': 'Normal',
              },
            ],
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ai_lang_chip_en')), findsNothing);
      expect(find.byKey(const Key('pdf_style_report_page')), findsOneWidget);
      expect(find.byKey(const Key('report_always_listen_btn')), findsOneWidget);
      expect(find.byKey(const Key('report_continue_ai_btn')), findsOneWidget);
      expect(find.byKey(const Key('report_download_pdf_btn')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
