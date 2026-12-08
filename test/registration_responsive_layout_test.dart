import 'package:careflow/screens/auth/clinic_registration_screen.dart';
import 'package:careflow/screens/auth/login_screen.dart';
import 'package:careflow/screens/auth/patient_registration_screen.dart';
import 'package:careflow/screens/auth/platform_admin_login_screen.dart';
import 'package:careflow/screens/auth/role_selection_screen.dart';
import 'package:careflow/screens/doctor/profile/doctor_profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Patient Registration Responsive Layout Tests', () {
    testWidgets('Renders simplified form + Use Current Location on 360x800 mobile without overflow', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: PatientRegistrationScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1. Account Details'), findsOneWidget);
      expect(find.text('2. Location (Optional)'), findsOneWidget);

      expect(find.byKey(const Key('patient_name_field')), findsOneWidget);
      expect(find.byKey(const Key('patient_email_field')), findsOneWidget);
      expect(find.byKey(const Key('patient_phone_field')), findsOneWidget);
      expect(find.byKey(const Key('patient_city_field')), findsOneWidget);
      expect(find.byKey(const Key('patient_password_field')), findsOneWidget);
      expect(find.byKey(const Key('patient_confirm_password_field')), findsOneWidget);
      expect(find.byKey(const Key('patient_use_location_button')), findsOneWidget);
      expect(find.text('Use Current Location'), findsOneWidget);
      expect(find.byKey(const Key('submit_patient_registration_button')), findsOneWidget);

      // Legacy bulky fields are removed
      expect(find.byKey(const Key('patient_dob_field')), findsNothing);
      expect(find.byKey(const Key('patient_pincode_field')), findsNothing);
    });

    testWidgets('Renders simplified form in row-wise arrangement on wide screens (800x1000)', (tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: PatientRegistrationScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Row 1: Full Name and Email Address are horizontally aligned
      final nameTop = tester.getTopLeft(find.byKey(const Key('patient_name_field'))).dy;
      final emailTop = tester.getTopLeft(find.byKey(const Key('patient_email_field'))).dy;
      expect((nameTop - emailTop).abs(), lessThan(4.0));

      // Row 2: Phone Number and City are horizontally aligned
      final phoneTop = tester.getTopLeft(find.byKey(const Key('patient_phone_field'))).dy;
      final cityTop = tester.getTopLeft(find.byKey(const Key('patient_city_field'))).dy;
      expect((phoneTop - cityTop).abs(), lessThan(4.0));

      // Row 3: Password and Confirm Password are horizontally aligned
      final pwdTop = tester.getTopLeft(find.byKey(const Key('patient_password_field'))).dy;
      final confirmTop = tester.getTopLeft(find.byKey(const Key('patient_confirm_password_field'))).dy;
      expect((pwdTop - confirmTop).abs(), lessThan(4.0));

      // Location capture box appears cleanly below Password row
      final locationTop = tester.getTopLeft(find.byKey(const Key('patient_use_location_button'))).dy;
      expect(locationTop, greaterThan(pwdTop));
    });
  });

  group('Clinic Registration Responsive Layout Tests', () {
    testWidgets('Renders structured clinic fields + Use Current Location on 360x800 mobile without overflow', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: ClinicRegistrationScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1. Clinic Details'), findsOneWidget);
      expect(find.text('2. Authorized Account Contact'), findsOneWidget);

      expect(find.byKey(const Key('clinic_name_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_type_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_license_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_hours_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_specialties_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_city_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_address_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_use_location_button')), findsOneWidget);
      expect(find.byKey(const Key('contact_name_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_email_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_phone_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_password_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_confirm_password_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_about_field')), findsOneWidget);

      expect(find.textContaining('PENDING status'), findsOneWidget);
      expect(find.byKey(const Key('submit_clinic_registration_button')), findsOneWidget);
    });

    testWidgets('Renders structured clinic fields in row-wise arrangement on wide screens (800x1100)', (tester) async {
      tester.view.physicalSize = const Size(800, 1100);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: ClinicRegistrationScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Row 1: Clinic Name and Clinic Type
      final clinicNameTop = tester.getTopLeft(find.byKey(const Key('clinic_name_field'))).dy;
      final clinicTypeTop = tester.getTopLeft(find.byKey(const Key('clinic_type_field'))).dy;
      expect((clinicNameTop - clinicTypeTop).abs(), lessThan(4.0));

      // Row 2: License Number and Operating Hours
      final licenseTop = tester.getTopLeft(find.byKey(const Key('clinic_license_field'))).dy;
      final hoursTop = tester.getTopLeft(find.byKey(const Key('clinic_hours_field'))).dy;
      expect((licenseTop - hoursTop).abs(), lessThan(4.0));

      // Row 3: Specialties and City
      final specsTop = tester.getTopLeft(find.byKey(const Key('clinic_specialties_field'))).dy;
      final cityTop = tester.getTopLeft(find.byKey(const Key('clinic_city_field'))).dy;
      expect((specsTop - cityTop).abs(), lessThan(4.0));

      // Row 4: Street Address below Row 3
      final addrTop = tester.getTopLeft(find.byKey(const Key('clinic_address_field'))).dy;
      expect(addrTop, greaterThan(cityTop));

      // Section 2 Contact Row: Contact Name and Clinic Email aligned
      final contactTop = tester.getTopLeft(find.byKey(const Key('contact_name_field'))).dy;
      final emailTop = tester.getTopLeft(find.byKey(const Key('clinic_email_field'))).dy;
      expect((contactTop - emailTop).abs(), lessThan(4.0));
    });
  });

  group('Auth & Doctor Profile Mobile/Web Viewport Checks', () {
    for (final size in [const Size(360, 800), const Size(1200, 900)]) {
      testWidgets('RoleSelectionScreen & LoginScreen render cleanly at ${size.width.toInt()}x${size.height.toInt()}', (tester) async {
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
