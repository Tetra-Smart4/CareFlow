import 'package:careflow/repositories/clinic_repository.dart';
import 'package:careflow/repositories/patient_repository.dart';
import 'package:careflow/screens/doctor/consultation/consultation_screen.dart';
import 'package:careflow/screens/doctor/patients/patient_details_screen.dart';
import 'package:careflow/screens/doctor/patients/patient_list_screen.dart';
import 'package:careflow/screens/patient/doctors/clinic_search_screen.dart';
import 'package:careflow/screens/patient/doctors/doctor_search_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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
      key: UniqueKey(),
      routes: {
        '/patient/clinics/search': (_) =>
            const Scaffold(body: Center(child: Text('Clinics Search Route'))),
        '/patient/clinics/detail': (_) =>
            const Scaffold(body: Center(child: Text('Clinic Detail Route'))),
        '/patient/doctors/search': (_) =>
            const Scaffold(body: Center(child: Text('Doctors Search Route'))),
        '/patient/doctors/detail': (_) =>
            const Scaffold(body: Center(child: Text('Doctor Detail Route'))),
        '/patient/appointments/book': (_) =>
            const Scaffold(body: Center(child: Text('Book Appointment Route'))),
        '/doctor/consultation': (_) =>
            const Scaffold(body: Center(child: Text('Consultation Route'))),
      },
      home: child,
    ),
  );
  await tester.pumpAndSettle(const Duration(milliseconds: 200));
}

void main() {
  group('Discovery & Doctor Privacy Repository Logic', () {
    test('ClinicRepository approves status=approved or is_approved=true and sorts Nearest First', () {
      expect(
        ClinicRepository.isApprovedClinicMap({'status': 'approved', 'is_approved': false}),
        isTrue,
      );
      expect(
        ClinicRepository.isApprovedClinicMap({'status': 'pending', 'is_approved': true}),
        isTrue,
      );
      expect(
        ClinicRepository.isApprovedClinicMap({'status': 'pending', 'is_approved': false}),
        isFalse,
      );
      expect(
        ClinicRepository.isApprovedClinicMap({'status': 'rejected', 'is_approved': true}),
        isFalse,
      );

      final sorted = ClinicRepository.sortClinicsNearestFirst(
        const [
          {'id': 'far', 'name': 'Far Care Clinic', 'distance_km': 12.4, 'city': 'Chennai'},
          {'id': 'near', 'name': 'Get Your Clinic', 'distance_km': 1.2, 'city': 'Hyderabad'},
          {'id': 'mid', 'name': 'City Hospital', 'distance_km': 4.8, 'city': 'Hyderabad'},
        ],
      );
      expect(sorted.map((c) => c['id']).toList(), ['near', 'mid', 'far']);

      final gpsUri = ClinicRepository.buildGoogleMapsUri(
        latitude: 17.385,
        longitude: 78.4867,
        name: 'Get Your Clinic',
      );
      expect(gpsUri.toString(), contains('17.385000,78.486700'));

      final textUri = ClinicRepository.buildGoogleMapsUri(
        name: 'Get Your Clinic',
        address: 'Banjara Hills',
        city: 'Hyderabad',
      );
      expect(textUri.toString(), contains('Get+Your+Clinic'));
      expect(textUri.toString(), contains('Hyderabad'));
    });

    test('PatientRepository active appointment & queue checks strictly exclude completed/cancelled', () {
      for (final active in [
        'pending',
        'confirmed',
        'booked',
        'checked_in',
        'called',
        'scheduled',
        'waiting',
        'in_progress',
        'in_consultation',
      ]) {
        expect(PatientRepository.isActiveAppointmentStatus(active), isTrue);
      }

      for (final inactive in ['completed', 'cancelled', 'rejected', 'no_show', 'visited']) {
        expect(PatientRepository.isActiveAppointmentStatus(inactive), isFalse);
      }

      expect(PatientRepository.isActiveQueueStatus('WAITING'), isTrue);
      expect(PatientRepository.isActiveQueueStatus('IN_CONSULTATION'), isTrue);
      expect(PatientRepository.isActiveQueueStatus('COMPLETED'), isFalse);
    });
  });

  group('Patient Clinic & Doctor Discovery UI + Google Maps (360x800 & 1280x800)', () {
    final clinics = [
      {
        'id': 'clin-far',
        'name': 'Sunrise Specialty Clinic',
        'clinic_type': 'Dental & Skin',
        'address': 'MG Road',
        'city': 'Bengaluru',
        'latitude': 12.9716,
        'longitude': 77.5946,
        'doctor_count': 2,
        'rating': 4.6,
        'is_approved': true,
      },
      {
        'id': 'clin-near',
        'name': 'Get Your Clinic',
        'clinic_type': 'Multi-Specialty',
        'address': 'Jubilee Hills',
        'city': 'Hyderabad',
        'latitude': 17.4319,
        'longitude': 78.4071,
        'doctor_count': 3,
        'rating': 4.9,
        'status': 'approved',
        'is_approved': true,
      },
    ];

    testWidgets('ClinicSearchScreen sorts Nearest First, filters by city fallback, and launches Google Maps cleanly', (tester) async {
      for (final size in const [Size(360, 800), Size(1280, 800)]) {
        Uri? launchedUri;
        await _pumpWithSize(
          tester,
          ClinicSearchScreen(
            initialClinicsForTesting: clinics,
            initialLatitudeForTesting: 17.4250,
            initialLongitudeForTesting: 78.4100,
            onLaunchMapsForTesting: (uri) async {
              launchedUri = uri;
            },
          ),
          size,
        );

        expect(find.text('Get Your Clinic'), findsOneWidget);
        expect(find.text('Sunrise Specialty Clinic'), findsOneWidget);
        expect(find.text('3 Doctors'), findsOneWidget);

        // Nearest clinic renders first above far clinic
        final nearY = tester.getTopLeft(find.text('Get Your Clinic')).dy;
        final farY = tester.getTopLeft(find.text('Sunrise Specialty Clinic')).dy;
        expect(nearY, lessThan(farY));

        // Tap Google Maps button on clinic card
        await tester.ensureVisible(find.byKey(const Key('open_maps_clinic_clin-near')));
        await tester.tap(find.byKey(const Key('open_maps_clinic_clin-near')));
        await tester.pumpAndSettle();
        expect(launchedUri, isNotNull);
        expect(launchedUri.toString(), contains('17.431900,78.407100'));

        // City fallback filter works when opened
        await tester.ensureVisible(find.byKey(const Key('clinic_city_filter_chip')));
        await tester.tap(find.byKey(const Key('clinic_city_filter_chip')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('clinic_city_fallback_input')),
          'Hyderabad',
        );
        await tester.pumpAndSettle();
        expect(find.text('Get Your Clinic'), findsOneWidget);
        expect(find.text('Sunrise Specialty Clinic'), findsNothing);

        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('ClinicDetailsScreen shows all clinic doctors, consultation days/time slots, fees & Book CTA', (tester) async {
      for (final size in const [Size(360, 800), Size(1280, 800)]) {
        Uri? mapsUri;
        await _pumpWithSize(
          tester,
          ClinicDetailsScreen(
            clinicDataForTesting: clinics[1],
            doctorsForTesting: const [
              {
                'id': 'doc-venkat',
                'doctor_id': 'doc-venkat',
                'full_name': 'Dr. Venkat',
                'specialization': 'General Medicine',
                'qualification': 'MBBS, MD',
                'approved_fee': 500,
                'schedule_slots': [
                  {'day_name': 'Mon', 'start_time': '9:00 AM', 'end_time': '1:00 PM'},
                  {'day_name': 'Wed', 'start_time': '9:00 AM', 'end_time': '1:00 PM'},
                ],
              },
            ],
            onLaunchMapsForTesting: (uri) async {
              mapsUri = uri;
            },
          ),
          size,
        );

        expect(find.text('Get Your Clinic'), findsWidgets);
        expect(find.text('Dr. Venkat'), findsOneWidget);
        expect(find.textContaining('General Medicine'), findsOneWidget);
        expect(find.textContaining('₹500'), findsOneWidget);
        expect(find.textContaining('Mon: 9:00 AM - 1:00 PM'), findsOneWidget);
        expect(find.byKey(const Key('clinic_doctor_book_doc-venkat')), findsOneWidget);

        await tester.tap(find.byKey(const Key('clinic_detail_open_maps_btn')));
        await tester.pumpAndSettle();
        expect(mapsUri, isNotNull);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('DoctorSearchScreen shows approved clinic doctors, Google Maps action, and Nearby Clinics button', (tester) async {
      for (final size in const [Size(360, 800), Size(1280, 800)]) {
        Uri? mapsUri;
        await _pumpWithSize(
          tester,
          DoctorSearchScreen(
            initialDoctorsForTesting: const [
              {
                'id': 'doc-venkat',
                'full_name': 'Dr. Venkat',
                'specialization': 'General Physician',
                'clinic_id': 'clin-near',
                'clinic_name': 'Get Your Clinic',
                'clinic_city': 'Hyderabad',
                'clinic_address': 'Jubilee Hills',
                'clinic_latitude': 17.4319,
                'clinic_longitude': 78.4071,
                'approved_fee': 500,
                'available_days': [1, 3, 5],
              },
            ],
            initialLatitudeForTesting: 17.4250,
            initialLongitudeForTesting: 78.4100,
            onLaunchMapsForTesting: (uri) async {
              mapsUri = uri;
            },
          ),
          size,
        );

        expect(find.text('Dr. Venkat'), findsOneWidget);
        expect(find.textContaining('Get Your Clinic, Hyderabad'), findsOneWidget);
        expect(find.byKey(const Key('browse_clinics_action_btn')), findsOneWidget);
        expect(find.byKey(const Key('doctor_search_clinics_chip')), findsOneWidget);
        expect(find.byKey(const Key('open_maps_doctor_doc-venkat')), findsOneWidget);
        expect(find.byKey(const Key('book_doctor_doc-venkat')), findsOneWidget);

        await tester.ensureVisible(find.byKey(const Key('open_maps_doctor_doc-venkat')));
        await tester.tap(find.byKey(const Key('open_maps_doctor_doc-venkat')));
        await tester.pumpAndSettle();
        expect(mapsUri, isNotNull);
        expect(tester.takeException(), isNull);
      }
    });
  });

  group('Doctor Privacy & Active-Consultation-Only Access (360x800 & 1280x800)', () {
    testWidgets('PatientListScreen strictly hides completed patients and exposes only active consultations', (tester) async {
      for (final size in const [Size(360, 800), Size(1280, 800)]) {
        await _pumpWithSize(
          tester,
          const PatientListScreen(
            initialLoadingForTesting: false,
            initialPatientsForTesting: [
              {
                'id': 'pat-active',
                'patient_id': 'pat-active',
                'full_name': 'Aarav Sharma',
                'latest_reason': 'High Fever',
                'latest_status': 'confirmed',
              },
              {
                'id': 'pat-completed',
                'patient_id': 'pat-completed',
                'full_name': 'Completed Privacy Patient',
                'latest_reason': 'Diabetes Follow-up',
                'latest_status': 'completed',
              },
            ],
          ),
          size,
        );

        expect(find.text('Aarav Sharma'), findsOneWidget);
        expect(find.text('Completed Privacy Patient'), findsNothing);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('PatientDetailsScreen grants health memory & reports during active consultation and revokes after completion', (tester) async {
      for (final size in const [Size(360, 800), Size(1280, 800)]) {
        // 1. Active consultation -> chronic conditions + reports visible
        await _pumpWithSize(
          tester,
          const PatientDetailsScreen(
            initialLoadingForTesting: false,
            hasActiveAccessForTesting: true,
            initialPatientForTesting: {
              'id': 'pat-active',
              'patient_id': 'pat-active',
              'full_name': 'Aarav Sharma',
              'latest_status': 'in_consultation',
              'reason': 'Fever & Weakness',
              'health_memory': [
                {'condition_label': 'Type 2 Diabetes'},
                {'condition_label': 'Hypothyroidism'},
              ],
              'reports': [
                {
                  'file_name': 'HbA1c Blood Report',
                  'report_date': '2026-12-01',
                  'plain_summary': 'HbA1c: 7.4% (Elevated)',
                },
              ],
            },
          ),
          size,
        );

        expect(find.byKey(const Key('active_health_conditions_card')), findsOneWidget);
        expect(find.text('Type 2 Diabetes'), findsOneWidget);
        expect(find.text('Hypothyroidism'), findsOneWidget);
        expect(find.byKey(const Key('active_patient_lab_reports_card')), findsOneWidget);
        expect(find.textContaining('HbA1c Blood Report'), findsOneWidget);
        expect(find.byKey(const Key('patient_record_treat_now_btn')), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 2. Post-completion -> access revoked, medical records locked & hidden
        await _pumpWithSize(
          tester,
          const PatientDetailsScreen(
            initialLoadingForTesting: false,
            hasActiveAccessForTesting: false,
            initialPatientForTesting: {
              'id': 'pat-active',
              'patient_id': 'pat-active',
              'full_name': 'Aarav Sharma',
              'latest_status': 'completed',
              'health_memory': [
                {'condition_label': 'Type 2 Diabetes'},
              ],
            },
          ),
          size,
        );

        expect(find.byKey(const Key('doctor_access_revoked_card')), findsOneWidget);
        expect(find.text('Type 2 Diabetes'), findsNothing);
        expect(find.byKey(const Key('patient_record_treat_now_btn')), findsNothing);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('ConsultationScreen surfaces active chronic conditions and lab reports during Treat Now', (tester) async {
      for (final size in const [Size(360, 800), Size(1280, 800)]) {
        await _pumpWithSize(
          tester,
          const ConsultationScreen(
            initialArgsForTesting: {
              'patient_id': 'pat-active',
              'patient_name': 'Aarav Sharma',
              'reason': 'High Fever',
              'active_conditions': ['Type 2 Diabetes', 'Thyroid'],
              'active_reports': [
                {'file_name': 'Fasting Blood Sugar Report', 'plain_summary': 'FBS 142 mg/dL'},
              ],
            },
          ),
          size,
        );

        expect(find.byKey(const Key('consultation_active_health_context')), findsOneWidget);
        expect(find.text('Type 2 Diabetes'), findsOneWidget);
        expect(find.text('Thyroid'), findsOneWidget);
        expect(find.textContaining('Fasting Blood Sugar Report'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  });
}
