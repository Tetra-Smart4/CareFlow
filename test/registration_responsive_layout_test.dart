import 'package:careflow/screens/auth/clinic_registration_screen.dart';
import 'package:careflow/screens/auth/login_screen.dart';
import 'package:careflow/screens/auth/patient_registration_screen.dart';
import 'package:careflow/screens/auth/platform_admin_login_screen.dart';
import 'package:careflow/screens/auth/role_selection_screen.dart';
import 'package:careflow/screens/clinic/doctors/add_doctor_screen.dart';
import 'package:careflow/screens/doctor/profile/doctor_profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Centered Window Responsive Layout Tests (360x800 & 1280x800)', () {
    for (final size in [const Size(360, 800), const Size(1280, 800)]) {
      final label = '${size.width.toInt()}x${size.height.toInt()}';

      testWidgets('PatientRegistrationScreen renders clean centered card at $label', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(const MaterialApp(home: PatientRegistrationScreen()));
        await tester.pumpAndSettle();

        expect(find.text('Create Patient Account'), findsWidgets);
        expect(find.byKey(const Key('patient_name_field')), findsOneWidget);
        expect(find.byKey(const Key('patient_email_field')), findsOneWidget);
        expect(find.byKey(const Key('patient_phone_field')), findsOneWidget);
        expect(find.byKey(const Key('patient_city_field')), findsOneWidget);
        expect(find.byKey(const Key('patient_use_location_button')), findsOneWidget);
        expect(find.byKey(const Key('patient_password_field')), findsOneWidget);
        expect(find.byKey(const Key('patient_confirm_password_field')), findsOneWidget);
        expect(find.byKey(const Key('submit_patient_registration_button')), findsOneWidget);

        if (size.width >= 1000) {
          final cardRect = tester.getRect(find.byType(Card).first);
          expect(cardRect.width, lessThanOrEqualTo(460.0));
        }
      });

      testWidgets('ClinicRegistrationScreen renders clean centered card at $label', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(const MaterialApp(home: ClinicRegistrationScreen()));
        await tester.pumpAndSettle();

        expect(find.text('Register Your Clinic'), findsOneWidget);
        expect(find.byKey(const Key('clinic_name_field')), findsOneWidget);
        expect(find.byKey(const Key('contact_name_field')), findsOneWidget);
        expect(find.byKey(const Key('clinic_email_field')), findsOneWidget);
        expect(find.byKey(const Key('clinic_phone_field')), findsOneWidget);
        expect(find.byKey(const Key('clinic_license_field')), findsOneWidget);
        expect(find.byKey(const Key('clinic_specialties_field')), findsOneWidget);
        expect(find.byKey(const Key('clinic_city_field')), findsOneWidget);
        expect(find.byKey(const Key('clinic_use_location_button')), findsOneWidget);
        expect(find.byKey(const Key('clinic_password_field')), findsOneWidget);
        expect(find.byKey(const Key('clinic_confirm_password_field')), findsOneWidget);
        expect(find.byKey(const Key('submit_clinic_registration_button')), findsOneWidget);

        if (size.width >= 1000) {
          final cardRect = tester.getRect(find.byType(Card).first);
          expect(cardRect.width, lessThanOrEqualTo(460.0));
        }
      });

      testWidgets('AddDoctorScreen renders clean centered card at $label', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          const MaterialApp(home: AddDoctorScreen(isClinicApprovedForTesting: true)),
        );
        await tester.pumpAndSettle();

        expect(find.text('Add Doctor'), findsOneWidget);
        expect(find.byKey(const Key('doctor_name_field')), findsOneWidget);
        expect(find.byKey(const Key('doctor_specialization_field')), findsOneWidget);
        expect(find.byKey(const Key('doctor_email_field')), findsOneWidget);
        expect(find.byKey(const Key('doctor_phone_field')), findsOneWidget);
        expect(find.byKey(const Key('doctor_password_field')), findsOneWidget);
        expect(find.byKey(const Key('create_doctor_submit_button')), findsOneWidget);

        if (size.width >= 1000) {
          final cardRect = tester.getRect(find.byType(Card).first);
          expect(cardRect.width, lessThanOrEqualTo(460.0));
        }
      });

      testWidgets('RoleSelection, Login & PlatformAdminLogin render cleanly at $label', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(const MaterialApp(home: RoleSelectionScreen()));
        await tester.pumpAndSettle();
        expect(find.text('Welcome to CareFlow'), findsOneWidget);
        expect(find.text('Register as Patient'), findsOneWidget);
        expect(find.text('Register as Clinic'), findsOneWidget);

        await tester.pumpWidget(const MaterialApp(home: LoginScreen()));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('email_field')), findsOneWidget);
        expect(find.byKey(const Key('password_field')), findsOneWidget);
        expect(find.byKey(const Key('submit_login_button')), findsOneWidget);

        await tester.pumpWidget(const MaterialApp(home: PlatformAdminLoginScreen()));
        await tester.pumpAndSettle();
        expect(find.text('CareFlow Platform Control'), findsOneWidget);
      });
    }

    testWidgets('DoctorProfileScreen opens Change Password dialog with matching validation', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(const MaterialApp(home: DoctorProfileScreen()));
      await tester.pumpAndSettle();

      final tile = find.byKey(const Key('doctor_change_password_tile'));
      await tester.scrollUntilVisible(tile, 200);
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('doctor_new_password_field')), findsOneWidget);
      expect(find.byKey(const Key('doctor_confirm_password_field')), findsOneWidget);
      expect(find.byKey(const Key('doctor_submit_password_button')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('doctor_new_password_field')), 'Secret123');
      await tester.enterText(find.byKey(const Key('doctor_confirm_password_field')), 'Mismatch99');
      await tester.tap(find.byKey(const Key('doctor_submit_password_button')));
      await tester.pumpAndSettle();

      expect(find.text('Passwords do not match.'), findsOneWidget);
    });
  });
}
