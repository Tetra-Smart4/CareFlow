import 'package:careflow/core/routing/app_router.dart';
import 'package:careflow/screens/admin/platform/platform_admin_dashboard.dart';
import 'package:careflow/screens/auth/login_screen.dart';
import 'package:careflow/screens/auth/platform_admin_login_screen.dart';
import 'package:careflow/screens/auth/role_selection_screen.dart';
import 'package:careflow/screens/patient/dashboard/patient_dashboard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Platform Control Panel & Role Separation Tests', () {
    testWidgets('PlatformAdminDashboard displays live Control Panel tabs & counters', (tester) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: PlatformAdminDashboard(skipInitialLoadForTesting: true),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Platform Control Panel'), findsOneWidget);
      expect(find.text('Overview'), findsOneWidget);
      expect(find.text('Approvals'), findsOneWidget);
      expect(find.text('Clinics'), findsOneWidget);
      expect(find.text('Doctors'), findsOneWidget);
      expect(find.text('Patients'), findsOneWidget);

      expect(find.text('Pending Approvals'), findsOneWidget);
      expect(find.text('Approved Clinics'), findsOneWidget);
      expect(find.text('Approved Doctors'), findsOneWidget);
      expect(find.text('Registered Patients'), findsOneWidget);
    });

    testWidgets('Doctor login hides self-registration and explains clinic onboarding', (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: LoginScreen(initialRole: LoginRole.doctor),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Login as Doctor'), findsOneWidget);
      expect(find.text('Register as Patient'), findsNothing);
      expect(find.text('Register as Clinic'), findsNothing);
      expect(find.textContaining('Doctor accounts are created by your Clinic'), findsOneWidget);
    });

    testWidgets('Clinic login links strictly to Register as Clinic', (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: LoginScreen(initialRole: LoginRole.clinic),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Login as Clinic'), findsOneWidget);
      expect(find.text('Register as Clinic'), findsOneWidget);
    });

    testWidgets('PatientDashboard renders personalized greeting, minimal quick actions, and sections', (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: PatientDashboard(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Welcome back,'), findsOneWidget);
      expect(find.text('Book Doctor'), findsOneWidget);
      expect(find.text('Ask CareFlow AI'), findsOneWidget);
      expect(find.text('Upload Report'), findsOneWidget);
      expect(find.text('Current Care Status & Health Overview'), findsOneWidget);
      expect(find.text('Medications'), findsOneWidget);
      expect(find.text('Emergency Contacts'), findsOneWidget);
    });

    testWidgets('Public RoleSelectionScreen hides all Platform Admin entry points', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: RoleSelectionScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Platform Admin'), findsNothing);
      expect(find.textContaining('Control Panel'), findsNothing);
      expect(find.text('Patient'), findsOneWidget);
      expect(find.text('Doctor'), findsOneWidget);
      expect(find.text('Clinic'), findsOneWidget);
    });

    testWidgets('PlatformAdminLoginScreen renders restricted administrator portal without registration links', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: PlatformAdminLoginScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('CareFlow Platform Control'), findsOneWidget);
      expect(find.text('Sign In to Control Panel'), findsOneWidget);
      expect(find.text('Register as Patient'), findsNothing);
      expect(find.text('Register as Clinic'), findsNothing);
    });

    testWidgets('Direct navigation to /admin/platform without platform_admin session is blocked and redirected', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          initialRoute: '/admin/platform',
          routes: AppRouter.routes,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PlatformAdminDashboard), findsNothing);
      expect(find.byType(RoleSelectionScreen), findsOneWidget);
    });

    for (final size in [const Size(360, 800), const Size(1280, 800)]) {
      testWidgets('PlatformAdminDashboard shows Pending Clinic banner, full clinic details, Accept & Reject at ${size.width.toInt()}x${size.height.toInt()}', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          const MaterialApp(
            home: PlatformAdminDashboard(
              skipInitialLoadForTesting: true,
              initialPendingClinicsForTesting: [
                {
                  'id': 'clinic-1',
                  'name': 'Apollo Care Clinic',
                  'contact_person': 'Dr. Priya Nair',
                  'email': 'contact@apollocare.in',
                  'phone': '98480 12345',
                  'registration_number': 'TS-MED-2026-1042',
                  'specialties': 'General Physician, Pediatrics',
                  'city': 'Banjara Hills, Hyderabad',
                  'latitude': 17.4156,
                  'longitude': 78.4347,
                  'status': 'pending',
                  'is_approved': false,
                },
              ],
              initialNotificationsForTesting: [
                {
                  'id': 'notif-1',
                  'title': 'New Clinic Registration Request',
                  'body': 'Apollo Care Clinic (Banjara Hills, Hyderabad) registered and awaits your approval.',
                  'type': 'clinic_registration',
                  'reference_id': 'clinic-1',
                  'is_read': false,
                },
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Pending Clinic Requests (1)'), findsOneWidget);
        final acceptFinder = find.byKey(const Key('accept_clinic_clinic-1'));
        await tester.scrollUntilVisible(
          acceptFinder,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Apollo Care Clinic'), findsWidgets);
        expect(find.textContaining('Dr. Priya Nair'), findsOneWidget);
        expect(find.textContaining('TS-MED-2026-1042'), findsOneWidget);
        expect(find.textContaining('General Physician, Pediatrics'), findsOneWidget);
        expect(find.textContaining('City / Location: Banjara Hills, Hyderabad'), findsOneWidget);
        expect(acceptFinder, findsOneWidget);
        expect(find.byKey(const Key('reject_clinic_clinic-1')), findsOneWidget);
      });
    }
  });
}
