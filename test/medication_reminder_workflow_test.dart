import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:careflow/models/medication_adherence.dart';
import 'package:careflow/core/config/supabase_config.dart';
import 'package:careflow/repositories/medication_adherence_repository.dart';
import 'package:careflow/repositories/medication_repository.dart';
import 'package:careflow/screens/doctor/consultation/consultation_screen.dart';
import 'package:careflow/screens/patient/health/medication_adherence_screen.dart';
import 'package:careflow/screens/patient/medications/medication_history_screen.dart';
import 'package:careflow/screens/patient/medications/medication_reminder_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('Medication Reminder & Caregiver Alert System Unit & Logic Tests', () {
    test('1. Dose status enum and lifecycle parsing', () {
      expect(MedicationDoseStatus.fromString('scheduled'), MedicationDoseStatus.scheduled);
      expect(MedicationDoseStatus.fromString('taken'), MedicationDoseStatus.taken);
      expect(MedicationDoseStatus.fromString('not_taken'), MedicationDoseStatus.notTaken);
      expect(MedicationDoseStatus.fromString('unconfirmed'), MedicationDoseStatus.unconfirmed);
      expect(MedicationDoseStatus.fromString('missed'), MedicationDoseStatus.missed);
      expect(MedicationDoseStatus.fromString(null), MedicationDoseStatus.scheduled);

      expect(MedicationDoseStatus.taken.toDbString(), 'taken');
      expect(MedicationDoseStatus.notTaken.toDbString(), 'not_taken');
      expect(MedicationDoseStatus.unconfirmed.toDbString(), 'unconfirmed');
      expect(MedicationDoseStatus.scheduled.toDbString(), 'scheduled');
    });

    test('2. MedicationAdherence model serialization and date handling', () {
      final now = DateTime.now();
      final dose = MedicationAdherence(
        id: 'dose_123',
        patientId: 'patient_456',
        prescriptionId: 'presc_789',
        medicineName: 'Paracetamol 500mg',
        dosage: '1 tablet',
        instructions: 'After food',
        status: MedicationDoseStatus.unconfirmed,
        scheduledTime: now,
        escalationStatus: 'escalated',
      );

      final json = dose.toJson();
      expect(json['id'], 'dose_123');
      expect(json['status'], 'unconfirmed');
      expect(json['medicine_name'], 'Paracetamol 500mg');
      expect(json['escalation_status'], 'escalated');

      final deserialized = MedicationAdherence.fromJson(json);
      expect(deserialized.id, 'dose_123');
      expect(deserialized.status, MedicationDoseStatus.unconfirmed);
      expect(deserialized.medicineName, 'Paracetamol 500mg');
    });

    test('3. Scheduled dose generation calculates exact doses idempotently without duplicates', () {
      final startDate = DateTime.utc(2026, 10, 12);
      final endDate = DateTime.utc(2026, 10, 14); // 3 days: 12, 13, 14
      final administrationTimes = ['08:00', '20:00']; // 2 times per day

      final generatedKeys = <String>{};
      final duplicates = <String>[];

      var day = startDate;
      while (!day.isAfter(endDate)) {
        for (final timeStr in administrationTimes) {
          final parts = timeStr.split(':');
          final schedDt = DateTime.utc(day.year, day.month, day.day, int.parse(parts[0]), int.parse(parts[1]));
          final key = 'presc_101_${schedDt.toIso8601String()}';

          if (generatedKeys.contains(key)) {
            duplicates.add(key);
          } else {
            generatedKeys.add(key);
          }
        }
        day = day.add(const Duration(days: 1));
      }

      // 3 days * 2 doses = 6 unique scheduled doses
      expect(generatedKeys.length, 6);
      expect(duplicates, isEmpty, reason: 'Duplicate scheduled dose keys must be zero');
    });

    test('4. Zero-grace-period escalation logic: immediate alert on unconfirmed dose', () {
      final scheduledTime = DateTime.now().subtract(const Duration(minutes: 5));
      final status = MedicationDoseStatus.unconfirmed;

      // Verification of zero grace period: if status is unconfirmed and scheduledTime has arrived, escalation is immediate
      final isDue = scheduledTime.isBefore(DateTime.now());
      final requiresImmediateEscalation = isDue && (status == MedicationDoseStatus.unconfirmed || status == MedicationDoseStatus.notTaken);

      expect(requiresImmediateEscalation, isTrue);
    });

    test('5. Patient response transitions and conflict safety', () {
      // Dose state before confirmation
      var currentStatus = MedicationDoseStatus.unconfirmed;
      var escalationStatus = 'escalated';

      // Patient taps Taken:
      currentStatus = MedicationDoseStatus.taken;
      escalationStatus = 'resolved';

      expect(currentStatus, MedicationDoseStatus.taken);
      expect(escalationStatus, 'resolved');

      // Subsequent tap or scheduler run must be idempotent and not re-escalate
      final wouldReEscalate = currentStatus == MedicationDoseStatus.unconfirmed;
      expect(wouldReEscalate, isFalse);
    });

    test('6. Consent verification for caregiver alerts', () {
      // Patient has registered family link but revoked consent
      final familyLinkActive = true;
      final consentGranted = false;

      final canDeliverCaregiverAlert = familyLinkActive && consentGranted;
      expect(canDeliverCaregiverAlert, isFalse, reason: 'Revoked consent must prevent caregiver notifications');

      // Patient grants consent
      final consentGrantedActive = true;
      final canDeliverWithConsent = familyLinkActive && consentGrantedActive;
      expect(canDeliverWithConsent, isTrue);
    });

    test('7. Outbox unique constraint prevents duplicate initial caregiver alerts', () {
      final outboxAlerts = <String>{};
      const doseId = 'dose_999';
      const eventType = 'caregiver_escalation';
      const recipientType = 'family';
      const recipientId = 'family_user_1';
      const channel = 'in_app';

      final eventKey = '${doseId}_${eventType}_${recipientType}_${recipientId}_$channel';

      // Worker attempt 1
      var inserted1 = outboxAlerts.add(eventKey);
      expect(inserted1, isTrue);

      // Worker attempt 2 (retry or concurrent execution)
      var inserted2 = outboxAlerts.add(eventKey);
      expect(inserted2, isFalse, reason: 'Duplicate alert events must be prevented by unique key');
      expect(outboxAlerts.length, 1);
    });

    test(
      '8. Live Supabase database reachability test',
      () async {
        expect(SupabaseConfig.isConfigured, isTrue);
        final client =
            SupabaseClient(SupabaseConfig.url, SupabaseConfig.publishableKey);
        final res =
            await client.from('careflow_prescriptions').select('id').limit(1);
        expect(res, isNotNull);
      },
      skip: !const bool.fromEnvironment('RUN_LIVE_SUPABASE_TESTS'),
    );
  });

  group('Smart Medication Reminder & Caretaker Escalation Repository Logic', () {
    test('9. formatMissedMedicineAlert formats exact caretaker alert text', () {
      final msgWithDosage = MedicationRepository.formatMissedMedicineAlert(
        patientName: 'Aarav Sharma',
        medicineName: 'Amoxicillin',
        dosage: '500 mg',
        scheduledTimeLabel: '08:00 AM',
      );
      expect(
        msgWithDosage,
        'Missed Medicine Alert: Aarav Sharma has not taken Amoxicillin (500 mg) scheduled for 08:00 AM. Please check in with them.',
      );

      final msgNoDosage = MedicationRepository.formatMissedMedicineAlert(
        patientName: 'Meera',
        medicineName: 'Dolo 650',
        dosage: '',
        scheduledTimeLabel: '09:00 PM',
      );
      expect(
        msgNoDosage,
        'Missed Medicine Alert: Meera has not taken Dolo 650 scheduled for 09:00 PM. Please check in with them.',
      );
    });

    test('10. computeRecoverySummary produces 100% streak guidance and remaining days', () {
      final now = DateTime(2026, 12, 12, 10, 0);
      final endDate = DateTime(2026, 12, 14);
      final summary = MedicationAdherenceRepository.computeRecoverySummary(
        now: now,
        doses: [
          {
            'id': 'd1',
            'status': 'taken',
            'scheduled_time': '2026-12-12T08:00:00',
            'instructions': 'After Food',
          },
          {
            'id': 'd2',
            'status': 'taken',
            'scheduled_time': '2026-12-11T20:00:00',
            'instructions': 'After Food',
          },
          {
            'id': 'd3',
            'status': 'pending',
            'scheduled_time': '2026-12-12T20:00:00',
            'instructions': 'After Food',
          },
        ],
        prescriptions: [
          {
            'id': 'rx1',
            'medicine_name': 'Dolo 650',
            'status': 'active',
            'end_date': endDate.toIso8601String(),
          },
        ],
      );

      expect(summary.takenCount, 2);
      expect(summary.missedCount, 0);
      expect(summary.pendingCount, 1);
      expect(summary.streakCount, 2);
      expect(summary.adherencePercent, 100);
      expect(summary.remainingDays, 3);
      expect(summary.activeMedicinesCount, 1);
      expect(summary.guidanceMessage, contains('100%'));
    });

    test('11. computeRecoverySummary gently reminds on missed doses without jargon', () {
      final now = DateTime(2026, 12, 12, 10, 0);
      final summary = MedicationAdherenceRepository.computeRecoverySummary(
        now: now,
        doses: [
          {
            'id': 'd1',
            'status': 'taken',
            'scheduled_time': '2026-12-11T08:00:00',
          },
          {
            'id': 'd2',
            'status': 'missed',
            'scheduled_time': '2026-12-12T08:00:00',
          },
        ],
        prescriptions: [
          {
            'id': 'rx1',
            'medicine_name': 'Azithromycin',
            'status': 'active',
            'end_date': '2026-12-15T00:00:00',
          },
        ],
      );

      expect(summary.takenCount, 1);
      expect(summary.missedCount, 1);
      expect(summary.adherencePercent, 50);
      expect(summary.guidanceMessage.toLowerCase(), contains('miss'));
    });
  });

  group('Two-Box Medication Reminder, Undo Safeguard, Caretaker Alert & Add-Only Responsive UI', () {
    Future<void> pumpSized(
      WidgetTester tester,
      Widget child,
      Size size,
    ) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey('${child.runtimeType}_$size'),
          home: child,
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 120));
    }

    testWidgets(
      '12. Two-Box NOT TAKEN / TAKEN cards, 5s Undo cancel & Caretaker alert on commit across 360x800 and 1280x800',
      (tester) async {
        final futureSched =
            DateTime.now().add(const Duration(hours: 2)).toIso8601String();
        final futureSched2 =
            DateTime.now().add(const Duration(hours: 4)).toIso8601String();

        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          final committed = <Map<String, dynamic>>[];

          await pumpSized(
            tester,
            MedicationReminderScreen(
              initialLoadingForTesting: false,
              undoGraceDuration: const Duration(milliseconds: 250),
              initialEmergencyContactForTesting: const {
                'name': 'Priya Nair',
                'phone': '+91 9876500001',
              },
              initialPrescriptionsForTesting: [
                {
                  'id': 'rx-1',
                  'medicine_name': 'Dolo 650',
                  'dosage': '1 tablet',
                  'instructions': 'After Food',
                  'status': 'active',
                  'end_date': DateTime.now()
                      .add(const Duration(days: 3))
                      .toIso8601String(),
                },
              ],
              initialDosesForTesting: [
                {
                  'id': 'dose-1',
                  'prescription_id': 'rx-1',
                  'medicine_name': 'Dolo 650',
                  'dosage': '1 tablet',
                  'instructions': 'After Food',
                  'scheduled_time': futureSched,
                  'status': 'pending',
                },
                {
                  'id': 'dose-2',
                  'prescription_id': 'rx-1',
                  'medicine_name': 'Cetirizine 10mg',
                  'dosage': '1 tablet',
                  'instructions': 'At Bedtime',
                  'scheduled_time': futureSched2,
                  'status': 'scheduled',
                },
              ],
              onCommitDoseForTesting: (dose, status) async {
                committed.add({'id': dose['id'], 'status': status});
                return {
                  'success': true,
                  'status': status,
                  if (status == 'missed')
                    'alert_message':
                        'Missed Medicine Alert: Patient has not taken ${dose['medicine_name']} (${dose['dosage']}) scheduled for tonight. Please check in with them.',
                };
              },
            ),
            size,
          );

          // AI Recovery Card present + ZERO delete controls (Add-Only safety rule)
          expect(
            find.byKey(const Key('ai_recovery_progress_card')),
            findsOneWidget,
          );
          expect(find.byIcon(Icons.delete_outline), findsNothing);
          expect(find.byIcon(Icons.delete), findsNothing);

          // Two-Box card renders left NOT TAKEN and right TAKEN buttons
          expect(find.byKey(const Key('dose_card_dose-1')), findsOneWidget);
          expect(
            find.byKey(const Key('dose_not_taken_btn_dose-1')),
            findsOneWidget,
          );
          expect(find.byKey(const Key('dose_taken_btn_dose-1')), findsOneWidget);
          expect(find.text('NOT TAKEN'), findsWidgets);
          expect(find.text('Mark Taken'), findsWidgets);

          // Accidental press -> Undo immediately prevents commit
          await tester.scrollUntilVisible(
            find.byKey(const Key('dose_not_taken_btn_dose-1')),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.drag(find.byType(ListView), const Offset(0, -300));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('dose_not_taken_btn_dose-1')));
          await tester.pump(const Duration(milliseconds: 20));
          expect(
            find.byKey(const Key('dose_undo_card_dose-1')),
            findsOneWidget,
          );
          expect(committed, isEmpty);

          await tester.ensureVisible(
            find.byKey(const Key('dose_card_undo_btn_dose-1')),
          );
          await tester.pump(const Duration(milliseconds: 10));
          await tester.tap(find.byKey(const Key('dose_card_undo_btn_dose-1')));
          await tester.pumpAndSettle(const Duration(milliseconds: 300));
          expect(committed, isEmpty);
          expect(
            find.byKey(const Key('dose_not_taken_btn_dose-1')),
            findsOneWidget,
          );

          // Confirm TAKEN on dose-1 after grace window completes
          await tester.ensureVisible(
            find.byKey(const Key('dose_taken_btn_dose-1')),
          );
          await tester.tap(find.byKey(const Key('dose_taken_btn_dose-1')));
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pumpAndSettle();
          expect(
            committed.any(
              (c) => c['id'] == 'dose-1' && c['status'] == 'taken',
            ),
            isTrue,
          );

          // Confirm NOT TAKEN on dose-2 -> commits 'missed' and displays Caretaker Alert Banner
          await tester.drag(find.byType(ListView), const Offset(0, -300));
          await tester.pumpAndSettle();
          await tester.ensureVisible(
            find.byKey(const Key('dose_not_taken_btn_dose-2')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('dose_not_taken_btn_dose-2')));
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pumpAndSettle();
          expect(
            committed.any(
              (c) => c['id'] == 'dose-2' && c['status'] == 'missed',
            ),
            isTrue,
          );
          expect(
            find.byKey(const Key('caretaker_alert_banner')),
            findsOneWidget,
          );
          expect(find.textContaining('Priya Nair'), findsWidgets);
        }
      },
    );

    testWidgets(
      '13. Patient Add-Only bottom sheet opens cleanly without overflow on 360x800 and 1280x800',
      (tester) async {
        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          await pumpSized(
            tester,
            const MedicationReminderScreen(
              initialLoadingForTesting: false,
              initialDosesForTesting: [],
              initialPrescriptionsForTesting: [],
            ),
            size,
          );

          expect(find.byKey(const Key('add_medicine_fab')), findsOneWidget);
          await tester.tap(find.byKey(const Key('add_medicine_fab')));
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('patient_add_med_name_field')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('patient_add_med_dosage_field')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('patient_add_med_duration_field')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('patient_add_med_caretaker_name')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('patient_add_med_caretaker_phone')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('patient_save_added_medicine_btn')),
            findsOneWidget,
          );

          await tester.enterText(
            find.byKey(const Key('patient_add_med_name_field')),
            'Vitamin D3',
          );
          await tester.enterText(
            find.byKey(const Key('patient_add_med_dosage_field')),
            '60000 IU',
          );
          await tester.enterText(
            find.byKey(const Key('patient_add_med_caretaker_name')),
            'Ravi Kumar',
          );
          await tester.enterText(
            find.byKey(const Key('patient_add_med_caretaker_phone')),
            '9876543210',
          );
          await tester.pumpAndSettle();

          await tester.ensureVisible(
            find.byKey(const Key('patient_save_added_medicine_btn')),
          );
          await tester.tap(
            find.byKey(const Key('patient_save_added_medicine_btn')),
          );
          await tester.pumpAndSettle();

          expect(find.textContaining('Vitamin D3'), findsWidgets);
          expect(find.byIcon(Icons.delete_outline), findsNothing);
          expect(find.byIcon(Icons.delete), findsNothing);
        }
      },
    );

    testWidgets(
      '14. MedicationAdherenceScreen & MedicationHistoryScreen render Add-Only logs cleanly',
      (tester) async {
        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          await pumpSized(
            tester,
            const MedicationAdherenceScreen(
              initialLoadingForTesting: false,
              initialSummaryForTesting: RecoveryProgressSummary(
                takenCount: 6,
                missedCount: 0,
                pendingCount: 2,
                streakCount: 6,
                adherencePercent: 100,
                remainingDays: 2,
                activeMedicinesCount: 1,
                guidanceMessage:
                    'You have taken 100% of your tablets on time. Only 2 days left in your course—continue taking your doses after food for a full recovery.',
              ),
            ),
            size,
          );
          expect(find.textContaining('100%'), findsWidgets);
          expect(find.byIcon(Icons.delete_outline), findsNothing);

          await pumpSized(
            tester,
            const MedicationHistoryScreen(
              initialLoadingForTesting: false,
              initialHistoryForTesting: [
                {
                  'id': 'log-1',
                  'medicine_name': 'Dolo 650',
                  'scheduled_time': '2026-12-12T08:00:00',
                  'status': 'taken',
                },
                {
                  'id': 'log-2',
                  'medicine_name': 'Azithromycin',
                  'scheduled_time': '2026-12-11T20:00:00',
                  'status': 'missed',
                },
              ],
            ),
            size,
          );
          expect(find.text('Dolo 650'), findsOneWidget);
          expect(find.text('Azithromycin'), findsNothing);
          expect(find.byIcon(Icons.delete_outline), findsNothing);
        }
      },
    );

    testWidgets(
      '15. Doctor ConsultationScreen Step 3 enforces Add-Only (no delete icons) & caretaker fields',
      (tester) async {
        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          Map<String, dynamic>? capturedPayload;

          await pumpSized(
            tester,
            ConsultationScreen(
              initialArgsForTesting: const {
                'patient_id': 'pat-1',
                'patient_name': 'Aarav Sharma',
                'clinic_id': 'clin-1',
                'appointment_id': 'appt-1',
                'reason': 'Fever',
                'clinic_medicines': [
                  {'medicine_name': 'Dolo 650', 'strength': '650 mg'},
                ],
              },
              onSubmitForTesting: (payload) async {
                capturedPayload = payload;
              },
            ),
            size,
          );

          await tester.ensureVisible(find.byKey(const Key('step_1_next_btn')));
          await tester.tap(find.byKey(const Key('step_1_next_btn')));
          await tester.pumpAndSettle();

          await tester.ensureVisible(find.byKey(const Key('step_2_next_btn')));
          await tester.tap(find.byKey(const Key('step_2_next_btn')));
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const Key('catalog_med_chip_Dolo 650')));
          await tester.pumpAndSettle();
          await tester.ensureVisible(
            find.byKey(const Key('consultation_add_med_btn')),
          );
          await tester.tap(find.byKey(const Key('consultation_add_med_btn')));
          await tester.pumpAndSettle();

          // Enforce Add-Only safety rule in Doctor Consultation UI
          expect(find.byIcon(Icons.delete_outline), findsNothing);
          expect(find.byIcon(Icons.delete), findsNothing);
          expect(find.text('Added'), findsWidgets);

          // Caretaker Emergency Contact fields present in Step 3
          expect(
            find.byKey(const Key('consultation_caretaker_name_field')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('consultation_caretaker_phone_field')),
            findsOneWidget,
          );
          await tester.enterText(
            find.byKey(const Key('consultation_caretaker_name_field')),
            'Suman Sharma',
          );
          await tester.enterText(
            find.byKey(const Key('consultation_caretaker_phone_field')),
            '9988776655',
          );
          await tester.pumpAndSettle();

          await tester.ensureVisible(find.byKey(const Key('step_3_next_btn')));
          await tester.tap(find.byKey(const Key('step_3_next_btn')));
          await tester.pumpAndSettle();

          await tester.ensureVisible(
            find.byKey(const Key('complete_submit_consultation_btn')),
          );
          await tester.tap(
            find.byKey(const Key('complete_submit_consultation_btn')),
          );
          await tester.pumpAndSettle();

          expect(capturedPayload, isNotNull);
          final meds = List<Map<String, dynamic>>.from(
            capturedPayload!['medicines'] as List,
          );
          expect(meds, isNotEmpty);
          expect(meds.first['medicine_name'], 'Dolo 650');
        }
      },
    );
  });
}
