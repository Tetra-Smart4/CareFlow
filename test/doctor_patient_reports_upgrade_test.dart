import 'package:careflow/screens/doctor/medical_history/medical_history_screen.dart';
import 'package:careflow/screens/doctor/patients/patient_details_screen.dart';
import 'package:careflow/screens/patient/ai_assistant/careflow_ai_widgets.dart';
import 'package:careflow/screens/patient/dashboard/patient_dashboard.dart';
import 'package:careflow/screens/patient/medical_records/medical_records_screen.dart';
import 'package:careflow/screens/patient/reports/ai_report_summary_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pumpSized(WidgetTester tester, Widget child, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        routes: {
          '/patient/reports/summary': (_) => const AiReportSummaryScreen(),
        },
        home: child,
      ),
    );
    await tester.pumpAndSettle();
  }

  group('Doctor History, Patient Cleanup, Meds, Reports & AI Upgrade (360x800 & 1280x800)', () {
    testWidgets(
      'DoctorMedicalHistoryScreen formats headings, filters by condition/search, sorts, and opens patient record',
      (tester) async {
        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          Map<String, dynamic>? tapped;
          await pumpSized(
            tester,
            DoctorMedicalHistoryScreen(
              initialLoadingForTesting: false,
              onRecordTapForTesting: (r) => tapped = r,
              initialRecordsForTesting: const [
                {
                  'patient_id': 'p1',
                  'patient_name': 'Rahul Sharma',
                  'condition': 'Fever',
                  'visit_timestamp': '2026-12-11T10:30:00',
                  'clinic_name': 'City Care Clinic',
                  'medicines_count': 2,
                  'short_notes': 'High fever since morning',
                },
                {
                  'patient_id': 'p2',
                  'patient_name': 'Anita Verma',
                  'condition': 'Diabetes',
                  'visit_timestamp': '2026-12-09T09:15:00',
                  'clinic_name': 'Metro Health',
                  'medicines_count': 1,
                  'short_notes': 'Routine sugar check',
                },
              ],
            ),
            size,
          );

          expect(
            find.text('Rahul Sharma — 11 Dec 2026, 10:30 AM (Fever)'),
            findsOneWidget,
          );
          expect(
            find.text('Anita Verma — 9 Dec 2026, 9:15 AM (Diabetes)'),
            findsOneWidget,
          );

          // Filter by Diabetes chip
          await tester.tap(find.byKey(const Key('doctor_history_filter_Diabetes')));
          await tester.pumpAndSettle();
          expect(find.textContaining('Anita Verma'), findsOneWidget);
          expect(find.textContaining('Rahul Sharma'), findsNothing);

          // Reset to All and tap Rahul Sharma card
          await tester.tap(find.byKey(const Key('doctor_history_filter_All')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('doctor_history_card_0')));
          await tester.pumpAndSettle();
          expect(tapped?['patient_id'], equals('p1'));
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'Doctor PatientDetailsScreen shows anytime Upload Report & Add Prescription buttons and restricts delete to doctor uploads',
      (tester) async {
        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          await pumpSized(
            tester,
            const PatientDetailsScreen(
              initialLoadingForTesting: false,
              hasActiveAccessForTesting: true,
              currentDoctorIdForTesting: 'doc-1',
              initialPatientForTesting: {
                'patient_id': 'p1',
                'full_name': 'Rahul Sharma',
                'phone': '9876543210',
              },
              initialReportsForTesting: [
                {
                  'id': 'r1',
                  'title': 'CBC Blood Report',
                  'report_date': '2026-12-11',
                  'uploaded_by_role': 'doctor',
                  'uploaded_by_doctor_id': 'doc-1',
                  'summary': 'Mild infection',
                },
                {
                  'id': 'r2',
                  'title': 'Home Sugar Log',
                  'report_date': '2026-12-10',
                  'uploaded_by_role': 'patient',
                  'summary': 'Patient uploaded',
                },
              ],
            ),
            size,
          );

          expect(
            find.byKey(const Key('doctor_upload_report_anytime_btn')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('doctor_add_prescription_anytime_btn')),
            findsOneWidget,
          );
          expect(find.byKey(const Key('doctor_delete_report_r1')), findsOneWidget);
          expect(find.byKey(const Key('doctor_delete_report_r2')), findsNothing);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'PatientDashboard removes vitals widgets, shows Upcoming Clinic Visits, Past History & zoomable Medications',
      (tester) async {
        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          await pumpSized(
            tester,
            const PatientDashboard(
              initialLoadingForTesting: false,
              initialUpcomingVisitsForTesting: [
                {
                  'id': 'appt-1',
                  'doctor_name': 'Venkat Rao',
                  'specialty': 'General Physician',
                  'clinic_name': 'Jntu Clinic',
                  'clinic_phone': '04023456789',
                  'appointment_date': '2026-12-12',
                  'time_slot': '10:30 AM',
                  'status': 'confirmed',
                },
              ],
              initialPastHistoryForTesting: [
                {
                  'doctor_name': 'Venkat Rao',
                  'clinic_name': 'Jntu Clinic',
                  'condition': 'Cold',
                  'visit_date': '2026-12-10T16:00:00',
                },
              ],
              initialMedicationsForTesting: [
                {
                  'medicine_name': 'Dolo 650',
                  'dosage': '650 mg',
                  'frequency': 'Morning • Night',
                  'meal_timing': 'After Food',
                  'duration': '5 days',
                  'doctor_name': 'Venkat Rao',
                  'start_date': '2026-12-11',
                  'instructions': 'Take after food with warm water.',
                },
              ],
            ),
            size,
          );

          // Removed vitals widgets
          expect(find.textContaining('Current Care Status'), findsNothing);
          expect(find.textContaining('Health Overview'), findsNothing);
          expect(find.text('Heart Rate'), findsNothing);
          expect(find.text('Blood Pressure'), findsNothing);
          expect(find.text('SpO₂'), findsNothing);

          // Core sections visible (Upcoming Clinic Visits moved onto Doctors hub)
          expect(find.text('Upcoming Clinic Visits'), findsNothing);
          expect(find.text('Book Doctor'), findsOneWidget);
          expect(find.text('CareFlow AI'), findsWidgets);
          expect(find.text('Upload Report'), findsOneWidget);
          await tester.scrollUntilVisible(
            find.text('Medications'),
            250,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          expect(find.text('Medications'), findsOneWidget);
          expect(find.text('Dolo 650 • 650 mg'), findsOneWidget);

          // Tap medication card -> opens zoomable InteractiveViewer
          await tester.ensureVisible(find.text('Dolo 650 • 650 mg'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Dolo 650 • 650 mg'));
          await tester.pumpAndSettle();
          expect(find.byType(InteractiveViewer), findsOneWidget);
          expect(find.textContaining('Pinch or scroll to zoom'), findsOneWidget);
          await tester.tap(find.byIcon(Icons.close_rounded));
          await tester.pumpAndSettle();

          await tester.scrollUntilVisible(
            find.text('Past History'),
            250,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          expect(find.text('Past History'), findsOneWidget);
          expect(
            find.text('Dr. Venkat Rao — 10 Dec 2026, 4:00 PM (Cold)'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'MedicalRecordsScreen hides Date History, enforces doctor vs patient delete permissions, opens zoom viewer & Continue with CareFlow AI',
      (tester) async {
        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          await pumpSized(
            tester,
            const MedicalRecordsScreen(
              initialLoadingForTesting: false,
              initialReportsForTesting: [
                {
                  'id': 'rep-doc',
                  'report_id': 'rep-doc',
                  'title': 'Thyroid Panel',
                  'report_type': 'Lab Report',
                  'report_date': '2026-12-11',
                  'file_name': 'thyroid.pdf',
                  'uploaded_by_role': 'doctor',
                  'uploaded_by_doctor_id': 'doc-1',
                  'doctor_name': 'Venkat',
                  'plain_summary': 'TSH is normal.',
                },
                {
                  'id': 'rep-pat',
                  'report_id': 'rep-pat',
                  'title': 'Home BP Log',
                  'report_type': 'Personal Record',
                  'report_date': '2026-12-10',
                  'file_name': 'bp.png',
                  'uploaded_by_role': 'patient',
                  'plain_summary': 'Morning BP is 120/80.',
                },
              ],
            ),
            size,
          );

          expect(find.text('Reports'), findsWidgets);
          expect(find.textContaining('Date History'), findsNothing);
          expect(find.textContaining('Health History'), findsNothing);

          // Doctor upload badge + no delete button
          expect(find.text('Uploaded by Dr. Venkat'), findsOneWidget);
          expect(find.byKey(const Key('delete_patient_report_rep-doc')), findsNothing);
          expect(find.byKey(const Key('edit_patient_report_rep-doc')), findsNothing);

          // Patient upload has Edit + Delete
          expect(find.byKey(const Key('edit_patient_report_rep-pat')), findsOneWidget);
          expect(find.byKey(const Key('delete_patient_report_rep-pat')), findsOneWidget);

          // Continue with CareFlow AI button on card
          expect(
            find.byKey(const Key('continue_with_careflow_ai_rep-doc')),
            findsOneWidget,
          );

          // Tap report card -> opens PDF-style AI Report Summary page
          await tester.tap(find.text('Thyroid Panel').first);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('pdf_style_report_page')), findsOneWidget);
          expect(find.byKey(const Key('report_continue_ai_btn')), findsOneWidget);
          expect(find.byKey(const Key('report_download_pdf_btn')), findsOneWidget);
          await tester.pageBack();
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'CareFlowNearestHospitalsCard renders hospital & doctor contact numbers with Call & Copy buttons',
      (tester) async {
        await pumpSized(
          tester,
          const Scaffold(
            body: CareFlowNearestHospitalsCard(
              hospitals: [
                {
                  'name': 'City Care Hospital',
                  'city': 'Hyderabad',
                  'phone': '04011122233',
                  'doctor_name': 'Dr. Venkat',
                  'doctor_phone': '9876500000',
                },
              ],
            ),
          ),
          const Size(360, 800),
        );

        expect(find.byKey(const Key('hospital_call_btn_0')), findsOneWidget);
        expect(find.byKey(const Key('hospital_copy_btn_0')), findsOneWidget);
        expect(find.byKey(const Key('doctor_call_btn_0')), findsOneWidget);
        expect(find.text('Doctor: Dr. Venkat (9876500000)'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
