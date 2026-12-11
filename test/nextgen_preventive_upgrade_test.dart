import 'package:careflow/screens/doctor/consultation/consultation_screen.dart';
import 'package:careflow/screens/doctor/patients/patient_details_screen.dart';
import 'package:careflow/services/nextgen_preventive_service.dart';
import 'package:careflow/widgets/nextgen_preventive_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pumpSized(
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
      key: ValueKey('${child.runtimeType}_${size.width}'),
      home: Scaffold(body: child),
    ),
  );
  await tester.pumpAndSettle(const Duration(milliseconds: 200));
}

void main() {
  group('Next-Gen Preventive & Smart Clinic Logic', () {
    test('Symptom Triage detects red-flag emergencies and routes specialties', () {
      final red = NextGenPreventiveService.evaluateTriageLocally(
        symptoms: 'severe chest pain and trouble breathing since 20 mins',
        bodyArea: 'Chest / Heart',
      );
      expect(red.isRedFlag, isTrue);
      expect(red.recommendedSpecialty, equals('Cardiology'));
      expect(red.triageSteps.first, contains('108'));

      final mild = NextGenPreventiveService.evaluateTriageLocally(
        symptoms: 'itchy red rash on arm',
        bodyArea: 'Skin',
      );
      expect(mild.isRedFlag, isFalse);
      expect(mild.recommendedSpecialty, equals('Dermatology'));
      expect(mild.triageSteps.length, greaterThanOrEqualTo(3));
    });

    test('Speak-to-Prescribe parser extracts structured medicines and plain numbered care steps', () {
      final res = NextGenPreventiveService.parseSpokenPrescriptionLocally(
        'Dolo 650 twice daily after food for 5 days and Cetirizine 10mg once at night for 3 days',
        diagnosis: 'Viral Fever',
      );

      expect(res.diagnosis, equals('Viral Fever'));
      expect(res.medicines.length, equals(2));
      expect(res.medicines[0]['medicine_name'], contains('Dolo 650'));
      expect(res.medicines[0]['frequency'], equals('1-0-1'));
      expect(res.medicines[0]['timing'], equals('After Food'));
      expect(res.medicines[0]['duration'], equals('5 Days'));

      expect(res.medicines[1]['medicine_name'], contains('Cetirizine 10mg'));
      expect(res.medicines[1]['frequency'], equals('0-0-1'));
      expect(res.medicines[1]['duration'], equals('3 Days'));

      expect(res.patientNumberedCareSteps.length, greaterThanOrEqualTo(3));
      expect(res.patientNumberedCareSteps.first, startsWith('1. '));
    });
  });

  group('Next-Gen Preventive Responsive UI (360x800 & 1280x800)', () {
    testWidgets('EarlyRiskRadarCard renders severity, comparison & specialist CTA cleanly', (tester) async {
      for (final size in const [Size(360, 800), Size(1280, 800)]) {
        var bookedTapped = false;
        await _pumpSized(
          tester,
          SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: EarlyRiskRadarCard(
              alerts: const [
                {
                  'id': 'alert-1',
                  'risk_category': 'Metabolic/Diabetes',
                  'risk_level': 'high',
                  'recommended_specialty': 'Endocrinology',
                  'plain_summary': 'Fasting Blood Sugar rose from 102 to 124 mg/dL.',
                  'marker_comparison': [
                    {
                      'marker': 'Fasting Blood Sugar',
                      'previous_value': '102',
                      'current_value': '124',
                      'unit': 'mg/dL',
                    },
                  ],
                  'numbered_actions': [
                    '1. Cut down on sugary drinks and sweets.',
                    '2. Walk 20 minutes daily.',
                  ],
                },
              ],
              onBookSpecialist: () => bookedTapped = true,
            ),
          ),
          size,
        );

        expect(find.byKey(const Key('early_risk_radar_card')), findsOneWidget);
        expect(find.text('HIGH'), findsOneWidget);
        expect(
          find.textContaining('Fasting Blood Sugar: 102 → 124 mg/dL'),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('early_risk_book_specialist_btn')),
        );
        await tester.pumpAndSettle();
        expect(bookedTapped, isTrue);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('PreVisitSymptomTriageSheet displays red-flag emergency banner and alerts contact', (tester) async {
      for (final size in const [Size(360, 800), Size(1280, 800)]) {
        var alertedMsg = '';
        await _pumpSized(
          tester,
          PreVisitSymptomTriageSheet(
            skipLocationLookupForTesting: true,
            onEmergencyAlertForTesting: (msg) async {
              alertedMsg = msg;
            },
          ),
          size,
        );

        await tester.tap(find.byKey(const Key('triage_area_Chest / Heart')));
        await tester.enterText(
          find.byKey(const Key('triage_symptoms_field')),
          'chest pain and trouble breathing',
        );
        await tester.tap(find.byKey(const Key('triage_check_btn')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('triage_red_flag_banner')), findsOneWidget);
        await tester.ensureVisible(
          find.byKey(const Key('triage_emergency_alert_btn')),
        );
        await tester.tap(find.byKey(const Key('triage_emergency_alert_btn')));
        await tester.pumpAndSettle();
        expect(alertedMsg, contains('chest pain'));
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('Doctor QR Check-In Risk View highlights Early Risk Alert & Triage Log above records', (tester) async {
      for (final size in const [Size(360, 800), Size(1280, 800)]) {
        await _pumpSized(
          tester,
          const PatientDetailsScreen(
            initialLoadingForTesting: false,
            hasActiveAccessForTesting: true,
            initialPatientForTesting: {
              'patient_id': 'pat-risk-1',
              'full_name': 'Asha Verma',
              'phone': '+919988776655',
              'latest_status': 'checked_in',
            },
            initialEarlyRiskAlertsForTesting: [
              {
                'id': 'alert-doc-1',
                'risk_category': 'Cardiac',
                'risk_level': 'moderate',
                'plain_summary': 'LDL Cholesterol rose from 118 to 152 mg/dL.',
                'doctor_reviewed': false,
              },
            ],
            initialTriageLogsForTesting: [
              {
                'id': 'triage-1',
                'body_area': 'Chest / Heart',
                'recommended_specialty': 'Cardiology',
                'symptoms_input': 'Mild palpitations after walking',
                'is_red_flag': false,
              },
            ],
          ),
          size,
        );

        expect(find.byKey(const Key('early_risk_radar_card')), findsOneWidget);
        expect(find.byKey(const Key('doctor_qr_triage_card')), findsOneWidget);
        expect(find.textContaining('LDL Cholesterol'), findsOneWidget);
        expect(find.textContaining('Mild palpitations'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('ConsultationScreen Speak-to-Prescribe auto-fills medicines and submits voice care steps', (tester) async {
      for (final size in const [Size(360, 800), Size(1280, 800)]) {
        Map<String, dynamic>? captured;
        await _pumpSized(
          tester,
          ConsultationScreen(
            initialArgsForTesting: const {
              'patient_id': 'pat-1',
              'patient_name': 'Riya Kapoor',
              'clinic_id': 'clin-1',
              'appointment_id': 'appt-1',
              'reason': 'Fever',
            },
            onSubmitForTesting: (payload) async {
              captured = payload;
            },
          ),
          size,
        );

        await tester.ensureVisible(find.byKey(const Key('step_1_next_btn')));
        await tester.tap(find.byKey(const Key('step_1_next_btn')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('diag_chip_Viral Fever')));
        await tester.ensureVisible(find.byKey(const Key('step_2_next_btn')));
        await tester.tap(find.byKey(const Key('step_2_next_btn')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('speak_to_prescribe_input_field')),
          'Dolo 650 twice daily after food for 5 days',
        );
        await tester.ensureVisible(
          find.byKey(const Key('speak_to_prescribe_convert_btn')),
        );
        await tester.tap(
          find.byKey(const Key('speak_to_prescribe_convert_btn')),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Dolo 650'), findsWidgets);
        expect(find.textContaining('Patient Home-Care Steps'), findsOneWidget);

        await tester.ensureVisible(find.byKey(const Key('step_3_next_btn')));
        await tester.tap(find.byKey(const Key('step_3_next_btn')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('complete_submit_consultation_btn')),
        );
        await tester.tap(
          find.byKey(const Key('complete_submit_consultation_btn')),
        );
        await tester.pumpAndSettle();

        expect(captured, isNotNull);
        expect(captured!['created_via_voice'], isTrue);
        expect((captured!['medicines'] as List).length, 1);
        expect(
          (captured!['patient_numbered_care_steps'] as List),
          isNotEmpty,
        );
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('ClinicImpactDashboardCard renders real operational metrics on mobile and desktop', (tester) async {
      for (final size in const [Size(360, 800), Size(1280, 800)]) {
        await _pumpSized(
          tester,
          const SingleChildScrollView(
            padding: EdgeInsets.all(16),
            child: ClinicImpactDashboardCard(
              metrics: ClinicImpactMetrics(
                totalQrCheckIns: 18,
                receptionMinutesSaved: 90,
                medicationAdherencePercent: 92.0,
                earlyRiskAlertsFlagged: 4,
                waitlistSlotsRefilled: 3,
              ),
            ),
          ),
          size,
        );

        expect(
          find.byKey(const Key('clinic_impact_dashboard_card')),
          findsOneWidget,
        );
        expect(find.text('18 (90m)'), findsOneWidget);
        expect(find.text('92%'), findsOneWidget);
        expect(find.text('4'), findsOneWidget);
        expect(find.text('3'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  });
}
