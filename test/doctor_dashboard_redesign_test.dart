import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:careflow/screens/doctor/dashboard/doctor_dashboard.dart';
import 'package:careflow/screens/doctor/patients/patient_details_screen.dart';
import 'package:careflow/screens/doctor/patients/patient_list_screen.dart';
import 'package:careflow/screens/doctor/profile/doctor_profile_screen.dart';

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
        '/doctor/consultation': (_) =>
            const Scaffold(body: Center(child: Text('Consultation Page'))),
      },
      home: child,
    ),
  );
  await tester.pumpAndSettle(const Duration(milliseconds: 200));
}

void main() {
  testWidgets(
    'DoctorDashboard switches across Home, Patients, and Profile cleanly on 360x800 and 1280x800',
    (tester) async {
      for (final size in const [Size(360, 800), Size(1280, 800)]) {
        await _pumpWithSize(tester, const DoctorDashboard(), size);

        final navBar = tester.widget<NavigationBar>(
          find.byType(NavigationBar),
        );
        expect(
          navBar.destinations
              .map((d) => (d as NavigationDestination).label)
              .toList(),
          ['Home', 'Patients', 'Profile'],
        );

        for (final tab in ['Patients', 'Profile', 'Home']) {
          await tester.tap(
            find.descendant(
              of: find.byType(NavigationBar),
              matching: find.text(tab),
            ),
          );
          await tester.pumpAndSettle(const Duration(milliseconds: 150));
        }

        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'DoctorHomeTab greets Dr. by name, shows summary cards & booked appointments, removes clutter, and opens Treat Now clinical sheet',
    (tester) async {
      await _pumpWithSize(
        tester,
        DoctorHomeTab(
          onTabSelected: (_) {},
          initialLoadingForTesting: false,
          initialDoctorNameForTesting: 'Mehta',
          initialCountsForTesting: const {
            'todayAppointments': 5,
            'completed': 3,
            'followups': 2,
          },
          initialAppointmentsForTesting: const [
            {
              'id': 'appt-1',
              'patient_id': 'pat-101',
              'patient_name': 'Riya Kapoor',
              'clinic_id': 'clin-1',
              'clinic_name': 'City Care Clinic',
              'appointment_date': '2026-12-09',
              'appointment_time': '10:30 AM',
              'reason': 'Cold, Cough',
              'status': 'confirmed',
            },
          ],
        ),
        const Size(360, 800),
      );

      expect(find.text('Hello, Dr. Mehta'), findsOneWidget);
      expect(find.byKey(const Key('doctor_home_notifications_btn')), findsOneWidget);
      expect(find.byKey(const Key('doctor_home_profile_btn')), findsOneWidget);

      // Clutter completely removed
      expect(find.textContaining('Medicine Intelligence'), findsNothing);
      expect(find.textContaining("Today's highlight"), findsNothing);
      expect(find.textContaining('Amount Gained'), findsNothing);
      expect(find.textContaining('Revenue'), findsNothing);
      expect(find.text('Quick Access'), findsNothing);
      expect(find.text('Quick Actions'), findsNothing);

      // Summary counts
      expect(find.text("Today's Appointments"), findsOneWidget);
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('Follow-ups'), findsOneWidget);
      expect(find.text('5'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);

      // Booked appointment card with symptoms
      expect(find.text('Riya Kapoor'), findsOneWidget);
      expect(find.textContaining('Cold, Cough'), findsWidgets);

      // Tap patient name/card -> opens clinical sheet with booked reason & Treat Now
      await tester.tap(find.text('Riya Kapoor'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('clinical_sheet_reason_box')), findsOneWidget);
      expect(find.text('Booked Symptoms / Reason'), findsOneWidget);
      expect(find.byKey(const Key('treat_now_btn_pat-101')), findsOneWidget);
      expect(find.text('Treat Now'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PatientListScreen centralizes Queue, Search, New Consultation, Medical History, Prescriptions & + action menu with Treat Now',
    (tester) async {
      await _pumpWithSize(
        tester,
        const PatientListScreen(
          initialLoadingForTesting: false,
          initialQueueCountForTesting: 2,
          initialNextQueuePatientForTesting: {
            'token_no': 4,
            'patient_name': 'Riya Kapoor',
          },
          initialPatientsForTesting: [
            {
              'id': 'pat-101',
              'patient_id': 'pat-101',
              'full_name': 'Riya Kapoor',
              'phone': '+919876500001',
              'latest_reason': 'Cold, Cough',
              'latest_status': 'confirmed',
              'latest_appointment_date': '2026-12-09',
              'latest_appointment_time': '10:30 AM',
            },
            {
              'id': 'pat-102',
              'patient_id': 'pat-102',
              'full_name': 'Kabir Joshi',
              'phone': '+919876500002',
              'latest_reason': 'Follow-up BP',
              'latest_status': 'completed',
              'latest_appointment_date': '2026-12-08',
            },
          ],
        ),
        const Size(360, 800),
      );

      expect(find.byKey(const Key('patients_next_queue_card')), findsOneWidget);
      expect(find.text('Next Patient Queue'), findsOneWidget);
      expect(find.text('New Consultation'), findsOneWidget);
      expect(find.text('Medical History'), findsOneWidget);
      expect(find.text('Prescriptions'), findsOneWidget);
      expect(find.byKey(const Key('doctor_patient_search_field')), findsOneWidget);

      // Filter by Search
      await tester.enterText(
        find.byKey(const Key('doctor_patient_search_field')),
        'Riya',
      );
      await tester.pumpAndSettle();
      expect(find.text('Riya Kapoor'), findsOneWidget);
      expect(find.text('Kabir Joshi'), findsNothing);

      // Tap '+' menu on patient card
      await tester.tap(find.byKey(const Key('doctor_patient_plus_btn_pat-101')));
      await tester.pumpAndSettle();
      expect(find.text('Add Prescription'), findsOneWidget);
      expect(find.text('Add Info / Vitals'), findsOneWidget);
      expect(find.text('Schedule Follow-up'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Dismiss '+' sheet, tap patient row -> opens clinical sheet with Treat Now
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Riya Kapoor'));
      await tester.pumpAndSettle();

      expect(find.text('Cold, Cough'), findsOneWidget);
      expect(find.byKey(const Key('treat_now_btn_pat-101')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PatientDetailsScreen exposes + action menu and Treat Now with booked symptoms',
    (tester) async {
      await _pumpWithSize(
        tester,
        const PatientDetailsScreen(
          initialLoadingForTesting: false,
          initialPatientForTesting: {
            'id': 'pat-101',
            'patient_id': 'pat-101',
            'full_name': 'Riya Kapoor',
            'phone': '+919876500001',
            'reason': 'Fever, Sore throat',
          },
        ),
        const Size(360, 800),
      );

      expect(find.text('Riya Kapoor'), findsOneWidget);
      expect(find.text('Fever, Sore throat'), findsOneWidget);
      expect(find.byKey(const Key('patient_record_treat_now_btn')), findsOneWidget);
      expect(find.byKey(const Key('record_plus_btn')), findsOneWidget);

      await tester.tap(find.byKey(const Key('record_plus_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Add Prescription'), findsOneWidget);
      expect(find.text('Add Info / Vitals'), findsOneWidget);
      expect(find.text('Schedule Follow-up'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DoctorProfileScreen lets doctor configure Consultation Schedule days & time slots cleanly without highlights/revenue clutter',
    (tester) async {
      for (final size in const [Size(360, 800), Size(1280, 800)]) {
        await _pumpWithSize(
          tester,
          const DoctorProfileScreen(
            initialLoadingForTesting: false,
            initialProfileForTesting: {
              'full_name': 'Mehta',
              'specialization': 'General Physician',
              'qualification': 'MBBS, MD',
              'email': 'dr.mehta@careflow.test',
            },
          ),
          size,
        );

        expect(find.text('Dr. Mehta'), findsOneWidget);
        expect(find.byTooltip('Notifications'), findsOneWidget);
        expect(find.byTooltip('Profile Settings'), findsOneWidget);

        // No clutter
        expect(find.textContaining("Today's Highlight"), findsNothing);
        expect(find.textContaining('Amount Gained'), findsNothing);

        // Consultation Schedule & Availability editor
        expect(
          find.byKey(const Key('doctor_consultation_schedule_section')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('schedule_day_1')), findsOneWidget);
        expect(find.byKey(const Key('schedule_day_6')), findsOneWidget);
        expect(find.byKey(const Key('schedule_start_time_btn')), findsOneWidget);
        expect(find.byKey(const Key('schedule_end_time_btn')), findsOneWidget);
        expect(find.byKey(const Key('schedule_slot_15')), findsOneWidget);

        // Toggle Saturday on and select 15 min slot
        await tester.ensureVisible(find.byKey(const Key('schedule_day_6')));
        await tester.tap(find.byKey(const Key('schedule_day_6')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('schedule_slot_15')));
        await tester.tap(find.byKey(const Key('schedule_slot_15')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('save_doctor_schedule_btn')),
        );
        await tester.tap(find.byKey(const Key('save_doctor_schedule_btn')));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Consultation schedule'),
          findsWidgets,
        );
        expect(tester.takeException(), isNull);
      }
    },
  );
}
