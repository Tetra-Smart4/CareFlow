import 'package:careflow/data/local/careflow_local_db.dart';
import 'package:careflow/models/medication_reminder.dart';
import 'package:careflow/repositories/medication_reminder_repository.dart';
import 'package:careflow/screens/patient/medications/add_edit_medicine_screen.dart';
import 'package:careflow/screens/patient/medications/medication_reminder_screen.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _setSize(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  group('1. Model Helpers for Dropdown-First Add/Edit & Status Logic', () {
    test('parseDosageToTypeAndAmount & formatDosage round-trip cleanly', () {
      expect(MedicationReminder.formatDosage('Tablet', '1'), '1 tablet');
      expect(MedicationReminder.formatDosage('Tablet', '2'), '2 tablets');
      expect(MedicationReminder.formatDosage('Tablet', '0.5'), '0.5 tablet');
      expect(MedicationReminder.formatDosage('Capsule', '2'), '2 capsules');
      expect(MedicationReminder.formatDosage('Syrup', '5 ml'), '5 ml');
      expect(MedicationReminder.formatDosage('Drops', '2 drops'), '2 drops');
      expect(MedicationReminder.formatDosage('Inhaler', '2 puffs'), '2 puffs');
      expect(MedicationReminder.formatDosage('Injection', '1 ml'), '1 ml');
      expect(MedicationReminder.formatDosage('Other', '1'), '1 dose');

      expect(
        MedicationReminder.parseDosageToTypeAndAmount('1½ tablets'),
        (type: 'Tablet', amount: '1.5'),
      );
      expect(
        MedicationReminder.parseDosageToTypeAndAmount('½ tablet'),
        (type: 'Tablet', amount: '0.5'),
      );
      expect(
        MedicationReminder.parseDosageToTypeAndAmount('10 ml'),
        (type: 'Syrup', amount: '10 ml'),
      );
      expect(
        MedicationReminder.parseDosageToTypeAndAmount('3 drops'),
        (type: 'Drops', amount: '3 drops'),
      );
      expect(
        MedicationReminder.parseDosageToTypeAndAmount('2 puffs'),
        (type: 'Inhaler', amount: '2 puffs'),
      );
      expect(
        MedicationReminder.parseDosageToTypeAndAmount('500 mg'),
        (type: 'Other', amount: '500 mg'),
      );
    });

    test('isCourseActiveOn & buildTodayDoseMaps exclude paused and deleted medicines', () {
      final today = DateTime(2026, 12, 25);
      expect(
        MedicationReminder.isCourseActiveOn(
          {'is_active': true, 'start_date': '2026-12-25', 'end_date': '2026-12-29'},
          nowOverride: today,
        ),
        isTrue,
      );
      expect(
        MedicationReminder.isCourseActiveOn(
          {'is_active': false, 'start_date': '2026-12-25'},
          nowOverride: today,
        ),
        isFalse,
      );
      expect(
        MedicationReminder.isCourseActiveOn(
          {
            'is_active': true,
            'start_date': '2026-12-25',
            'deleted_at': '2026-12-25T05:00:00Z',
          },
          nowOverride: today,
        ),
        isFalse,
      );
      expect(
        MedicationReminder.isCourseActiveOn(
          {'status': 'paused', 'start_date': '2026-12-25'},
          nowOverride: today,
        ),
        isFalse,
      );
      expect(
        MedicationReminder.isCourseActiveOn(
          {'status': 'deleted', 'start_date': '2026-12-25'},
          nowOverride: today,
        ),
        isFalse,
      );

      final activeRem = MedicationReminder(
        id: 'rem-active',
        patientId: 'p1',
        medicineName: 'Dolo 650',
        reminderTimes: const ['09:00'],
        startDate: today,
        isActive: true,
      );
      final pausedRem = activeRem.copyWith(id: 'rem-paused', isActive: false);
      final deletedRem = activeRem.copyWith(
        id: 'rem-deleted',
        isActive: false,
        deletedAt: DateTime.utc(2026, 12, 25, 4, 0),
      );

      final todayDoses = MedicationReminderRepository.buildTodayDoseMaps(
        reminders: [activeRem, pausedRem, deletedRem],
        doseLogs: const [],
        day: today,
      );
      expect(todayDoses.map((d) => d['reminder_id']), ['rem-active']);

      final paused = MedicationReminderRepository.buildPausedReminders(
        [activeRem, pausedRem, deletedRem],
      );
      expect(paused.map((r) => r.id), ['rem-paused']);
    });
  });

  group('2. Redesigned Dropdown-First Add Medicine Page', () {
    testWidgets('Validates name, Days min=1 stepper, dropdowns & Caretaker inline fields on 360x800 and 1280x800', (tester) async {
      for (final size in const [Size(360, 800), Size(1280, 800)]) {
        await _setSize(tester, size);
        Map<String, dynamic>? saved;

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('add_$size'),
            home: AddEditMedicineScreen(
              nowOverrideForTesting: DateTime.utc(2026, 12, 25, 4, 0),
              availableContacts: const [
                {
                  'id': 'ct-1',
                  'name': 'Priya Nair',
                  'phone': '+919876543210',
                },
              ],
              onSaveForTesting: (payload) async {
                saved = payload;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Inline validation on empty Medicine Name
        final saveBtn = find.byKey(const Key('patient_save_added_medicine_btn'));
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();
        expect(find.text('Medicine name is required.'), findsOneWidget);
        expect(saved, isNull);

        // Enter Medicine Name
        await tester.ensureVisible(
          find.byKey(const Key('patient_add_med_name_field')),
        );
        await tester.enterText(
          find.byKey(const Key('patient_add_med_name_field')),
          'Azithromycin',
        );

        // 2. Switch Type Tablet -> Syrup and verify amount dropdown adapts
        await tester.tap(find.byKey(const Key('med_type_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Syrup').last);
        await tester.pumpAndSettle();
        expect(find.text('5 ml'), findsOneWidget);

        // 3. Days Up/Down stepper including min=1 validation
        await tester.enterText(find.byKey(const Key('med_days_input')), '1');
        await tester.pumpAndSettle();
        final downBtn = tester.widget<IconButton>(
          find.byKey(const Key('med_days_down_btn')),
        );
        expect(downBtn.onPressed, isNull); // disabled at min=1

        await tester.tap(find.byKey(const Key('med_days_up_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('med_days_up_btn')));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextFormField>(
            find.byKey(const Key('med_days_input')),
          ).controller!.text,
          '3',
        );

        // Clearing days triggers inline min=1 validation
        await tester.enterText(find.byKey(const Key('med_days_input')), '0');
        await tester.pumpAndSettle();
        expect(find.text('Minimum 1 day.'), findsOneWidget);
        await tester.enterText(find.byKey(const Key('med_days_input')), '5');
        await tester.pumpAndSettle();

        // 4. Frequency dropdown adjusts reminder timing dropdown rows
        await tester.tap(find.byKey(const Key('med_frequency_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Three times daily').last);
        await tester.pumpAndSettle();
        expect(find.text('Time 1'), findsOneWidget);
        expect(find.text('Time 2'), findsOneWidget);
        expect(find.text('Time 3'), findsOneWidget);
        expect(find.text('Time 4'), findsNothing);

        // 5. Meal timing dropdown
        await tester.ensureVisible(
          find.byKey(const Key('med_meal_timing_dropdown')),
        );
        await tester.tap(find.byKey(const Key('med_meal_timing_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Before food').last);
        await tester.pumpAndSettle();

        // 6. Caretaker dropdown -> select existing contact
        final caretakerFinder = find.byKey(const ValueKey('med_caretaker___none__'));
        await tester.ensureVisible(caretakerFinder);
        await tester.tap(caretakerFinder);
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Priya Nair').last);
        await tester.pumpAndSettle();

        // 7. Save Medicine verifies exact computed payload
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        expect(saved, isNotNull);
        expect(saved!['medicine_name'], 'Azithromycin');
        expect(saved!['medicine_type'], 'syrup');
        expect(saved!['dosage'], '5 ml');
        expect(saved!['duration_days'], 5);
        expect(saved!['start_date'], '2026-12-25');
        expect(saved!['end_date'], '2026-12-29');
        expect(saved!['frequency'], 'Three times daily');
        expect((saved!['reminder_times'] as List).length, 3);
        expect(saved!['meal_instruction'], 'Before food');
        expect(saved!['caretaker_contact_id'], 'ct-1');
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('Edit Medicine pre-fills all saved fields accurately including custom time', (tester) async {
      await _setSize(tester, const Size(360, 800));
      Map<String, dynamic>? updatedPayload;

      final existing = MedicationReminder(
        id: 'rem-edit-1',
        patientId: 'p1',
        source: 'patient',
        medicineName: 'Pantoprazole',
        medicineType: 'capsule',
        dosage: '2 capsules',
        frequency: 'Twice daily',
        mealInstruction: 'Empty stomach',
        reminderTimes: const ['08:15', '20:00'],
        startDate: DateTime(2026, 12, 20),
        endDate: DateTime(2026, 12, 26), // 7 days
        caretakerContactId: 'ct-2',
        isActive: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: AddEditMedicineScreen(
            existingReminder: existing,
            availableContacts: const [
              {'id': 'ct-2', 'name': 'Ramesh', 'phone': '+919988776655'},
            ],
            onSaveForTesting: (payload) async {
              updatedPayload = payload;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Edit Medicine'), findsOneWidget);
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('Pantoprazole'), findsOneWidget);
      expect(find.text('Capsule'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(
        tester.widget<TextFormField>(
          find.byKey(const Key('med_days_input')),
        ).controller!.text,
        '7',
      );
      expect(find.text('Twice daily'), findsOneWidget);
      expect(find.text('08:15 AM'), findsOneWidget);
      expect(find.text('08:00 PM'), findsOneWidget);
      expect(find.text('Empty stomach'), findsOneWidget);
      expect(find.textContaining('Ramesh'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const Key('patient_save_added_medicine_btn')),
      );
      await tester.tap(
        find.byKey(const Key('patient_save_added_medicine_btn')),
      );
      await tester.pumpAndSettle();

      expect(updatedPayload, isNotNull);
      expect(updatedPayload!['id'], 'rem-edit-1');
      expect(updatedPayload!['medicine_type'], 'capsule');
      expect(updatedPayload!['dosage'], '2 capsules');
      expect(updatedPayload!['duration_days'], 7);
      expect(updatedPayload!['reminder_times'], ['08:15', '20:00']);
      expect(updatedPayload!['meal_instruction'], 'Empty stomach');
      expect(updatedPayload!['caretaker_contact_id'], 'ct-2');
      expect(tester.takeException(), isNull);
    });
  });

  group('3. Delete & Pause/Resume UI + Error Handling + Offline Drift Cache', () {
    testWidgets('Pause moves card to Paused section with Paused badge; Resume restores Active; error rolls back visibly', (tester) async {
      await _setSize(tester, const Size(360, 800));
      final rem = MedicationReminder(
        id: 'rem-p1',
        patientId: 'p1',
        source: 'patient',
        medicineName: 'Cetirizine',
        dosage: '1 tablet',
        mealInstruction: 'After food',
        reminderTimes: const ['21:00'],
        startDate: MedicationReminder.istToday(),
        endDate: MedicationReminder.istToday().add(const Duration(days: 4)),
        isActive: true,
      );

      final events = <String>[];
      var failNext = false;

      await tester.pumpWidget(
        MaterialApp(
          home: MedicationReminderScreen(
            initialLoadingForTesting: false,
            initialDosesForTesting: [
              {
                'id': 'dose-p1',
                'reminder_id': 'rem-p1',
                'medicine_name': 'Cetirizine',
                'dosage': '1 tablet',
                'meal_instruction': 'After food',
                'time_hhmm': '21:00',
                'status': 'pending',
                'is_reminder_active': true,
                'period_group': 'Evening / Night',
                '_reminder': rem,
              },
            ],
            initialPrescriptionsForTesting: const [],
            onTogglePauseForTesting: (r, next) async {
              if (failNext) throw StateError('Permission denied by RLS');
              events.add('${r.id}:$next');
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Active badge + Pause and Delete buttons visible side-by-side
      expect(find.byKey(const Key('reminder_state_badge_dose-p1')), findsOneWidget);
      expect(find.text('Active'), findsWidgets);
      expect(find.byKey(const Key('pause_resume_reminder_btn_rem-p1')), findsOneWidget);
      expect(find.byKey(const Key('soft_remove_reminder_btn_rem-p1')), findsOneWidget);

      // Simulate Pause failure -> must roll back and show clear error
      failNext = true;
      await tester.ensureVisible(find.byKey(const Key('pause_resume_reminder_btn_rem-p1')));
      await tester.tap(find.byKey(const Key('pause_resume_reminder_btn_rem-p1')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Permission denied by RLS'), findsOneWidget);
      expect(find.byKey(const Key('dose_card_dose-p1')), findsOneWidget); // rolled back!

      // Succeed Pause -> removed from upcoming doses, auto-expanded in Paused section
      failNext = false;
      await tester.ensureVisible(find.byKey(const Key('pause_resume_reminder_btn_rem-p1')));
      await tester.tap(find.byKey(const Key('pause_resume_reminder_btn_rem-p1')));
      await tester.pumpAndSettle();
      expect(events, ['rem-p1:false']);
      expect(find.byKey(const Key('dose_card_dose-p1')), findsNothing);
      expect(find.byKey(const Key('paused_badge_rem-p1')), findsOneWidget);
      expect(find.byKey(const Key('resume_reminder_rem-p1')), findsOneWidget);
      expect(find.byKey(const Key('delete_paused_reminder_rem-p1')), findsOneWidget);

      // Resume -> restores Active card in today's doses
      await tester.drag(find.byType(ListView).first, const Offset(0, -400));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('resume_reminder_rem-p1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('resume_reminder_rem-p1')));
      await tester.pumpAndSettle();
      expect(events, ['rem-p1:false', 'rem-p1:true']);
      expect(find.text('Cetirizine'), findsOneWidget);
      expect(find.text('Pause'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Delete shows confirmation dialog, removes item on confirm & rolls back visibly on error', (tester) async {
      await _setSize(tester, const Size(360, 800));
      final rem = MedicationReminder(
        id: 'rem-d1',
        patientId: 'p1',
        source: 'doctor',
        doctorName: 'Dr. Rao',
        medicineName: 'Amoxicillin',
        dosage: '1 capsule',
        mealInstruction: 'After food',
        reminderTimes: const ['09:00'],
        startDate: MedicationReminder.istToday(),
        endDate: MedicationReminder.istToday().add(const Duration(days: 5)),
        isActive: true,
      );

      var failDelete = true;
      var deletedCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: MedicationReminderScreen(
            initialLoadingForTesting: false,
            initialDosesForTesting: [
              {
                'id': 'dose-d1',
                'reminder_id': 'rem-d1',
                'medicine_name': 'Amoxicillin',
                'dosage': '1 capsule',
                'meal_instruction': 'After food',
                'time_hhmm': '09:00',
                'status': 'pending',
                'reminder_source': 'doctor',
                'is_reminder_active': true,
                'period_group': 'Morning',
                '_reminder': rem,
              },
            ],
            initialPrescriptionsForTesting: const [],
            onDeleteForTesting: (r) async {
              if (failDelete) throw StateError('FK constraint blocked delete');
              deletedCount++;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Cancel dialog leaves medicine intact
      await tester.ensureVisible(find.byKey(const Key('soft_remove_reminder_btn_rem-d1')));
      await tester.tap(find.byKey(const Key('soft_remove_reminder_btn_rem-d1')));
      await tester.pumpAndSettle();
      expect(find.text('Delete Medicine?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Amoxicillin'), findsOneWidget);

      // Failed delete rolls back and shows clear error snackbar
      await tester.tap(find.byKey(const Key('soft_remove_reminder_btn_rem-d1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm_soft_remove_rem-d1')));
      await tester.pumpAndSettle();
      expect(find.textContaining('FK constraint blocked delete'), findsOneWidget);
      expect(find.text('Amoxicillin'), findsOneWidget);

      // Successful delete removes medicine immediately
      failDelete = false;
      await tester.tap(find.byKey(const Key('soft_remove_reminder_btn_rem-d1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm_soft_remove_rem-d1')));
      await tester.pumpAndSettle();
      expect(deletedCount, 1);
      expect(find.text('Amoxicillin'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    test('CareFlowLocalDb persists pause/resume, deletes reminders + pending logs while keeping taken history, and prunes server-deleted rows', () async {
      final db = CareFlowLocalDb(NativeDatabase.memory());
      addTearDown(db.close);

      const userId = 'user-cache-1';
      await db.upsertReminders(userId, [
        {
          'id': 'rem-a',
          'patient_id': userId,
          'medicine_name': 'Med A',
          'is_active': true,
          'created_at': '2026-12-25T01:00:00Z',
        },
        {
          'id': 'rem-b',
          'patient_id': userId,
          'medicine_name': 'Med B',
          'is_active': true,
          'created_at': '2026-12-25T02:00:00Z',
        },
      ]);
      await db.upsertDoseLogs(userId, [
        {
          'id': 'log-a-taken',
          'reminder_id': 'rem-a',
          'patient_id': userId,
          'status': 'taken',
          'scheduled_at': '2026-12-24T03:30:00Z',
        },
        {
          'id': 'log-a-pending',
          'reminder_id': 'rem-a',
          'patient_id': userId,
          'status': 'pending',
          'scheduled_at': '2026-12-25T03:30:00Z',
        },
      ]);

      // Queue an earlier update on rem-a to ensure delete drops it
      await db.enqueueOutbox(
        userId: userId,
        entityType: 'medication_reminders',
        operation: 'update_reminder',
        payload: {'id': 'rem-a', 'medicine_name': 'Med A Updated'},
      );

      // Pause rem-b and verify persistence
      await db.setReminderActiveLocal(
        userId: userId,
        reminderId: 'rem-b',
        isActive: false,
      );
      final afterPause = await db.getReminders(userId);
      final medB = afterPause.firstWhere((r) => r['id'] == 'rem-b');
      expect(medB['is_active'], isFalse);
      expect(medB['paused_at'], isNotNull);

      // Delete rem-a -> drops pending log + stale outbox, preserves taken log
      await db.deleteReminderLocal(userId, 'rem-a');
      final afterDelete = await db.getReminders(userId);
      expect(afterDelete.map((r) => r['id']), ['rem-b']);
      final logs = await db.getDoseLogs(userId);
      expect(logs.map((l) => l['id']), ['log-a-taken']);
      expect(await db.countPendingOutbox(userId), 0);

      // Queue offline delete for rem-b -> replaceRemindersFromServer must NOT resurrect it
      await db.enqueueOutbox(
        userId: userId,
        entityType: 'medication_reminders',
        operation: 'delete_reminder',
        payload: {'id': 'rem-b'},
      );
      await db.replaceRemindersFromServer(userId, [
        {
          'id': 'rem-b',
          'patient_id': userId,
          'medicine_name': 'Med B',
          'is_active': true,
        },
        {
          'id': 'rem-c',
          'patient_id': userId,
          'medicine_name': 'Med C',
          'is_active': true,
        },
      ]);
      final synced = await db.getReminders(userId);
      expect(synced.map((r) => r['id']), ['rem-c']);
    });
  });
}
