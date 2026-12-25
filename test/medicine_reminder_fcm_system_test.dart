import 'package:careflow/models/medication_reminder.dart';
import 'package:careflow/repositories/medication_reminder_repository.dart';
import 'package:careflow/repositories/medication_repository.dart';
import 'package:careflow/screens/patient/dashboard/patient_dashboard.dart';
import 'package:careflow/screens/patient/emergency/emergency_contact_screen.dart';
import 'package:careflow/screens/patient/medications/medication_history_screen.dart';
import 'package:careflow/screens/patient/medications/medication_reminder_screen.dart';
import 'package:careflow/services/notification_service.dart';
import 'package:careflow/widgets/medication/notification_permission_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Medicine Reminder & Notification System Tests', () {
    test('MedicationReminder serialization, grouping & time formatting', () {
      final rem = MedicationReminder.fromJson({
        'id': 'rem-1',
        'patient_id': 'pat-1',
        'added_by_user_id': 'doc-1',
        'source': 'doctor',
        'doctor_name': 'Meera Rao',
        'medicine_name': 'Metformin 500mg',
        'dosage': '1 tablet',
        'meal_instruction': 'After food',
        'reminder_times': ['19:30', '09:30', '14:00'],
        'start_date': '2026-12-20',
        'end_date': '2026-12-30',
        'grace_minutes': 30,
        'is_active': true,
      });

      expect(rem.isDoctorPrescribed, isTrue);
      expect(rem.reminderTimes, ['09:30', '14:00', '19:30']);
      expect(rem.isDueOn(DateTime(2026, 12, 22)), isTrue);
      expect(rem.isDueOn(DateTime(2026, 12, 19)), isFalse);
      expect(rem.isDueOn(DateTime(2026, 12, 31)), isFalse);
      expect(MedicationReminder.formatTime12h('09:30'), '9:30 AM');
      expect(MedicationReminder.formatTime12h('19:30'), '7:30 PM');
      expect(MedicationReminder.periodGroupForHhmm('09:30'), 'Morning');
      expect(MedicationReminder.periodGroupForHhmm('14:00'), 'Afternoon');
      expect(MedicationReminder.periodGroupForHhmm('19:30'), 'Evening / Night');
    });

    test('Privacy-first alarm copy hides medicine names and diagnoses', () {
      expect(
        NotificationService.formatAlarmTitle('9:30 AM'),
        '\u{1F48A} Medicine Reminder \u2014 9:30 AM',
      );
      final body = NotificationService.formatAlarmBody(
        dosage: '1 tablet',
        mealInstruction: 'After food',
      );
      expect(body, 'Time for your tablet (after food). Tap to mark as taken.');
      expect(body.toLowerCase().contains('diabetes'), isFalse);
      expect(body.toLowerCase().contains('metformin'), isFalse);

      final syrupBody = NotificationService.formatAlarmBody(
        dosage: '5 ml',
        mealInstruction: 'Before food',
      );
      expect(
        syrupBody,
        'Time for your dose (before food). Tap to mark as taken.',
      );
    });

    test('buildTodayDoseMaps merges reminder schedule with dose logs cleanly', () {
      final day = DateTime(2026, 12, 22);
      final rem = MedicationReminder(
        id: 'rem-doc-1',
        patientId: 'pat-1',
        source: 'doctor',
        doctorName: 'Anil Kumar',
        medicineName: 'Amoxicillin 500mg',
        dosage: '1 tablet',
        mealInstruction: 'After food',
        reminderTimes: const ['09:30', '19:30'],
        startDate: DateTime(2026, 12, 20),
        endDate: DateTime(2026, 12, 28),
      );
      final doseLogs = [
        {
          'id': 'log-1',
          'reminder_id': 'rem-doc-1',
          'scheduled_at': '2026-12-22T09:30:00+05:30', // 2026-12-22T04:00:00Z
          'status': 'taken',
        },
      ];

      final rows = MedicationReminderRepository.buildTodayDoseMaps(
        reminders: [rem],
        doseLogs: doseLogs,
        day: day,
      );

      expect(rows.length, 2);
      expect(rows[0]['time_hhmm'], '09:30');
      expect(rows[0]['status'], 'taken');
      expect(rows[0]['period_group'], 'Morning');
      expect(rows[0]['reminder_source'], 'doctor');
      expect(rows[1]['time_hhmm'], '19:30');
      expect(rows[1]['status'], 'pending');
      expect(rows[1]['period_group'], 'Evening / Night');
    });

    testWidgets(
      'Medicine Tracker displays permission card, progress, period groups & source badges without overflow',
      (tester) async {
        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final now = DateTime.now();
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('tracker_$size'),
              home: MedicationReminderScreen(
                initialLoadingForTesting: false,
                showPermissionCardForTesting: true,
                initialDosesForTesting: [
                  {
                    'id': 'd-morn',
                    'medicine_name': 'Vitamin D',
                    'dosage': '1 tablet',
                    'meal_instruction': 'After food',
                    'time_hhmm': '09:30',
                    'scheduled_time': DateTime(now.year, now.month, now.day, 9, 30)
                        .toIso8601String(),
                    'status': 'taken',
                    'reminder_source': 'doctor',
                    'doctor_name': 'Rao',
                    'period_group': 'Morning',
                  },
                  {
                    'id': 'd-eve',
                    'medicine_name': 'Magnesium',
                    'dosage': '1 tablet',
                    'meal_instruction': 'Before food',
                    'time_hhmm': '19:30',
                    'scheduled_time':
                        DateTime(now.year, now.month, now.day, 19, 30)
                            .toIso8601String(),
                    'status': 'pending',
                    'reminder_source': 'patient',
                    'period_group': 'Evening / Night',
                  },
                ],
                initialPrescriptionsForTesting: const [],
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(NotificationPermissionCard), findsOneWidget);
          expect(
            find.text(
              'Never miss a tablet—get timely reminders even when offline',
            ),
            findsOneWidget,
          );
          expect(find.text('Allow Reminders'), findsOneWidget);
          expect(find.text('1 of 2 doses taken today'), findsOneWidget);
          await tester.scrollUntilVisible(
            find.text('Morning'),
            150,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          expect(find.text('Morning'), findsOneWidget);
          await tester.scrollUntilVisible(
            find.text('Prescribed by Dr. Rao'),
            150,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          expect(find.text('Prescribed by Dr. Rao'), findsOneWidget);
          expect(find.text('Taken'), findsOneWidget);

          await tester.scrollUntilVisible(
            find.text('Evening / Night'),
            250,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          expect(find.text('Evening / Night'), findsOneWidget);
          await tester.scrollUntilVisible(
            find.text('Mark Taken'),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          expect(find.text('Added by You'), findsOneWidget);
          expect(find.text('Pending'), findsOneWidget);
          expect(find.text('Mark Taken'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );

    test('Bounded end_date scheduling stops alarms after course ends', () {
      final remWithEnd = MedicationReminder(
        id: 'rem-course-1',
        patientId: 'pat-1',
        medicineName: 'Amoxicillin',
        reminderTimes: const ['09:30'],
        startDate: DateTime(2026, 12, 22),
        endDate: DateTime(2026, 12, 24),
      );
      final bounded = NotificationService.computeAlarmDatesForReminder(
        reminder: remWithEnd,
        hhmm: '09:30',
        nowOverride: DateTime(2026, 12, 22, 8, 0),
      );
      expect(bounded.length, 3);
      expect(bounded.every((s) => s.repeating == false), isTrue);
      expect(
        bounded.map((s) => MedicationReminder.formatDateIso(s.date)).toList(),
        ['2026-12-22', '2026-12-23', '2026-12-24'],
      );

      final pastEnd = NotificationService.computeAlarmDatesForReminder(
        reminder: remWithEnd,
        hhmm: '09:30',
        nowOverride: DateTime(2026, 12, 24, 10, 0),
      );
      expect(pastEnd, isEmpty);

      final ongoing = MedicationReminder(
        id: 'rem-ongoing-1',
        patientId: 'pat-1',
        medicineName: 'Vitamin D',
        reminderTimes: const ['09:30'],
        startDate: DateTime(2026, 12, 22),
      );
      final ongoingSlots = NotificationService.computeAlarmDatesForReminder(
        reminder: ongoing,
        hhmm: '09:30',
        nowOverride: DateTime(2026, 12, 22, 8, 0),
      );
      expect(ongoingSlots.length, 1);
      expect(ongoingSlots.first.repeating, isTrue);
    });

    test('Midnight Mark Taken resolves yesterday when no date is passed', () {
      final explicit = NotificationService.resolveAlarmScheduledAt(
        {'time_hhmm': '23:30', 'scheduled_date': '2026-12-21'},
        nowOverride: DateTime(2026, 12, 22, 0, 15),
      );
      expect(explicit, DateTime(2026, 12, 21, 23, 30));

      final inferred = NotificationService.resolveAlarmScheduledAt(
        {'time_hhmm': '23:30'},
        nowOverride: DateTime(2026, 12, 22, 0, 15),
      );
      expect(inferred, DateTime(2026, 12, 21, 23, 30));
    });

    test('Privacy-safe escalation copy omits medicine name and dosage', () {
      final msg = MedicationRepository.formatPrivacySafeMissedAlert(
        patientName: 'Aarav Sharma',
        scheduledTimeLabel: '9:30 AM',
      );
      expect(msg, 'Aarav missed their scheduled 9:30 AM medicine reminder.');
      expect(msg.toLowerCase().contains('amoxicillin'), isFalse);
      expect(msg.toLowerCase().contains('500'), isFalse);
    });

    test('buildTodayDoseMaps excludes paused reminders cleanly', () {
      final day = DateTime(2026, 12, 22);
      final active = MedicationReminder(
        id: 'rem-active',
        patientId: 'pat-1',
        medicineName: 'Calcium',
        reminderTimes: const ['09:00'],
        startDate: day,
        isActive: true,
      );
      final paused = MedicationReminder(
        id: 'rem-paused',
        patientId: 'pat-1',
        medicineName: 'Old Tablet',
        reminderTimes: const ['09:00'],
        startDate: day,
        isActive: false,
      );

      final todayMaps = MedicationReminderRepository.buildTodayDoseMaps(
        reminders: [active, paused],
        doseLogs: const [],
        day: day,
      );
      final pausedList =
          MedicationReminderRepository.buildPausedReminders([active, paused]);

      expect(todayMaps.length, 1);
      expect(todayMaps.first['reminder_id'], 'rem-active');
      expect(pausedList.length, 1);
      expect(pausedList.first.id, 'rem-paused');
    });

    testWidgets(
      'Paused / Archived section is collapsed and expands with Paused badge, Resume & Delete',
      (tester) async {
        final pausedRem = MedicationReminder(
          id: 'rem-old-1',
          patientId: 'pat-1',
          medicineName: 'Stopped Course',
          dosage: '1 tablet',
          reminderTimes: const ['08:00'],
          startDate: DateTime(2026, 12, 20),
          isActive: false,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: MedicationReminderScreen(
              initialLoadingForTesting: false,
              initialDosesForTesting: const [],
              initialPausedRemindersForTesting: [pausedRem],
              initialPrescriptionsForTesting: const [],
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Paused / Archived (1)'), findsOneWidget);
        expect(find.text('Stopped Course'), findsNothing); // collapsed

        await tester.ensureVisible(find.text('Paused / Archived (1)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Paused / Archived (1)'));
        await tester.pumpAndSettle();
        expect(find.text('Stopped Course'), findsOneWidget);
        expect(find.text('Paused'), findsOneWidget);
        expect(find.text('Resume'), findsOneWidget);
        expect(find.text('Delete'), findsOneWidget);
        expect(find.text('NOT TAKEN'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'EmergencyContactScreen shows email field, phone-only notice & toggle switch',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: EmergencyContactScreen(
              initialLoadingForTesting: false,
              initialContactsForTesting: [
                {
                  'id': 'ec-1',
                  'name': 'Priya Sharma',
                  'relationship': 'Spouse',
                  'phone': '+91 9876543210',
                  'caretaker_email': 'priya@example.com',
                  'notify_on_missed_dose': true,
                },
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Priya Sharma'), findsOneWidget);
        expect(find.text('priya@example.com'), findsOneWidget);
        expect(
          find.textContaining('Phone-only contacts do not get automatic SMS.'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('emergency_toggle_ec-1')), findsOneWidget);

        await tester.tap(find.byIcon(Icons.add));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('emergency_email_field')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    test('Prevents duplicate emergency_contacts insert & parses duration', () {
      expect(
        MedicationReminderScreen.shouldInsertEmergencyContact(
          name: 'Priya',
          phone: '+91 9876543210',
          initialName: 'Priya',
          initialPhone: '919876543210',
        ),
        isFalse,
      );
      expect(
        MedicationReminderScreen.shouldInsertEmergencyContact(
          name: 'Ravi',
          phone: '9876500000',
          initialName: 'Priya',
          initialPhone: '9876543210',
        ),
        isTrue,
      );
      expect(
        MedicationReminderScreen.shouldInsertEmergencyContact(
          name: 'Priya',
          phone: '9876543210',
          initialName: '',
          initialPhone: '',
        ),
        isTrue,
      );
      expect(MedicationReminderScreen.parseDurationDays('10 Days'), 10);
      expect(MedicationReminderScreen.parseDurationDays('7'), 7);
      expect(MedicationReminderScreen.parseDurationDays('invalid'), isNull);
    });

    test('Expired 5-day course excluded from active & moved to Completed', () {
      final testNow = DateTime.utc(2026, 12, 22, 13, 30); // 2026-12-22 19:00 IST
      final expiredRx = <String, dynamic>{
        'id': 'rx-old',
        'medicine_name': 'Amoxicillin',
        'start_date': '2026-12-11',
        'duration': '5 Days',
        'status': 'active',
      };
      expect(
        MedicationReminder.formatDateIso(
          MedicationReminder.computeCourseEndDate(expiredRx)!,
        ),
        '2026-12-15',
      );
      expect(
        MedicationReminder.isCourseActiveOn(expiredRx, nowOverride: testNow),
        isFalse,
      );
      expect(
        MedicationReminder.isCourseCompletedOn(expiredRx, nowOverride: testNow),
        isTrue,
      );

      final expiredRem = MedicationReminder(
        id: 'rem-exp',
        patientId: 'pat-1',
        medicineName: 'Old Antibiotic',
        reminderTimes: const ['09:00'],
        startDate: DateTime(2026, 12, 11),
        endDate: DateTime(2026, 12, 15),
        isActive: true,
      );
      expect(
        MedicationReminderRepository.buildTodayDoseMaps(
          reminders: [expiredRem],
          doseLogs: const [],
          day: testNow,
        ),
        isEmpty,
      );
      expect(
        MedicationReminderRepository.buildCompletedReminders(
          [expiredRem],
          nowOverride: testNow,
        ).map((r) => r.id),
        ['rem-exp'],
      );
    });

    testWidgets(
      '0 / 3 doses taken never shows 100% progress',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: MedicationReminderScreen(
              initialLoadingForTesting: false,
              initialDosesForTesting: [
                {'id': 'd1', 'medicine_name': 'Med A', 'status': 'pending', 'time_hhmm': '09:00', 'period_group': 'Morning'},
                {'id': 'd2', 'medicine_name': 'Med B', 'status': 'pending', 'time_hhmm': '14:00', 'period_group': 'Afternoon'},
                {'id': 'd3', 'medicine_name': 'Med C', 'status': 'pending', 'time_hhmm': '21:00', 'period_group': 'Evening / Night'},
              ],
              initialPrescriptionsForTesting: [],
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('0 of 3 doses taken today'), findsOneWidget);
        expect(find.text('0%'), findsOneWidget);
        expect(find.text('100%'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'MedicationHistoryScreen shows TAKEN only, excludes future PENDING & converts UTC to IST',
      (tester) async {
        final rawRows = [
          {
            'id': 'h-future',
            'medicine_name': 'Future Med',
            'status': 'pending',
            'scheduled_at': '2026-12-23T04:00:00Z',
          },
          {
            'id': 'h-morn',
            'medicine_name': 'Pan-40',
            'dosage': '1 tablet',
            'meal_instruction': 'Before food',
            'status': 'taken',
            'scheduled_at': '2026-12-22T04:00:00Z', // 09:30 AM IST
            'taken_at': '2026-12-22T04:15:00Z', // 09:45 AM IST
          },
          {
            'id': 'h-eve',
            'medicine_name': 'Dolo 650',
            'dosage': '1 tablet',
            'meal_instruction': 'After food',
            'status': 'taken',
            'scheduled_at': '2026-12-22T14:00:00Z', // 07:30 PM IST
            'taken_at': '2026-12-22T14:50:00Z', // 08:20 PM IST
          },
        ];

        expect(
          MedicationHistoryScreen.formatIstDateAndTime('2026-12-22T04:00:00Z')
              .timeLabel,
          '09:30 AM',
        );
        expect(
          MedicationHistoryScreen.formatIstDateAndTime('2026-12-22T14:00:00Z')
              .timeLabel,
          '07:30 PM',
        );
        expect(
          MedicationHistoryScreen.formatIstDateAndTime('2026-12-22T14:50:00Z')
              .timeLabel,
          '08:20 PM',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: MedicationHistoryScreen(
              initialLoadingForTesting: false,
              initialHistoryForTesting: rawRows,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Future Med'), findsNothing);
        expect(find.textContaining('PENDING'), findsNothing);
        expect(find.text('Scheduled: 09:30 AM'), findsOneWidget);
        expect(find.text('Scheduled: 07:30 PM'), findsOneWidget);
        expect(find.text('Taken at: 08:20 PM'), findsOneWidget);
        expect(find.text('22 Dec 2026'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Smart Home dinner nudge & Dr. prefix normalization',
      (tester) async {
        // 2026-12-22 19:00 IST == 2026-12-22 13:30 UTC
        final sevenPmIstUtc = DateTime.utc(2026, 12, 22, 13, 30);
        final nudge = MedicationReminder.buildHomeDoseNudge(
          activeTodayDoses: [
            {
              'medicine_name': 'Dolo 650',
              'time_hhmm': '21:00',
              'meal_instruction': 'After food',
              'status': 'pending',
            },
          ],
          hasActiveCourses: true,
          nowOverride: sevenPmIstUtc,
        );
        expect(
          nudge,
          'You have Dolo 650 at 9:00 PM. Have your dinner soon so you can take it after food.',
        );

        expect(
          MedicationReminder.formatDoctorName('Dr A Durga Bhavani'),
          'Dr. A Durga Bhavani',
        );
        expect(
          MedicationReminder.formatDoctorName('Dr. Dr. A Durga Bhavani'),
          'Dr. A Durga Bhavani',
        );

        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: PatientDashboard(
              initialLoadingForTesting: false,
              nowOverrideForTesting: sevenPmIstUtc,
              initialMedicationsForTesting: const [
                {
                  'id': 'm1',
                  'medicine_name': 'Dolo 650',
                  'dosage': '1 tablet',
                  'frequency': '9:00 PM',
                  'meal_timing': 'After food',
                  'duration': '5 days',
                  'doctor_name': 'Dr A Durga Bhavani',
                },
              ],
              initialTodayDosesForTesting: const [
                {
                  'id': 'td1',
                  'medicine_name': 'Dolo 650',
                  'time_hhmm': '21:00',
                  'meal_instruction': 'After food',
                  'status': 'pending',
                },
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('home_smart_dose_nudge')),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Have your dinner soon'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.textContaining('Dr. A Durga Bhavani'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Dr. A Durga Bhavani'), findsOneWidget);
        expect(find.textContaining('Dr. Dr'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
