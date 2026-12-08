import 'package:careflow/models/emergency_contact.dart';
import 'package:careflow/repositories/auth_repository.dart';
import 'package:careflow/screens/auth/clinic_registration_screen.dart';
import 'package:careflow/screens/auth/login_screen.dart';
import 'package:careflow/screens/auth/patient_registration_screen.dart';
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
      expect(invalid.toLowerCase(), contains('invalid email or password'));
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

      // Must NOT show unauthorized public registration options
      expect(find.text('Register as Doctor'), findsNothing);
      expect(find.text('Register as Admin'), findsNothing);
      expect(find.text('Platform Admin'), findsNothing);
    });
  });

  group('Login Screen Validation & Fields', () {
    testWidgets('Has role tabs, email, password, show password toggle, forgot password', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: LoginScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('email_field')), findsOneWidget);
      expect(find.byKey(const Key('password_field')), findsOneWidget);
      expect(find.byKey(const Key('submit_login_button')), findsOneWidget);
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

      expect(find.text('Please enter your email'), findsOneWidget);
      expect(find.text('Please enter your password'), findsOneWidget);
    });
  });

  group('Simplified Patient Registration Form', () {
    testWidgets('Collects minimal fields + Use Current Location and excludes medical questions', (tester) async {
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

      expect(find.text('Emergency Contact Name'), findsNothing);
      expect(find.text('Medical History'), findsNothing);
      expect(find.text('Diagnosis'), findsNothing);
      expect(find.text('Prescription'), findsNothing);
    });
  });

  group('Clinic Registration Form', () {
    testWidgets('Collects clinic license, hours, specialties, contact person, location & pending notice', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: ClinicRegistrationScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1. Clinic Details'), findsOneWidget);
      expect(find.byKey(const Key('clinic_name_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_type_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_license_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_hours_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_specialties_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_city_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_address_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_use_location_button')), findsOneWidget);

      expect(find.text('2. Authorized Account Contact'), findsOneWidget);
      expect(find.byKey(const Key('contact_name_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_email_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_phone_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_about_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_password_field')), findsOneWidget);
      expect(find.byKey(const Key('clinic_confirm_password_field')), findsOneWidget);

      expect(find.textContaining('PENDING status'), findsOneWidget);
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
