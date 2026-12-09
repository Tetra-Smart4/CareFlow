import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:careflow/screens/clinic/calendar/clinic_calendar_screen.dart';
import 'package:careflow/screens/clinic/dashboard/admin_dashboard.dart';
import 'package:careflow/screens/clinic/inventory/inventory_screen.dart';
import 'package:careflow/screens/clinic/more/more_menu_screen.dart';
import 'package:careflow/screens/clinic/patients/patient_management_screen.dart';
import 'package:careflow/screens/clinic/profile/admin_profile_screen.dart';
import 'package:careflow/screens/clinic/queue/clinic_queue_screen.dart';
import 'package:careflow/screens/clinic/queue/qr_checkin_tab_screen.dart';
import 'package:careflow/screens/clinic/settings/clinic_settings_screen.dart';
import 'package:careflow/screens/patient/prescriptions/prescription_details_screen.dart';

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
      home: child,
    ),
  );
  await tester.pumpAndSettle(const Duration(milliseconds: 200));
}

void main() {
  testWidgets(
    'AdminDashboard shows exact 5-tab bar (Home, QR, Queue, Patients, More) without Appointments tab across mobile and desktop viewports',
    (tester) async {
      for (final size in const [Size(360, 800), Size(1280, 800)]) {
        await _pumpWithSize(tester, const AdminDashboard(), size);

        final navBar = tester.widget<NavigationBar>(
          find.byType(NavigationBar),
        );
        expect(navBar.destinations.length, 5);
        expect(
          navBar.destinations
              .map((d) => (d as NavigationDestination).label)
              .toList(),
          ['Home', 'QR', 'Queue', 'Patients', 'More'],
        );

        // Standalone Appointments tab removed from bottom bar.
        expect(
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.text('Appointments'),
          ),
          findsNothing,
        );

        // Switch across all 5 tabs cleanly with zero overflow/errors.
        for (final label in ['QR', 'Queue', 'Patients', 'More', 'Home']) {
          await tester.tap(
            find.descendant(
              of: find.byType(NavigationBar),
              matching: find.text(label),
            ),
          );
          await tester.pumpAndSettle(const Duration(milliseconds: 150));
        }

        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'AdminHomeTab renders clinic greeting, bell, Scan Patient QR + Manual Entry, Today Overview chart, and no clutter cards',
    (tester) async {
      await _pumpWithSize(
        tester,
        AdminHomeTab(
          onTabSelected: (_) {},
          initialLoadingForTesting: false,
          initialClinicNameForTesting: 'Get Your Clinic',
          initialStatsForTesting: const {
            'todayScheduled': 10,
            'todayPending': 4,
            'todayCompleted': 6,
          },
        ),
        const Size(360, 800),
      );

      expect(find.text('Get Your Clinic'), findsOneWidget);
      expect(find.byTooltip('Notifications'), findsOneWidget);
      expect(find.text('Scan Patient QR'), findsOneWidget);
      expect(find.text('Manual Entry'), findsOneWidget);

      expect(find.text("Today's Overview"), findsOneWidget);
      expect(find.text('60% Completed'), findsOneWidget);
      expect(find.text("Today's Scheduled"), findsWidgets);
      expect(find.text('Pending'), findsWidgets);
      expect(find.text('Completed'), findsWidgets);
      expect(find.text('10'), findsWidgets);
      expect(find.text('4'), findsWidgets);
      expect(find.text('6'), findsWidgets);

      // Verify removed clutter cards are absent.
      expect(find.textContaining('Medicine Intelligence'), findsNothing);
      expect(find.text('Quick Actions'), findsNothing);
      expect(find.textContaining("Today's Work"), findsNothing);
      expect(find.text('Cancelled'), findsNothing);

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ClinicQrCheckInScreen shows QR scanner entry and Manual Entry input for phone, ID, or name',
    (tester) async {
      await _pumpWithSize(
        tester,
        const ClinicQrCheckInScreen(),
        const Size(360, 800),
      );

      expect(find.text('QR & Manual Check-In'), findsOneWidget);
      expect(find.text('Fast QR Scanner'), findsOneWidget);
      expect(find.text('Scan Patient QR'), findsOneWidget);
      expect(find.textContaining('Manual'), findsWidgets);
      expect(find.byType(TextField), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ClinicQueueScreen center tab displays Waiting, In Consultation, and Completed patients',
    (tester) async {
      await _pumpWithSize(
        tester,
        ClinicQueueScreen(
          initialLoadingForTesting: false,
          initialNowServingForTesting: 2,
          initialCurrentTokenForTesting: 3,
          initialQueueForTesting: const [
            {
              'id': 'q-1',
              'token_no': 1,
              'status': 'COMPLETED',
              'patient_name': 'Aarav Sharma',
              'doctor_name': 'Dr. Mehta',
            },
            {
              'id': 'q-2',
              'token_no': 2,
              'status': 'IN_CONSULTATION',
              'patient_name': 'Priya Nair',
              'doctor_name': 'Dr. Mehta',
            },
            {
              'id': 'q-3',
              'token_no': 3,
              'status': 'WAITING',
              'patient_name': 'Rohan Verma',
              'doctor_name': 'Dr. Kapoor',
            },
          ],
        ),
        const Size(360, 800),
      );

      expect(find.text('Aarav Sharma'), findsOneWidget);
      expect(find.text('Priya Nair'), findsOneWidget);
      expect(find.text('Rohan Verma'), findsOneWidget);
      expect(find.textContaining('Waiting'), findsWidgets);
      expect(find.textContaining('In Consultation'), findsWidgets);
      expect(find.textContaining('Completed'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PatientManagementScreen shows visited status and + menu on card & detail sheet',
    (tester) async {
      await _pumpWithSize(
        tester,
        const PatientManagementScreen(
          initialLoadingForTesting: false,
          initialPatientsForTesting: [
            {
              'id': 'pat-1',
              'patient_id': 'pat-1',
              'full_name': 'Ananya Rao',
              'phone': '+919876543210',
              'email': 'ananya@example.com',
              'latest_status': 'COMPLETED',
              'appointment_count': 2,
              'last_visit_date': '2026-12-09',
            },
          ],
        ),
        const Size(360, 800),
      );

      expect(find.text('Clinic Patient Directory'), findsOneWidget);
      expect(find.text('Ananya Rao'), findsOneWidget);
      expect(find.text('Completed'), findsWidgets);

      final cardPlusBtn = find.byKey(const Key('patient_plus_btn_pat-1'));
      expect(cardPlusBtn, findsOneWidget);
      await tester.tap(cardPlusBtn);
      await tester.pumpAndSettle();

      expect(find.text('Add Report'), findsOneWidget);
      expect(find.text('Add Prescription'), findsOneWidget);
      expect(find.text('Add Patient Info / Notes'), findsOneWidget);

      // Dismiss action menu and open patient detail sheet to verify its + button.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Ananya Rao'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('detail_sheet_plus_btn_pat-1')), findsOneWidget);
      expect(find.text('Open Full Clinical Record'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'MoreMenuScreen organizes Catalog & Inventory, Doctor & Schedule Management, and Admin & Settings',
    (tester) async {
      await _pumpWithSize(
        tester,
        const MoreMenuScreen(),
        const Size(360, 800),
      );

      expect(find.text('MEDICINE & INVENTORY CATALOG'), findsOneWidget);
      expect(find.text('Catalog & Inventory'), findsOneWidget);
      expect(find.text('Clinic Inventory'), findsOneWidget);
      expect(find.text('Medicine Catalog'), findsOneWidget);
      expect(find.text('Regular Alerts'), findsOneWidget);
      expect(find.text('Supplier Info'), findsOneWidget);

      expect(find.text('DOCTOR & SCHEDULE MANAGEMENT'), findsOneWidget);
      expect(find.text('Add Doctor'), findsOneWidget);
      expect(find.text('Doctor Availability'), findsOneWidget);
      expect(find.text("Today's Calendar & Appointments"), findsOneWidget);
      expect(find.text('Follow-ups'), findsOneWidget);
      expect(find.text('Bills / Billing'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Clinic Information'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('ADMIN & SETTINGS'), findsOneWidget);
      expect(find.text('Analytics'), findsOneWidget);
      expect(find.text('Reports'), findsOneWidget);
      expect(find.text('Notifications'), findsOneWidget);
      expect(find.text('User Management'), findsOneWidget);
      expect(find.text('Clinic Settings'), findsOneWidget);
      expect(find.text('Clinic Information'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'InventoryScreen unifies Clinic Inventory, Medicine Catalog, Alerts, and Supplier Info',
    (tester) async {
      await _pumpWithSize(
        tester,
        const InventoryScreen(initialLoadingForTesting: false),
        const Size(1280, 800),
      );

      expect(find.text('Catalog & Inventory'), findsOneWidget);
      expect(find.text('Clinic Inventory'), findsOneWidget);
      expect(find.text('Medicine Catalog'), findsOneWidget);
      expect(find.text('Regular Alerts'), findsOneWidget);
      expect(find.text('Supplier Info'), findsOneWidget);

      await tester.tap(find.text('Medicine Catalog'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsWidgets);

      await tester.tap(find.text('Supplier Info'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ClinicCalendarScreen, ClinicSettingsScreen, AdminProfileScreen, and PrescriptionDetailsScreen render cleanly',
    (tester) async {
      await _pumpWithSize(
        tester,
        const ClinicCalendarScreen(),
        const Size(360, 800),
      );
      expect(find.text("Today's Calendar & Appointments"), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Upcoming'), findsOneWidget);
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('Cancelled'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _pumpWithSize(
        tester,
        const ClinicSettingsScreen(initialLoadingForTesting: false),
        const Size(360, 800),
      );
      expect(find.text('Clinic Settings'), findsOneWidget);
      expect(find.text('Clinic Services'), findsOneWidget);
      expect(find.text('Working Hours'), findsOneWidget);
      expect(find.text('Appointment Rules'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _pumpWithSize(
        tester,
        const AdminProfileScreen(
          initialLoadingForTesting: false,
          initialClinicForTesting: {
            'id': 'c-1',
            'clinic_id': 'CF-101',
            'name': 'Get Your Clinic',
            'contact_person': 'Dr. Patel',
            'phone': '+919999988888',
            'email': 'clinic@example.com',
            'clinic_type': 'Multi-Specialty Clinic',
            'registration_number': 'REG-2026',
            'city': 'Bengaluru',
            'status': 'approved',
          },
        ),
        const Size(360, 800),
      );
      expect(find.text('Clinic Information'), findsOneWidget);
      expect(find.text('Get Your Clinic'), findsOneWidget);
      expect(find.text('Clinic ID: CF-101'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _pumpWithSize(
        tester,
        const PrescriptionDetailsScreen(
          prescription: {
            'id': 'rx-1',
            'medicine_name': 'Amoxicillin 500mg',
            'dosage': '1 capsule',
            'frequency': 'Twice daily',
            'duration': '5 days',
            'instructions': 'Take after meals',
            'status': 'ACTIVE',
          },
        ),
        const Size(360, 800),
      );
      expect(find.text('Amoxicillin 500mg'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}
