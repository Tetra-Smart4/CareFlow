import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:careflow/screens/doctor/consultation/consultation_screen.dart';
import 'package:careflow/screens/patient/follow_ups/follow_ups_screen.dart';
import 'package:careflow/screens/patient/medical_records/medical_records_screen.dart';
import 'package:careflow/screens/patient/medical_records/record_details_screen.dart';
import 'package:careflow/screens/patient/notifications/patient_notifications_screen.dart';
import 'package:careflow/screens/patient/prescriptions/prescriptions_screen.dart';

Future<void> _pumpWithSize(
  WidgetTester tester,
  Widget child,
  Size size,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  await tester.pumpWidget(
    MaterialApp(
      key: ValueKey(size),
      routes: {
        '/patient/prescriptions': (_) =>
            const Scaffold(body: Center(child: Text('Prescriptions Route'))),
      },
      home: child,
    ),
  );
  await tester.pumpAndSettle(const Duration(milliseconds: 200));
}

void main() {
  testWidgets(
    'ConsultationScreen guides doctor through 4 steps (Symptoms/Vitals -> Diagnosis/Advice -> Prescription -> Labs/Follow-up/Submit) on 360x800 and 1280x800',
    (tester) async {
      for (final size in const [Size(360, 800), Size(1280, 800)]) {
        Map<String, dynamic>? capturedPayload;

        await _pumpWithSize(
          tester,
          ConsultationScreen(
            initialArgsForTesting: const {
              'patient_id': 'pat-1',
              'patient_name': 'Riya Kapoor',
              'clinic_id': 'clin-1',
              'appointment_id': 'appt-1',
              'reason': 'Cold',
              'clinic_medicines': [
                {'medicine_name': 'Dolo 650', 'strength': '650 mg'},
                {'medicine_name': 'Cetirizine 10mg', 'strength': '10 mg'},
              ],
            },
            onSubmitForTesting: (payload) async {
              capturedPayload = payload;
            },
          ),
          size,
        );

        // Step 1: Symptoms & Vitals
        expect(find.text('Step 1 of 4 • Symptoms & Vitals'), findsOneWidget);
        expect(find.byKey(const Key('booked_symptoms_banner')), findsOneWidget);
        expect(find.text('Cold'), findsWidgets);

        await tester.tap(find.byKey(const Key('symptom_chip_Cough')));
        await tester.pumpAndSettle();

        final symField = tester.widget<TextField>(
          find.byKey(const Key('consultation_symptoms_field')),
        );
        expect(symField.controller!.text, 'Cold, Cough');

        await tester.enterText(
          find.byKey(const Key('consultation_bp_field')),
          '120/80',
        );
        await tester.enterText(
          find.byKey(const Key('consultation_temp_field')),
          '100.2',
        );

        await tester.ensureVisible(find.byKey(const Key('step_1_next_btn')));
        await tester.tap(find.byKey(const Key('step_1_next_btn')));
        await tester.pumpAndSettle();

        // Step 2: Diagnosis & Clinical Notes
        expect(find.text('Step 2 of 4 • Diagnosis & Notes'), findsOneWidget);
        await tester.tap(
          find.byKey(const Key('diag_chip_Viral Upper Respiratory Infection')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('consultation_advice_field')),
          'Warm saline gargles and hydration',
        );

        await tester.ensureVisible(find.byKey(const Key('step_2_next_btn')));
        await tester.tap(find.byKey(const Key('step_2_next_btn')));
        await tester.pumpAndSettle();

        // Step 3: Prescription (Catalog + 1-tap Frequency/Timing/Duration)
        expect(find.text('Step 3 of 4 • Prescription'), findsOneWidget);
        await tester.tap(find.byKey(const Key('catalog_med_chip_Dolo 650')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('freq_chip_1-0-1')));
        await tester.tap(find.byKey(const Key('freq_chip_1-0-1')));
        await tester.ensureVisible(
          find.byKey(const Key('timing_chip_After Food')),
        );
        await tester.tap(find.byKey(const Key('timing_chip_After Food')));
        await tester.ensureVisible(
          find.byKey(const Key('duration_chip_5 Days')),
        );
        await tester.tap(find.byKey(const Key('duration_chip_5 Days')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('consultation_add_med_btn')),
        );
        await tester.tap(find.byKey(const Key('consultation_add_med_btn')));
        await tester.pumpAndSettle();
        expect(find.textContaining('Dolo 650'), findsWidgets);

        await tester.ensureVisible(find.byKey(const Key('step_3_next_btn')));
        await tester.tap(find.byKey(const Key('step_3_next_btn')));
        await tester.pumpAndSettle();

        // Step 4: Lab Tests, Follow-up Date & Summary -> Submit
        expect(find.text('Step 4 of 4 • Labs & Summary'), findsOneWidget);
        await tester.ensureVisible(find.byKey(const Key('lab_chip_CBC')));
        await tester.tap(find.byKey(const Key('lab_chip_CBC')));
        await tester.ensureVisible(find.byKey(const Key('followup_quick_5d')));
        await tester.tap(find.byKey(const Key('followup_quick_5d')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('consultation_review_summary_card')),
          findsOneWidget,
        );

        await tester.ensureVisible(
          find.byKey(const Key('complete_submit_consultation_btn')),
        );
        await tester.tap(
          find.byKey(const Key('complete_submit_consultation_btn')),
        );
        await tester.pumpAndSettle();

        expect(capturedPayload, isNotNull);
        expect(capturedPayload!['symptoms'], 'Cold, Cough');
        expect(
          capturedPayload!['diagnosis'],
          'Viral Upper Respiratory Infection',
        );
        expect(
          capturedPayload!['advice'],
          'Warm saline gargles and hydration',
        );
        expect(capturedPayload!['lab_tests'], 'CBC');
        expect(capturedPayload!['follow_up_date'], isNotEmpty);

        final meds =
            List<Map<String, dynamic>>.from(capturedPayload!['medicines']);
        expect(meds.length, 1);
        expect(meds.first['medicine_name'], 'Dolo 650');
        expect(meds.first['frequency'], '1-0-1');
        expect(meds.first['timing'], 'After Food');
        expect(meds.first['duration'], '5 Days');

        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'Patient CareFlow screens display submitted consultation summary, diagnosis, prescriptions, follow-up, clinic blood report & notification',
    (tester) async {
      // 1. Patient Medical Records Screen (Reports + Consultations)
      await _pumpWithSize(
        tester,
        const MedicalRecordsScreen(
          initialLoadingForTesting: false,
          initialReportsForTesting: [
            {
              'id': 'rep-lab',
              'report_type': 'Blood Test Report',
              'file_name': 'CBC_Blood_Report.pdf',
              'report_date': '2026-12-09',
              'plain_summary': 'Uploaded by clinic laboratory. Hemoglobin normal.',
            },
            {
              'id': 'rep-consult',
              'report_type': 'Consultation Summary',
              'file_name': 'Consultation Summary — Viral URI',
              'report_date': '2026-12-09',
              'plain_summary':
                  'Consulted with Dr. Venkat. Diagnosis: Viral Upper Respiratory Infection.',
            },
          ],
          initialEncountersForTesting: [
            {
              'id': 'enc-1',
              'date': '2026-12-09',
              'source': 'Doctor Consultation',
              'doctor_name': 'Venkat',
              'title': 'Viral Upper Respiratory Infection',
              'diagnosis': 'Viral Upper Respiratory Infection',
              'symptoms': 'Cold, Cough',
              'follow_up_date': '2026-12-14',
              'notes': 'Advice & Care: Warm saline gargles\nRecommended Lab Tests: CBC',
            },
          ],
        ),
        const Size(360, 800),
      );

      expect(find.text('Blood Test Report'), findsOneWidget);
      expect(find.text('Consultation Summary'), findsOneWidget);

      await tester.tap(find.text('Date History (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Viral Upper Respiratory Infection'), findsOneWidget);
      expect(find.textContaining('Dr. Venkat'), findsOneWidget);
      expect(find.textContaining('Follow-up: 2026-12-14'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 2. Patient Record Details Screen
      await _pumpWithSize(
        tester,
        const RecordDetailsScreen(
          record: {
            'date': '2026-12-09',
            'doctor_name': 'Venkat',
            'symptoms': 'Cold, Cough',
            'diagnosis': 'Viral Upper Respiratory Infection',
            'notes': 'Advice & Care: Warm saline gargles\nRecommended Lab Tests: CBC',
            'follow_up_date': '2026-12-14',
            'prescriptions': [
              {
                'medicine_name': 'Dolo 650',
                'dosage': '650 mg',
                'frequency': '1-0-1',
                'duration': '5 Days',
                'instructions': 'After Food',
              },
            ],
          },
        ),
        const Size(360, 800),
      );

      expect(find.textContaining('Dr. Venkat'), findsOneWidget);
      expect(find.text('Cold, Cough'), findsOneWidget);
      expect(find.text('Viral Upper Respiratory Infection'), findsWidgets);
      expect(find.textContaining('Dolo 650'), findsOneWidget);
      expect(find.text('2026-12-14'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 3. Patient Prescriptions Screen
      await _pumpWithSize(
        tester,
        const PrescriptionsScreen(
          initialLoadingForTesting: false,
          initialPrescriptionsForTesting: [
            {
              'id': 'rx-1',
              'created_at': '2026-12-09',
              'doctor_name': 'Venkat',
              'medicine_name': 'Dolo 650',
              'dosage': '650 mg',
              'frequency': '1-0-1',
              'instructions': 'After Food',
            },
          ],
        ),
        const Size(360, 800),
      );
      expect(find.text('Dolo 650 (650 mg)'), findsOneWidget);
      expect(find.textContaining('Dr. Venkat'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 4. Patient Follow-ups & Notification Screen
      await _pumpWithSize(
        tester,
        const FollowUpsScreen(
          initialLoadingForTesting: false,
          initialFollowUpsForTesting: [
            {
              'follow_up_date': '2026-12-14',
              'doctor_name': 'Dr. Venkat',
              'notes': 'Review symptoms & CBC report',
              'status': 'scheduled',
            },
          ],
        ),
        const Size(360, 800),
      );
      expect(find.text('Dr. Venkat'), findsOneWidget);
      expect(find.textContaining('2026-12-14'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _pumpWithSize(
        tester,
        const PatientNotificationsScreen(
          initialLoadingForTesting: false,
          initialNotificationsForTesting: [
            {
              'title': 'Consultation Summary Ready',
              'body':
                  'Your consultation summary & prescription from Dr. Venkat is ready',
            },
          ],
        ),
        const Size(360, 800),
      );
      expect(
        find.text(
          'Your consultation summary & prescription from Dr. Venkat is ready',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
