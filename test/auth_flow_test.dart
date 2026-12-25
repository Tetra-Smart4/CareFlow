import 'package:careflow/models/emergency_contact.dart';
import 'package:careflow/repositories/auth_repository.dart';
import 'package:careflow/screens/auth/clinic_registration_screen.dart';
import 'package:careflow/screens/auth/login_screen.dart';
import 'package:careflow/screens/auth/patient_registration_screen.dart';
import 'package:careflow/screens/auth/register_screen.dart';
import 'package:careflow/screens/auth/role_selection_screen.dart';
import 'package:careflow/screens/patient/emergency/emergency_contact_screen.dart';
import 'package:careflow/services/auth_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('Auth Normalization & Error Messaging', () {
    test('normalizeEmail trims whitespace and converts to lowercase consistently', () {
      expect(
        AuthService.normalizeEmail('  Doctor.Test@CareFlow.IN  '),
        'doctor.test@careflow.in',
      );
      expect(
        AuthRepository.normalizeEmail('  CLINIC.ADMIN@Hospital.ORG\n'),
        'clinic.admin@hospital.org',
      );
    });

    test('friendlyAuthError clarifies email confirmation and invalid credentials clearly', () {
      final unconfirmed = AuthService.friendlyAuthError(
        const AuthException('Email not confirmed'),
      );
      expect(unconfirmed.toLowerCase(), contains('not confirmed'));

      final invalid = AuthService.friendlyAuthError(
        const AuthException('Invalid login credentials'),
      );
      expect(invalid.toLowerCase(), contains('invalid email/phone number or password'));
      expect(invalid.toLowerCase(), contains('invalid login credentials'));
    });

    test('AuthResult tracks requiresEmailConfirmation clearly', () {
      const pendingConfirm = AuthResult(
        success: true,
        destinationRoute: '/auth/patient-login',
        requiresEmailConfirmation: true,
      );
      expect(pendingConfirm.requiresEmailConfirmation, isTrue);

      const signedIn = AuthResult(
        success: true,
        destinationRoute: '/patient/dashboard',
      );
      expect(signedIn.requiresEmailConfirmation, isFalse);
    });
  });

  group('Public Auth & Role Entry Screen', () {
    testWidgets('Displays role options and exactly 2 public registration buttons', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: RoleSelectionScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Welcome to CareFlow'), findsOneWidget);
      expect(find.text('Patient'), findsOneWidget);
      expect(find.text('Doctor'), findsOneWidget);
      expect(find.text('Clinic'), findsOneWidget);

      expect(find.text('New to CareFlow?'), findsOneWidget);
      expect(find.text('Register as Patient'), findsOneWidget);
      expect(find.text('Register as Clinic'), findsOneWidget);

      expect(find.text('Register as Doctor'), findsNothing);
      expect(find.text('Register as Admin'), findsNothing);
      expect(find.text('Platform Admin'), findsNothing);
    });
  });

  group('Login Screen Validation & Fields', () {
    testWidgets('Has role tabs, email, password, hints, show password toggle, forgot password', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: LoginScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('email_field')), findsOneWidget);
      expect(find.byKey(const Key('password_field')), findsOneWidget);
      expect(find.byKey(const Key('submit_login_button')), findsOneWidget);
      expect(find.text('Email or Phone number'), findsOneWidget);
      expect(find.text('e.g., 98765 43210 or aarav@gmail.com'), findsOneWidget);
      expect(find.text('e.g., Min. 6 characters'), findsOneWidget);
      expect(find.text('Forgot password?'), findsOneWidget);
      expect(find.text('Patient'), findsOneWidget);
      expect(find.text('Doctor'), findsOneWidget);
      expect(find.text('Clinic'), findsOneWidget);
    });

    testWidgets('Shows validation errors on empty submission', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: LoginScreen(),
        ),
      );
      await tester.pumpAndSettle();

      final submitBtn = find.byKey(const Key('submit_login_button'));
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      expect(find.text('Please enter your email or phone number'), findsOneWidget);
      expect(find.text('Please enter your password'), findsOneWidget);
    });
  });

  group('Simplified Patient Registration Form', () {
    testWidgets('Collects ONLY essential fields + Use Current Location and excludes clutter', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: PatientRegistrationScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Create Patient Account'), findsWidgets);
      expect(find.byKey(const Key('patient_name_field')), findsOneWidget);
      expect(find.byKey(const Key('patient_email_field')), findsOneWidget);
      expect(find.byKey(const Key('patient_phone_field')), findsOneWidget);
      expect(find.byKey(const Key('patient_city_field')), findsOneWidget);
      expect(find.byKey(const Key('patient_password_field')), findsOneWidget);
      expect(find.byKey(const Key('patient_confirm_password_field')), findsOneWidget);
      expect(find.byKey(const Key('patient_use_location_button')), findsOneWidget);

      expect(find.text('e.g., Aarav Sharma'), findsOneWidget);
      expect(find.text('e.g., aarav.sharma@gmail.com'), findsOneWidget);
      expect(find.text('e.g., 98765 43210'), findsOneWidget);
      expect(find.text('e.g., Hyderabad'), findsOneWidget);
      expect(find.text('e.g., Min. 6 characters'), findsOneWidget);
      expect(find.text('e.g., Re-enter password'), findsOneWidget);

      expect(find.text('Medical History'), findsNothing);
      expect(find.byKey(const Key('patient_dob_field')), findsNothing);
      expect(find.byKey(const Key('patient_pincode_field')), findsNothing);
    });

    testWidgets('RegisterScreen delegates cleanly to PatientRegistrationScreen', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: RegisterScreen()));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('patient_name_field')), findsOneWidget);
      expect(find.byKey(const Key('patient_use_location_button')), findsOneWidget);
    });
  });

  group('Simplified Clinic Registration Form', () {
    testWidgets('Collects 9 simple clinic fields, hints, location & pending notice', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: ClinicRegistrationScreen(),
        ),
      );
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

      expect(find.text('e.g., Apollo Care Clinic'), findsOneWidget);
      expect(find.text('e.g., Dr. Priya Nair'), findsOneWidget);
      expect(find.text('e.g., contact@apollocare.in'), findsOneWidget);
      expect(find.text('e.g., 98480 12345'), findsOneWidget);
      expect(find.text('e.g., TS-MED-2026-1042'), findsOneWidget);
      expect(find.text('e.g., General Physician, Pediatrics'), findsOneWidget);
      expect(find.text('e.g., Banjara Hills, Hyderabad'), findsOneWidget);

      // Extra unnecessary fields removed
      expect(find.byKey(const Key('clinic_about_field')), findsNothing);
      expect(find.byKey(const Key('clinic_hours_field')), findsNothing);
      expect(find.byKey(const Key('clinic_type_field')), findsNothing);

      expect(find.textContaining('PENDING'), findsOneWidget);
    });
  });

  group('Emergency Contacts Model & Screen', () {
    test('EmergencyContact model serializes and deserializes properly', () {
      final model = EmergencyContact(
        id: 'ec-123',
        patientId: 'patient-456',
        name: 'Jane Doe',
        phone: '+91 9876543210',
        relationship: 'Spouse',
      );

      final json = model.toJson();
      expect(json['name'], 'Jane Doe');
      expect(json['phone'], '+91 9876543210');
      expect(json['relationship'], 'Spouse');
      expect(json['patient_id'], 'patient-456');

      final fromJson = EmergencyContact.fromJson({
        'id': 'ec-123',
        'patient_id': 'patient-456',
        'name': 'Jane Doe',
        'phone': '+91 9876543210',
        'relationship': 'Spouse',
      });
      expect(fromJson.name, 'Jane Doe');
      expect(fromJson.relationship, 'Spouse');
    });

    testWidgets('Emergency Contact Screen displays empty network info and Add Contact action', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: EmergencyContactScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Emergency Contacts'), findsOneWidget);
      expect(find.text('No Emergency Contacts'), findsOneWidget);
      expect(find.text('Add Contact'), findsOneWidget);
    });
  });
}
