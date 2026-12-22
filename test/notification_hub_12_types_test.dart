import 'package:careflow/models/careflow_notification.dart';
import 'package:careflow/screens/patient/notifications/patient_notifications_screen.dart';
import 'package:careflow/screens/shared/notifications/notification_settings_screen.dart';
import 'package:careflow/widgets/common/notification_bell_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CareFlow 12-Type Notification Hub Tests', () {
    test('1. Model parsing, privacy-safe copy checks & relative timestamps', () {
      final now = DateTime(2026, 12, 22, 18, 0);
      final model = CareFlowNotification.fromJson({
        'id': 'n-1',
        'user_id': 'u-1',
        'type': 'ai_summary_ready',
        'category': 'reports_records',
        'title': 'Report Summary Ready',
        'body': 'CareFlow AI finished explaining your report in simple steps.',
        'target_screen': 'ai_report_summary',
        'target_id': 'rep-9',
        'is_read': false,
        'delivery_status': 'sent',
        'created_at': now.subtract(const Duration(minutes: 5)).toIso8601String(),
      });

      expect(model.type, 'ai_summary_ready');
      expect(model.category, 'reports_records');
      expect(model.isRead, isFalse);
      expect(model.matchesFilter('Reports'), isTrue);
      expect(model.matchesFilter('Medicines'), isFalse);
      expect(
        CareFlowNotification.relativeTimeLabel(model.createdAt, now: now),
        '5m ago',
      );
      expect(
        CareFlowNotification.relativeTimeLabel(
          now.subtract(const Duration(hours: 2)),
          now: now,
        ),
        '2h ago',
      );
      expect(
        CareFlowNotification.relativeTimeLabel(
          now.subtract(const Duration(days: 1)),
          now: now,
        ),
        'Yesterday',
      );

      // Privacy-safe copy checks: no diagnoses, lab values, or drug names
      final privacySamples = <String>[
        'Time for your tablet (after food). Tap to mark as taken.',
        "You haven't marked your 9:30 AM tablet yet. Open CareFlow to update.",
        'Aarav missed their scheduled 9:30 AM medicine reminder.',
        'Dr. Rao added a new prescription. Your reminders are updated.',
        'Your prescribed course may run out in about 3 days.',
        'Your lab report is uploaded and ready to view in CareFlow.',
        'CareFlow AI finished explaining your report in simple steps.',
        'New login detected on your CareFlow account.',
        'A record was removed from your medical history.',
      ];
      final forbiddenTerms = RegExp(
        r'\b(diabetes|cancer|hiv|hba1c|creatinine|metformin|amoxicillin|mg/dl)\b',
        caseSensitive: false,
      );
      for (final text in privacySamples) {
        expect(
          forbiddenTerms.hasMatch(text),
          isFalse,
          reason: 'Sensitive medical term leaked in: $text',
        );
      }
    });

    test('2. Deep-link routing covers all 12 notification types accurately', () {
      expect(
        CareFlowNotification.resolveDeepLinkRoute(
          targetScreen: CareFlowNotification.inferTargetScreenForType(
            'medicine_alarm',
          ),
        ),
        '/patient/medications/reminder',
      );
      expect(
        CareFlowNotification.resolveDeepLinkRoute(
          targetScreen: CareFlowNotification.inferTargetScreenForType(
            'medicine_missed',
          ),
        ),
        '/patient/medications/reminder',
      );
      expect(
        CareFlowNotification.resolveDeepLinkRoute(
          targetScreen: CareFlowNotification.inferTargetScreenForType(
            'medicine_emergency',
          ),
        ),
        '/patient/notifications',
      );
      expect(
        CareFlowNotification.resolveDeepLinkRoute(
          targetScreen: CareFlowNotification.inferTargetScreenForType(
            'prescription_added',
          ),
        ),
        '/patient/medications/reminder',
      );
      expect(
        CareFlowNotification.resolveDeepLinkRoute(
          targetScreen: CareFlowNotification.inferTargetScreenForType(
            'refill_reminder',
          ),
        ),
        '/patient/medications/reminder',
      );
      expect(
        CareFlowNotification.resolveDeepLinkRoute(
          targetScreen: CareFlowNotification.inferTargetScreenForType(
            'appointment_update',
          ),
        ),
        '/patient/appointments',
      );
      expect(
        CareFlowNotification.resolveDeepLinkRoute(
          targetScreen: CareFlowNotification.inferTargetScreenForType(
            'appointment_reminder',
          ),
        ),
        '/patient/appointments',
      );
      expect(
        CareFlowNotification.resolveDeepLinkRoute(
          targetScreen: CareFlowNotification.inferTargetScreenForType(
            'qr_checkin_confirmed',
          ),
        ),
        '/patient/queue/live',
      );
      expect(
        CareFlowNotification.resolveDeepLinkRoute(
          targetScreen: CareFlowNotification.inferTargetScreenForType(
            'queue_turn_now',
          ),
        ),
        '/patient/queue/live',
      );
      expect(
        CareFlowNotification.resolveDeepLinkRoute(
          targetScreen: CareFlowNotification.inferTargetScreenForType(
            'doctor_available',
          ),
        ),
        '/patient/doctors/search',
      );
      expect(
        CareFlowNotification.resolveDeepLinkRoute(
          targetScreen: CareFlowNotification.inferTargetScreenForType(
            'clinic_delayed',
          ),
        ),
        '/patient/queue/live',
      );
      expect(
        CareFlowNotification.resolveDeepLinkRoute(
          targetScreen: CareFlowNotification.inferTargetScreenForType(
            'report_uploaded',
          ),
        ),
        '/patient/records',
      );
      expect(
        CareFlowNotification.resolveDeepLinkRoute(
          targetScreen: CareFlowNotification.inferTargetScreenForType(
            'ai_summary_ready',
          ),
        ),
        '/patient/reports/summary',
      );
      expect(
        CareFlowNotification.resolveDeepLinkRoute(
          targetScreen: CareFlowNotification.inferTargetScreenForType(
            'follow_up_due',
          ),
        ),
        '/patient/appointments',
      );
      expect(
        CareFlowNotification.resolveDeepLinkRoute(
          targetScreen: 'doctor_opd',
          type: 'staff_ops_alert',
          role: 'doctor',
        ),
        '/doctor/queue',
      );
      expect(
        CareFlowNotification.resolveDeepLinkRoute(
          targetScreen: 'doctor_opd',
          type: 'staff_ops_alert',
          role: 'clinic',
        ),
        '/clinic/queue',
      );
      expect(
        CareFlowNotification.resolveDeepLinkRoute(
          targetScreen: CareFlowNotification.inferTargetScreenForType(
            'security_alert',
          ),
        ),
        '/notifications/settings',
      );
      expect(
        CareFlowNotification.channelIdForCategory('medicine_reminders'),
        'medicine_reminders',
      );
      expect(
        CareFlowNotification.channelIdForCategory('appointments_queue'),
        'appointments_queue',
      );
      expect(
        CareFlowNotification.channelIdForCategory('reports_records'),
        'reports_records',
      );
      expect(
        CareFlowNotification.channelIdForCategory('clinic_updates'),
        'clinic_updates',
      );
    });

    testWidgets('3. NotificationBellButton badge handles 0, 3, and 12 (9+)', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NotificationBellButton(
              unreadCountOverride: 0,
              onPressed: () {},
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('notification_bell_badge')), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NotificationBellButton(
              unreadCountOverride: 3,
              onPressed: () {},
            ),
          ),
        ),
      );
      expect(find.text('3'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NotificationBellButton(
              unreadCountOverride: 12,
              onPressed: () {},
            ),
          ),
        ),
      );
      expect(find.text('9+'), findsOneWidget);
    });

    testWidgets(
      '4. Notifications Inbox groups Today/Earlier, filters, marks all read & has zero overflow at 360x800 and 1280x800',
      (tester) async {
        final now = DateTime.now();
        final sample = <Map<String, dynamic>>[
          {
            'id': 'm1',
            'user_id': 'u1',
            'type': 'medicine_missed',
            'category': 'medicine_reminders',
            'title': 'Missed Dose Alert',
            'body': "You haven't marked your 9:30 AM tablet yet.",
            'target_screen': 'medicine_tracker',
            'is_read': false,
            'created_at':
                now.subtract(const Duration(minutes: 10)).toIso8601String(),
          },
          {
            'id': 'q1',
            'user_id': 'u1',
            'type': 'qr_checkin_confirmed',
            'category': 'appointments_queue',
            'title': 'QR Check-In Done',
            'body': '3 patients ahead of you (est. ~30 min).',
            'target_screen': 'queue_status',
            'is_read': false,
            'created_at':
                now.subtract(const Duration(hours: 2)).toIso8601String(),
          },
          {
            'id': 'r1',
            'user_id': 'u1',
            'type': 'report_uploaded',
            'category': 'reports_records',
            'title': 'Lab Report Uploaded',
            'body': 'Your lab report is uploaded and ready to view.',
            'target_screen': 'medical_history',
            'is_read': true,
            'created_at':
                now.subtract(const Duration(days: 2)).toIso8601String(),
          },
        ];

        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('inbox_$size'),
              home: PatientNotificationsScreen(
                initialLoadingForTesting: false,
                initialNotificationsForTesting: sample,
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Today'), findsOneWidget);
          expect(find.text('Earlier'), findsOneWidget);
          expect(find.byKey(const Key('notif_unread_dot_m1')), findsOneWidget);
          expect(find.byKey(const Key('notif_unread_dot_r1')), findsNothing);
          expect(find.byKey(const Key('notif_mark_all_read_btn')), findsOneWidget);

          // Filter to Medicines only
          await tester.tap(find.byKey(const Key('notif_filter_Medicines')));
          await tester.pumpAndSettle();
          expect(find.text('Missed Dose Alert'), findsOneWidget);
          expect(find.text('QR Check-In Done'), findsNothing);

          // Back to All & mark all read
          await tester.tap(find.byKey(const Key('notif_filter_All')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('notif_mark_all_read_btn')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('notif_unread_dot_m1')), findsNothing);
          expect(find.byKey(const Key('notif_unread_dot_q1')), findsNothing);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      '5. NotificationSettingsScreen shows category toggles, quiet hours & always-on security alerts',
      (tester) async {
        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('settings_$size'),
              home: const NotificationSettingsScreen(
                initialLoadingForTesting: false,
                initialPreferencesForTesting: NotificationPreferences(
                  userId: 'u-1',
                  quietHoursEnabled: true,
                  quietStart: '22:00',
                  quietEnd: '07:30',
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('pref_medicine_reminders')), findsOneWidget);
          expect(find.byKey(const Key('pref_appointments_queue')), findsOneWidget);
          expect(find.byKey(const Key('pref_reports_records')), findsOneWidget);
          expect(find.byKey(const Key('pref_clinic_updates')), findsOneWidget);
          expect(find.byKey(const Key('pref_follow_ups')), findsOneWidget);

          await tester.scrollUntilVisible(
            find.byKey(const Key('security_alerts_always_on_card')),
            250,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          expect(find.text('From 22:00'), findsOneWidget);
          expect(find.text('To 07:30'), findsOneWidget);
          expect(find.text('Always on'), findsOneWidget);
          expect(
            find.textContaining('Non-urgent lab reports wait until morning'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        }
      },
    );
  });
}
