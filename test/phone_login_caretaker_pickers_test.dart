import 'package:careflow/core/utils/phone_utils.dart';
import 'package:careflow/screens/auth/forgot_password_screen.dart';
import 'package:careflow/screens/auth/login_screen.dart';
import 'package:careflow/screens/auth/patient_registration_screen.dart';
import 'package:careflow/screens/doctor/consultation/prescription_screen.dart';
import 'package:careflow/screens/patient/emergency/emergency_contact_screen.dart';
import 'package:careflow/screens/patient/medications/medication_reminder_screen.dart';
import 'package:careflow/screens/patient/notifications/patient_notifications_screen.dart';
import 'package:careflow/services/auth_service.dart';
import 'package:careflow/widgets/medication/caretaker_missed_dose_alert_card.dart';
import 'package:careflow/widgets/medication/simple_medication_pickers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _setPhoneSize(WidgetTester tester, [Size size = const Size(360, 800)]) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  group('1. Phone Normalization (Indian +91 & International)', () {
    test('normalizes Indian mobile variants to +919876543210', () {
      expect(PhoneUtils.normalizePhoneIn('9876543210'), '+919876543210');
      expect(PhoneUtils.normalizePhoneIn('09876543210'), '+919876543210');
      expect(PhoneUtils.normalizePhoneIn('919876543210'), '+919876543210');
      expect(PhoneUtils.normalizePhoneIn('+91 98765 43210'), '+919876543210');
      expect(PhoneUtils.normalizePhoneIn('0091-98765-43210'), '+919876543210');
      expect(PhoneUtils.normalizePhoneIn('+91 (987) 654-3210'), '+919876543210');
    });

    test('preserves other country codes with leading + and rejects garbage', () {
      expect(PhoneUtils.normalizePhoneIn('+1 (415) 555-2671'), '+14155552671');
      expect(PhoneUtils.normalizePhoneIn('+44 7911 123456'), '+447911123456');
      expect(PhoneUtils.normalizePhoneIn('12345'), isNull);
      expect(PhoneUtils.normalizePhoneIn('abc@test.com'), isNull);
      expect(PhoneUtils.normalizePhoneIn(''), isNull);
    });

    test('looksLikePhone vs looksLikeEmail classification & display formatting', () {
      expect(PhoneUtils.looksLikePhone('9876543210'), isTrue);
      expect(PhoneUtils.looksLikePhone('+91 98765 43210'), isTrue);
      expect(PhoneUtils.looksLikePhone('aarav@gmail.com'), isFalse);
      expect(PhoneUtils.looksLikeEmail('aarav@gmail.com'), isTrue);
      expect(PhoneUtils.looksLikeEmail('9876543210'), isFalse);
      expect(PhoneUtils.formatPhoneDisplay('+919876543210'), '+91 98765 43210');
    });

    test('relationship copy reads naturally, never misgenders, omits drug names', () {
      final sonCopy = PhoneUtils.formatMissedDoseRelationshipCopy(
        patientName: 'Venkat Rao',
        patientRelationLabel: 'Son',
        scheduledTimeLabel: '09:00 PM',
      );
      expect(sonCopy, 'Your son Venkat missed a daily dose (09:00 PM).');

      final neutralCopy = PhoneUtils.formatMissedDoseRelationshipCopy(
        patientName: 'Ananya Sharma',
        patientRelationLabel: null,
        scheduledTimeLabel: '08:30 AM',
      );
      expect(neutralCopy, 'Ananya missed a daily dose (08:30 AM).');
    });
  });

  group('2. Instagram-Style Email OR Phone Login & Registration UI (360x800)', () {
    testWidgets('LoginScreen accepts phone number and dispatches normalized +91 phone', (tester) async {
      await _setPhoneSize(tester);
      String? capturedIdentifier;
      String? capturedPassword;

      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(
            onLoginForTesting: ({
              required String identifier,
              required String password,
              String? expectedRole,
            }) async {
              capturedIdentifier = identifier;
              capturedPassword = password;
              return const AuthResult(
                success: true,
                destinationRoute: '/patient/dashboard',
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('email_field')), '98765 43210');
      await tester.pumpAndSettle();
      expect(find.text('+91'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('password_field')), 'Secret123');
      final submitBtn = find.byKey(const Key('submit_login_button'));
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      expect(capturedIdentifier, '+919876543210');
      expect(capturedPassword, 'Secret123');
      expect(tester.takeException(), isNull);
    });

    testWidgets('LoginScreen also accepts email and surfaces generic 401 error cleanly', (tester) async {
      await _setPhoneSize(tester);
      String? capturedIdentifier;

      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(
            onLoginForTesting: ({
              required String identifier,
              required String password,
              String? expectedRole,
            }) async {
              capturedIdentifier = identifier;
              return const AuthResult(
                success: false,
                error: AuthService.genericInvalidCredentialsMessage,
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('email_field')), '  AARAV@Example.com ');
      await tester.enterText(find.byKey(const Key('password_field')), 'WrongPass');
      final submitBtn = find.byKey(const Key('submit_login_button'));
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      expect(capturedIdentifier, 'aarav@example.com');
      expect(find.byKey(const Key('login_error_banner')), findsOneWidget);
      expect(find.text('Invalid email/phone number or password.'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PatientRegistrationScreen validates email & phone and shows duplicate-phone error', (tester) async {
      await _setPhoneSize(tester);
      String? submittedPhone;

      await tester.pumpWidget(
        MaterialApp(
          home: PatientRegistrationScreen(
            onRegisterForTesting: ({
              required String email,
              required String password,
              required String fullName,
              required String phone,
              required String city,
            }) async {
              submittedPhone = phone;
              return const AuthResult(
                success: false,
                error:
                    'This mobile number is already registered with another CareFlow account. Please log in with it or use a different number.',
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Used for login & family alerts (no SMS OTP required)'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('patient_name_field')), 'Venkat Rao');
      await tester.enterText(find.byKey(const Key('patient_phone_field')), '12345');
      await tester.enterText(find.byKey(const Key('patient_email_field')), 'not-an-email');
      await tester.enterText(find.byKey(const Key('patient_password_field')), 'Secret123');
      await tester.enterText(find.byKey(const Key('patient_confirm_password_field')), 'Secret123');

      final submitBtn = find.byKey(const Key('submit_patient_registration_button'));
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      expect(find.text('Enter a valid 10-digit Indian mobile number.'), findsOneWidget);
      expect(find.text('Please enter a valid email address.'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('patient_phone_field')), '98765 43210');
      await tester.enterText(find.byKey(const Key('patient_email_field')), 'venkat@example.com');
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      expect(submittedPhone, '+919876543210');
      expect(find.byKey(const Key('registration_error_banner')), findsOneWidget);
      expect(find.textContaining('already registered with another CareFlow account'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('3. Caretaker Missed-Dose Call Alert Card, Inbox & Linked Status Pill', () {
    testWidgets('CaretakerMissedDoseAlertCard displays relationship text, phone & triggers tel: URI', (tester) async {
      await _setPhoneSize(tester);
      Uri? dialedUri;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: CaretakerMissedDoseAlertCard(
                patientName: 'Venkat Rao',
                patientPhone: '+919876543210',
                scheduledTimeLabel: '09:00 PM',
                relationshipMessage: 'Your son Venkat missed a daily dose (09:00 PM).',
                onOpenCareFlow: () {},
                onCallForTesting: (uri) async {
                  dialedUri = uri;
                  return true;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Your son Venkat missed a daily dose (09:00 PM).'), findsOneWidget);
      expect(find.text('+91 98765 43210'), findsOneWidget);
      expect(find.text('Call Venkat'), findsOneWidget);
      expect(find.text('Open CareFlow'), findsOneWidget);

      await tester.tap(find.byKey(const Key('caretaker_call_patient_btn')));
      await tester.pumpAndSettle();
      expect(dialedUri, isNotNull);
      expect(dialedUri!.scheme, 'tel');
      expect(dialedUri!.path, '+919876543210');
      expect(tester.takeException(), isNull);
    });

    testWidgets('PatientNotificationsScreen renders Call button for missed_dose_call alert', (tester) async {
      await _setPhoneSize(tester);
      Uri? dialedUri;

      await tester.pumpWidget(
        MaterialApp(
          home: PatientNotificationsScreen(
            initialLoadingForTesting: false,
            onCallForTesting: (uri) async {
              dialedUri = uri;
              return true;
            },
            initialNotificationsForTesting: [
              {
                'id': 'em-1',
                'user_id': 'father-1',
                'type': 'medicine_emergency',
                'category': 'medicine_reminders',
                'title': 'CareFlow Alert — Missed Dose',
                'body': 'Your son Venkat missed a daily dose (09:00 PM).',
                'target_screen': 'notifications_inbox',
                'is_read': false,
                'created_at': DateTime.now().toIso8601String(),
                'data_payload': {
                  'action_type': 'missed_dose_call',
                  'patient_name': 'Venkat Rao',
                  'patient_phone': '+919876543210',
                  'scheduled_time': '09:00 PM',
                  'relationship_message': 'Your son Venkat missed a daily dose (09:00 PM).',
                },
              },
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Call Venkat'), findsOneWidget);
      expect(find.text('+91 98765 43210'), findsOneWidget);
      await tester.tap(find.byKey(const Key('notif_call_btn_em-1')));
      await tester.pumpAndSettle();
      expect(dialedUri?.toString(), 'tel:+919876543210');
      expect(tester.takeException(), isNull);
    });

    testWidgets('EmergencyContactScreen shows linked vs auto-link pills & Relationship chips', (tester) async {
      await _setPhoneSize(tester);

      await tester.pumpWidget(
        const MaterialApp(
          home: EmergencyContactScreen(
            initialLoadingForTesting: false,
            initialContactsForTesting: [
              {
                'id': 'c-linked',
                'name': 'Ramesh Rao',
                'relationship': 'Father',
                'phone': '+919876500001',
                'linked_caretaker_user_id': 'user-father',
                'notify_on_missed_dose': true,
              },
              {
                'id': 'c-pending',
                'name': 'Lakshmi Rao',
                'relationship': 'Mother',
                'phone': '+919876500002',
                'notify_on_missed_dose': true,
              },
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Linked to CareFlow account'), findsOneWidget);
      expect(find.text('Will link automatically when they register'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('emergency_rel_chip_Father')), findsOneWidget);
      expect(find.byKey(const Key('emergency_rel_chip_Mother')), findsOneWidget);
      expect(find.byKey(const Key('emergency_rel_chip_Son')), findsOneWidget);
      expect(find.byKey(const Key('emergency_rel_chip_Daughter')), findsOneWidget);
      expect(find.byKey(const Key('emergency_rel_chip_Spouse')), findsOneWidget);
      expect(find.byKey(const Key('emergency_rel_chip_Guardian')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('4. Simple Stepper & Drag-Wheel Medication Pickers (360x800)', () {
    testWidgets('SimpleDaysStepperWheel increments, decrements, jumps & previews IST dates', (tester) async {
      await _setPhoneSize(tester);
      int days = 5;
      final start = DateTime(2026, 12, 25);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Padding(
                padding: const EdgeInsets.all(16),
                child: SimpleDaysStepperWheel(
                  days: days,
                  startDate: start,
                  onChanged: (next) => setState(() => days = next),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        formatDaysRangePreview(days: 5, startDate: start),
        '5 Days • 25 Dec → 29 Dec 2026',
      );
      expect(find.text('5 Days • 25 Dec → 29 Dec 2026'), findsOneWidget);

      await tester.tap(find.byKey(const Key('days_increment_btn')));
      await tester.pumpAndSettle();
      expect(days, 6);
      expect(find.text('6 Days • 25 Dec → 30 Dec 2026'), findsOneWidget);

      await tester.tap(find.byKey(const Key('days_decrement_btn')));
      await tester.pumpAndSettle();
      expect(days, 5);

      await tester.tap(find.byKey(const Key('days_chip_14d')));
      await tester.pumpAndSettle();
      expect(days, 14);
      expect(find.text('14 Days • 25 Dec 2026 → 07 Jan 2027'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('SimpleDoseQuantityStepper supports 0.5 / 1 increments and unit pills', (tester) async {
      await _setPhoneSize(tester);
      double qty = 1.0;
      String unit = 'tablet';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Padding(
                padding: const EdgeInsets.all(16),
                child: SimpleDoseQuantityStepper(
                  quantity: qty,
                  unit: unit,
                  onQuantityChanged: (q) => setState(() => qty = q),
                  onUnitChanged: (u) => setState(() => unit = u),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1 tablet'), findsOneWidget);

      await tester.tap(find.byKey(const Key('dose_increment_btn')));
      await tester.pumpAndSettle();
      expect(qty, 1.5);
      expect(find.text('1½ tablets'), findsOneWidget);

      await tester.tap(find.byKey(const Key('dose_decrement_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('dose_decrement_btn')));
      await tester.pumpAndSettle();
      expect(qty, 0.5);
      expect(find.text('½ tablet'), findsOneWidget);

      await tester.tap(find.byKey(const Key('dose_unit_chip_ml')));
      await tester.pumpAndSettle();
      expect(unit, 'ml');
      expect(find.text('½ ml'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('SimpleAmPmTimeWheel switches AM/PM, steps hour/min & formats summary', (tester) async {
      await _setPhoneSize(tester);
      String hhmm = '09:00';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Padding(
                padding: const EdgeInsets.all(16),
                child: SimpleAmPmTimeWheel(
                  timeHhmm: hhmm,
                  onChanged: (next) => setState(() => hhmm = next),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('09:00 AM • Morning'), findsOneWidget);

      await tester.tap(find.byKey(const Key('time_pm_btn')));
      await tester.pumpAndSettle();
      expect(hhmm, '21:00');
      expect(find.text('09:00 PM • Night'), findsOneWidget);

      await tester.tap(find.byKey(const Key('time_min_up_btn')));
      await tester.pumpAndSettle();
      expect(hhmm, '21:05');
      expect(find.text('09:05 PM • Night'), findsOneWidget);

      await tester.tap(find.byKey(const Key('time_hour_up_btn')));
      await tester.pumpAndSettle();
      expect(hhmm, '22:05');
      expect(find.text('10:05 PM • Night'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('DoctorPrescriptionScreen keeps pickers and MedicationReminderScreen opens simplified dropdown Add Medicine page', (tester) async {
      await _setPhoneSize(tester);

      await tester.pumpWidget(const MaterialApp(home: DoctorPrescriptionScreen()));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('simple_dose_quantity_stepper')), findsOneWidget);
      expect(find.byKey(const Key('simple_days_stepper_wheel')), findsOneWidget);
      expect(find.text('Empty stomach'), findsOneWidget);
      expect(find.text('Before food'), findsOneWidget);
      expect(find.text('After food'), findsOneWidget);
      expect(find.byIcon(Icons.delete), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        const MaterialApp(
          home: MedicationReminderScreen(
            initialLoadingForTesting: false,
            initialDosesForTesting: [],
            initialPrescriptionsForTesting: [],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('add_medicine_fab')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('patient_add_med_name_field')), findsOneWidget);
      expect(find.byKey(const Key('med_type_dropdown')), findsOneWidget);
      expect(find.byKey(const Key('med_days_input')), findsOneWidget);
      expect(find.byKey(const Key('med_frequency_dropdown')), findsOneWidget);
      expect(find.byKey(const Key('med_meal_timing_dropdown')), findsOneWidget);
      expect(find.byKey(const Key('simple_dose_quantity_stepper')), findsNothing);
      expect(find.byKey(const Key('simple_days_stepper_wheel')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ForgotPasswordScreen supports Email OTP Change Password cleanly on 360x800', (tester) async {
      await _setPhoneSize(tester);
      String? sentEmail;
      String? verifiedOtp;
      String? updatedPassword;

      await tester.pumpWidget(
        MaterialApp(
          home: ForgotPasswordScreen(
            onSendOtpForTesting: ({required String email}) async {
              sentEmail = email;
              return const AuthResult(success: true);
            },
            onVerifyAndUpdateForTesting: ({
              required String email,
              required String otp,
              required String newPassword,
            }) async {
              verifiedOtp = otp;
              updatedPassword = newPassword;
              return const AuthResult(success: true);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('otp_reset_email_field')),
        'venkat@example.com',
      );
      await tester.tap(find.byKey(const Key('otp_send_btn')));
      await tester.pumpAndSettle();
      expect(sentEmail, 'venkat@example.com');
      expect(find.byKey(const Key('otp_code_field')), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byKey(const Key('otp_code_field')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('otp_code_field')), '654321');
      await tester.scrollUntilVisible(
        find.byKey(const Key('otp_new_password_field')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('otp_new_password_field')),
        'NewPass@123',
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('otp_confirm_password_field')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('otp_confirm_password_field')),
        'NewPass@123',
      );
      final verifyBtn = find.byKey(const Key('otp_verify_update_btn'));
      await tester.scrollUntilVisible(
        verifyBtn,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(verifyBtn);
      await tester.pumpAndSettle();
      await tester.tap(verifyBtn);
      await tester.pumpAndSettle();

      expect(verifiedOtp, '654321');
      expect(updatedPassword, 'NewPass@123');
      expect(find.text('Password changed'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
