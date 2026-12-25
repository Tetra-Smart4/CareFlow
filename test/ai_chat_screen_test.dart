import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:careflow/screens/patient/ai_assistant/ai_chat_screen.dart';
import 'package:careflow/services/ai_health_service.dart';

class _FakeAiHealthService extends AiHealthService {
  final List<String> deletedMessages = [];
  bool chatThreadDeleted = false;
  String? lastEditedLogId;
  String? lastEditedText;

  @override
  Future<Map<String, dynamic>> sendMessage({
    required String message,
    String? targetDate,
    String? editLogId,
    List<Map<String, String>>? history,
    Map<String, dynamic>? location,
    String language = 'en',
    String detailLevel = 'simple',
  }) async {
    return {
      'mode': 'care_procedure',
      'reply':
          '1. **Rest & Fluids:** Drink plain water.\n2. **Safe Medicine:** Consider [Paracetamol](medicine:Paracetamol).',
      'response':
          '1. **Rest & Fluids:** Drink plain water.\n2. **Safe Medicine:** Consider [Paracetamol](medicine:Paracetamol).',
      'persistence': {'db_saved': true, 'chat_saved': true, 'memory_count': 1},
      'saved_memories': const [
        {'category': 'condition', 'fact_key': 'diabetes', 'fact_value': 'Diabetes'},
      ],
      'saved_log': {'id': editLogId ?? 'log-new', 'created_at': '2026-12-10T09:00:00Z'},
    };
  }

  @override
  Future<Map<String, dynamic>> editAndRegenerateMessage({
    required String logId,
    required String updatedMessage,
    String? targetDate,
    List<Map<String, String>>? history,
    Map<String, dynamic>? location,
    String language = 'en',
    String detailLevel = 'simple',
  }) async {
    lastEditedLogId = logId;
    lastEditedText = updatedMessage;
    return {
      'mode': 'care_procedure',
      'reply':
          '1. **Updated Diabetes Care:** Because diabetes is saved in your health profile, monitor sugar levels closely.\n2. **Relief Step:** Ask a clinic doctor about [Paracetamol](medicine:Paracetamol).',
      'persistence': {'db_saved': true, 'chat_saved': true, 'memory_count': 1},
      'saved_memories': const [
        {'category': 'condition', 'fact_key': 'diabetes', 'fact_value': 'Diabetes'},
      ],
      'saved_log': {'id': logId, 'created_at': '2026-12-10T09:00:00Z'},
    };
  }

  @override
  Future<bool> deleteMessage({
    required String logId,
    String target = 'both',
  }) async {
    deletedMessages.add('$logId:$target');
    return true;
  }

  @override
  Future<bool> deleteChatThread({
    required String patientId,
    String? logDate,
    String? conversationId,
  }) async {
    chatThreadDeleted = true;
    return true;
  }
}

void main() {
  Future<void> pumpSized(
    WidgetTester tester,
    Widget child,
    Size size,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        key: ValueKey('AiChat_${size.width}'),
        home: child,
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 120));
  }

  group('CareFlow AI Responsive UI, Medicine Links, Diagram, Report & Chat Controls', () {
    testWidgets(
      'Renders CareFlow AI labels, footer disclaimer, clickable medicine -> clinics Chrome launch, diagram, report card & Edit/Delete flows on 360x800 and 1280x800',
      (tester) async {
        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          Uri? launchedUri;
          final fakeService = _FakeAiHealthService();

          await pumpSized(
            tester,
            AiChatScreen(
              aiServiceForTesting: fakeService,
              initialLoadingForTesting: false,
              launchUrlForTesting: (uri) async {
                launchedUri = uri;
                return true;
              },
              nearbyClinicsLoaderForTesting: (_) async => const [
                {
                  'id': 'clinic-1',
                  'name': 'City Care Hospital',
                  'clinic_type': 'Hospital',
                  'address': '12 MG Road',
                  'city': 'Bengaluru',
                  'phone': '+91 9800001111',
                },
              ],
              uploadReportForTesting: () async => const {
                'file_name': 'thyroid_test.png',
                'report_type': 'Blood Test',
                'report_date': '2026-12-10',
                'diagnosis': 'Subclinical Hypothyroidism',
                'plain_summary':
                    '1. **Main Finding:** TSH level is slightly high.\n2. **Next Step:** Review with a clinic doctor.',
                'extracted_metrics': [
                  {
                    'name': 'TSH',
                    'value': '6.4',
                    'unit': 'mIU/L',
                    'normal_range': '0.4-4.0 mIU/L',
                    'status': 'High',
                  },
                ],
                'medicines': [
                  {'name': 'Thyronorm', 'dosage': '25 mcg'},
                ],
                'flagged_findings': ['TSH 6.4 mIU/L is High'],
                'persistence': {
                  'storage_saved': true,
                  'db_saved': true,
                  'log_id': 'log-rep-new',
                },
              },
              initialLogsForTesting: const [
                {
                  'id': 'log-1',
                  'raw_message': 'I have fever, what to do?',
                  'ai_reply':
                      '1. **Fever Relief:** Rest well and check your temperature.\n2. **Safe Medicine:** Consider [Dolo 650](medicine:Dolo%20650) after confirming with a doctor.',
                  'created_at': '2026-12-10T08:30:00Z',
                  'care_diagram': {
                    'title': 'Fever Care Diagram',
                    'subtitle': 'Simple 4-step care',
                    'tip': 'Visit a clinic if fever stays above 102°F.',
                    'steps': [
                      {
                        'step': 1,
                        'title': 'Hydrate Well',
                        'caption': 'Drink clean water & ORS',
                        'icon_name': 'water',
                      },
                      {
                        'step': 2,
                        'title': 'Monitor Temp',
                        'caption': 'Check every 6 hours',
                        'icon_name': 'thermometer',
                      },
                    ],
                  },
                },
                {
                  'id': 'log-2',
                  'raw_message': 'Uploaded medical report: blood_test.jpg',
                  'ai_reply':
                      '1. **Main Finding:** Fasting Glucose is mildly elevated.\n2. **Next Step:** Discuss with a CareFlow doctor.',
                  'created_at': '2026-12-10T08:40:00Z',
                  'structured_tags': {
                    'extracted_metrics': [
                      {
                        'name': 'Fasting Glucose',
                        'value': '138',
                        'unit': 'mg/dL',
                        'normal_range': '70-100 mg/dL',
                        'status': 'High',
                      },
                    ],
                    'medicines': [
                      {'name': 'Metformin', 'dosage': '500 mg'},
                    ],
                  },
                },
              ],
            ),
            size,
          );

          // Exact footer disclaimer & CareFlow AI label present
          expect(find.byKey(const Key('careflow_ai_disclaimer')), findsOneWidget);
          expect(
            find.text(
              'CareFlow AI can make mistakes. Check important health info with a doctor.',
            ),
            findsOneWidget,
          );
          expect(find.text('CareFlow AI'), findsWidgets);

          // Visual care diagram renders cleanly
          expect(find.byKey(const Key('care_diagram_card')), findsOneWidget);
          expect(find.text('Fever Care Diagram'), findsOneWidget);

          // Tap clickable medicine link -> opens Nearest Clinics sheet -> launches Google Maps/Chrome
          final medLinkFinder = find.byKey(const Key('med_link_Dolo 650'));
          await tester.ensureVisible(medLinkFinder);
          await tester.tap(medLinkFinder);
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('nearest_clinics_sheet')), findsOneWidget);
          expect(find.text('City Care Hospital'), findsOneWidget);

          await tester.tap(find.byKey(const Key('open_all_chrome_maps_btn')));
          await tester.pumpAndSettle();
          expect(launchedUri, isNotNull);
          expect(launchedUri.toString(), contains('google.com/maps'));

          Navigator.of(tester.element(find.byKey(const Key('nearest_clinics_sheet')))).pop();
          await tester.pumpAndSettle();

          // Edit message flow updates message & regenerates CareFlow AI reply
          await tester.ensureVisible(find.byKey(const Key('edit_msg_0')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('edit_msg_0')));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(const Key('edit_message_field')),
            'I have diabetes and fever',
          );
          await tester.tap(find.byKey(const Key('save_edited_message_btn')));
          await tester.pumpAndSettle();

          expect(fakeService.lastEditedLogId, 'log-1');
          expect(fakeService.lastEditedText, 'I have diabetes and fever');
          expect(find.text('I have diabetes and fever'), findsOneWidget);
          expect(find.text('(edited)'), findsOneWidget);
          expect(find.textContaining('Updated Diabetes Care'), findsOneWidget);

          // Delete individual AI message
          await tester.ensureVisible(find.byKey(const Key('delete_ai_msg_0')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('delete_ai_msg_0')));
          await tester.pumpAndSettle();
          expect(fakeService.deletedMessages, contains('log-1:ai'));
          expect(find.textContaining('Updated Diabetes Care'), findsNothing);
          await tester.drag(find.byType(ListView).first, const Offset(0, 300));
          await tester.pumpAndSettle();
          expect(find.text('I have diabetes and fever'), findsOneWidget);

          // Scroll down to verify uploaded lab report accordion auto-expands abnormal rows & collapses/re-expands cleanly
          await tester.drag(find.byType(ListView).first, const Offset(0, -450));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('report_structured_card')), findsOneWidget);
          expect(find.textContaining('View Full Lab Report Details'), findsWidgets);
          expect(find.textContaining('Ref: 70-100 mg/dL'), findsOneWidget);
          await tester.tap(find.byKey(const Key('toggle_full_report_details_btn')).last);
          await tester.pumpAndSettle();
          expect(find.textContaining('Ref: 70-100 mg/dL'), findsNothing);
          await tester.tap(find.byKey(const Key('toggle_full_report_details_btn')).last);
          await tester.pumpAndSettle();
          expect(find.textContaining('Ref: 70-100 mg/dL'), findsOneWidget);

          // Command bar & uncluttered AppBar checks
          expect(find.byKey(const Key('ai_command_bar')), findsOneWidget);
          expect(find.byKey(const Key('ai_chat_plus_btn')), findsOneWidget);
          expect(find.byKey(const Key('ai_chat_input_field')), findsOneWidget);
          expect(find.text('Ask CareFlow AI anything...'), findsOneWidget);
          expect(find.byKey(const Key('ai_chat_voice_btn')), findsOneWidget);
          expect(find.byKey(const Key('ai_chat_send_btn')), findsOneWidget);
          expect(find.byKey(const Key('ai_appbar_menu_btn')), findsOneWidget);

          // Trigger image/report upload via '+' attachment sheet
          await tester.tap(find.byKey(const Key('ai_chat_plus_btn')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('ai_attachment_sheet')), findsOneWidget);
          expect(find.text('Upload Medical Image / Lab Report'), findsOneWidget);
          expect(find.text('Take Photo'), findsOneWidget);
          expect(find.text('Upload PDF'), findsOneWidget);

          await tester.tap(find.byKey(const Key('attach_upload_image_opt')));
          await tester.pumpAndSettle();
          await tester.drag(find.byType(ListView).first, const Offset(0, -600));
          await tester.pumpAndSettle();
          expect(find.textContaining('Subclinical Hypothyroidism'), findsOneWidget);
          expect(find.textContaining('Ref: 0.4-4.0 mIU/L'), findsOneWidget);
          await tester.tap(find.byKey(const Key('toggle_full_report_details_btn')).last);
          await tester.pumpAndSettle();
          expect(find.textContaining('Ref: 0.4-4.0 mIU/L'), findsNothing);

          // Delete entire chat conversation via AppBar overflow menu
          await tester.tap(find.byKey(const Key('ai_appbar_menu_btn')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('menu_new_chat')), findsOneWidget);
          expect(find.byKey(const Key('menu_chat_history')), findsOneWidget);
          expect(find.byKey(const Key('menu_delete_chat')), findsOneWidget);

          await tester.tap(find.byKey(const Key('menu_delete_chat')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('confirm_delete_chat_btn')));
          await tester.pumpAndSettle();
          expect(find.text('I have diabetes and fever'), findsNothing);
          expect(find.byKey(const Key('ai_daily_welcome_greeting')), findsOneWidget);
        }
      },
    );

    testWidgets(
      'Renders staged image preview chip inside command box and submits to analyzer on 360x800 and 1280x800',
      (tester) async {
        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          final fakeService = _FakeAiHealthService();
          await pumpSized(
            tester,
            AiChatScreen(
              aiServiceForTesting: fakeService,
              initialLoadingForTesting: false,
              initialLogsForTesting: const [],
              initialStagedAttachmentForTesting: const {
                'file_name': 'thyroid_test.png',
                'mime_type': 'image/png',
              },
              uploadReportForTesting: () async => const {
                'file_name': 'thyroid_test.png',
                'report_type': 'Blood Test',
                'report_date': '2026-12-10',
                'diagnosis': 'Subclinical Hypothyroidism',
                'plain_summary':
                    '1. **Main Finding:** TSH is elevated.\n2. **Next Step:** Discuss with doctor.',
                'extracted_metrics': [
                  {
                    'name': 'TSH',
                    'value': '6.4',
                    'unit': 'mIU/L',
                    'normal_range': '0.4-4.0 mIU/L',
                    'status': 'High',
                  },
                ],
                'medicines': [
                  {'name': 'Thyronorm', 'dosage': '25 mcg'},
                ],
                'persistence': {
                  'storage_saved': true,
                  'db_saved': true,
                  'log_id': 'log-rep-staged',
                },
              },
            ),
            size,
          );

          // Image preview chip appears above Ask CareFlow AI... inside command bar
          expect(
            find.byKey(const Key('attached_image_preview_chip')),
            findsOneWidget,
          );
          expect(find.text('thyroid_test.png'), findsOneWidget);
          expect(find.text('Ask CareFlow AI anything...'), findsOneWidget);

          // Send staged attachment cleanly to analyzer
          await tester.tap(find.byKey(const Key('ai_chat_send_btn')));
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('attached_image_preview_chip')),
            findsNothing,
          );
          expect(find.textContaining('Subclinical Hypothyroidism'), findsOneWidget);
          expect(find.textContaining('Ref: 0.4-4.0 mIU/L'), findsOneWidget);
          await tester.tap(find.byKey(const Key('toggle_full_report_details_btn')).last);
          await tester.pumpAndSettle();
          expect(find.textContaining('Ref: 0.4-4.0 mIU/L'), findsNothing);

          // Menu New Chat clears visible screen without deleting remote history
          await tester.tap(find.byKey(const Key('ai_appbar_menu_btn')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('menu_new_chat')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('ai_daily_welcome_greeting')), findsOneWidget);
          expect(fakeService.chatThreadDeleted, isFalse);
        }
      },
    );

    testWidgets(
      'Renders Emergency Action Card with one-tap 108/112, nearest hospital Call & Directions, first-aid steps & caretaker alert on 360x800 and 1280x800',
      (tester) async {
        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          final launchedUris = <Uri>[];
          final fakeService = _EmergencyFakeAiHealthService();

          await pumpSized(
            tester,
            AiChatScreen(
              aiServiceForTesting: fakeService,
              initialLoadingForTesting: false,
              initialLogsForTesting: const [],
              launchUrlForTesting: (uri) async {
                launchedUris.add(uri);
                return true;
              },
            ),
            size,
          );

          await tester.enterText(
            find.byKey(const Key('ai_chat_input_field')),
            'My brother had a road accident and is bleeding',
          );
          await tester.pump();
          await tester.tap(find.byKey(const Key('ai_chat_send_btn')));
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('emergency_action_card')), findsOneWidget);
          expect(
            find.textContaining('Keep the person still'),
            findsWidgets,
          );
          expect(
            find.textContaining('Emergency alert sent to Amma (+919988776655).'),
            findsOneWidget,
          );

          await tester.ensureVisible(
            find.byKey(const Key('emergency_call_108_btn')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('emergency_call_108_btn')));
          await tester.pumpAndSettle();
          expect(launchedUris.last.toString(), 'tel:108');

          await tester.ensureVisible(
            find.byKey(const Key('emergency_call_112_btn')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('emergency_call_112_btn')));
          await tester.pumpAndSettle();
          expect(launchedUris.last.toString(), 'tel:112');

          await tester.ensureVisible(
            find.byKey(const Key('emergency_call_hospital_btn')),
          );
          await tester.tap(find.byKey(const Key('emergency_call_hospital_btn')));
          await tester.pumpAndSettle();
          expect(launchedUris.last.toString(), 'tel:+919876543210');

          await tester.ensureVisible(
            find.byKey(const Key('emergency_maps_hospital_btn')),
          );
          await tester.tap(find.byKey(const Key('emergency_maps_hospital_btn')));
          await tester.pumpAndSettle();
          expect(launchedUris.last.toString(), contains('google.com/maps'));

          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'Enriches emergency fallback when backend omits metadata & shows Nearest Hospitals Card for symptoms across 360x800 and 1280x800',
      (tester) async {
        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          final launchedUris = <Uri>[];
          final fallbackService = _EmergencyFakeAiHealthService()
            ..omitEmergencyFieldsForFallbackTest = true;

          await pumpSized(
            tester,
            AiChatScreen(
              aiServiceForTesting: fallbackService,
              initialLoadingForTesting: false,
              initialLogsForTesting: const [],
              nearbyClinicsLoaderForTesting: (_) async => const [
                {
                  'id': 'hosp-fb',
                  'name': 'City Trauma Clinic',
                  'address': 'Main Road',
                  'city': 'Hyderabad',
                  'phone': '+919000111222',
                  'distance_km': 0.9,
                },
              ],
              launchUrlForTesting: (uri) async {
                launchedUris.add(uri);
                return true;
              },
            ),
            size,
          );

          await tester.enterText(
            find.byKey(const Key('ai_chat_input_field')),
            'Severe chest pain emergency',
          );
          await tester.pump();
          await tester.tap(find.byKey(const Key('ai_chat_send_btn')));
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('emergency_action_card')), findsOneWidget);
          expect(fallbackService.caretakerNotifiedCalled, isTrue);
          expect(find.textContaining('City Trauma Clinic'), findsWidgets);

          // Now verify regular non-emergency symptom shows Nearest Hospitals Card without Emergency Card
          final normalService = _EmergencyFakeAiHealthService();
          await pumpSized(
            tester,
            AiChatScreen(
              aiServiceForTesting: normalService,
              initialLoadingForTesting: false,
              initialLogsForTesting: const [],
              launchUrlForTesting: (uri) async {
                launchedUris.add(uri);
                return true;
              },
            ),
            size,
          );

          await tester.enterText(
            find.byKey(const Key('ai_chat_input_field')),
            'I have throat pain',
          );
          await tester.pump();
          await tester.tap(find.byKey(const Key('ai_chat_send_btn')));
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('emergency_action_card')), findsNothing);
          expect(
            find.byKey(const Key('ai_nearest_hospitals_card')),
            findsOneWidget,
          );

          await tester.ensureVisible(
            find.byKey(const Key('hospital_call_btn_0')),
          );
          await tester.tap(find.byKey(const Key('hospital_call_btn_0')));
          await tester.pumpAndSettle();
          expect(launchedUris.last.toString(), 'tel:+919111222333');

          await tester.ensureVisible(
            find.byKey(const Key('hospital_maps_btn_0')),
          );
          await tester.tap(find.byKey(const Key('hospital_maps_btn_0')));
          await tester.pumpAndSettle();
          expect(launchedUris.last.toString(), contains('google.com/maps'));

          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'Renders full Lab Details, High/Low/Normal metrics with plain meanings, Medicines & Bill items from multimodal vision upload on 360x800 and 1280x800',
      (tester) async {
        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          final fakeService = _EmergencyFakeAiHealthService();
          await pumpSized(
            tester,
            AiChatScreen(
              aiServiceForTesting: fakeService,
              initialLoadingForTesting: false,
              initialLogsForTesting: const [],
              initialStagedAttachmentForTesting: const {
                'file_name': 'apollo_cbc_bill.png',
                'mime_type': 'image/png',
              },
              uploadReportForTesting: () async => const {
                'file_name': 'apollo_cbc_bill.png',
                'report_type': 'Blood Test',
                'report_date': '2026-12-10',
                'lab_name': 'Apollo Diagnostics',
                'diagnosis': 'Mild low red blood cells (Anemia) and high blood sugar',
                'plain_summary':
                    '1. **Document & Lab / Clinic Details:** Center / Lab: Apollo Diagnostics • Date: 2026-12-10 • Patient: Ravi Kumar\n\n'
                    '2. **Complete Test / Item Breakdown (High, Low & Normal):**\n'
                    '- **Hemoglobin:** 9.8 g/dL — **LOW** (Normal range: 13.0 - 17.0) — Your blood carries slightly less oxygen, which can make you feel tired.\n'
                    '- **Fasting Blood Sugar:** 168 mg/dL — **HIGH** (Normal range: 70 - 100) — Blood sugar is higher than normal.\n'
                    '- **Platelets:** 240 x10^3/uL — **Normal** (Normal range: 150 - 450) — Platelets that help stop bleeding look healthy.\n\n'
                    '3. **Simple Home Care & Next Steps:** Drink clean water and show this report to [Nearest Clinics & Hospitals](clinic:search).',
                'document_meta': {
                  'lab_name': 'Apollo Diagnostics',
                  'report_date': '2026-12-10',
                  'lab_number': 'LAB-8821',
                  'patient_name': 'Ravi Kumar',
                  'referred_by': 'Dr. Venkat',
                  'bill_no': 'INV-902',
                  'total_amount': '₹1,450',
                },
                'extracted_metrics': [
                  {
                    'name': 'Hemoglobin',
                    'value': '9.8',
                    'unit': 'g/dL',
                    'normal_range': '13.0 - 17.0',
                    'status': 'LOW',
                    'simple_meaning': 'Your blood carries slightly less oxygen.',
                  },
                  {
                    'name': 'Fasting Blood Sugar',
                    'value': '168',
                    'unit': 'mg/dL',
                    'normal_range': '70 - 100',
                    'status': 'HIGH',
                    'simple_meaning': 'Blood sugar is higher than normal.',
                  },
                  {
                    'name': 'Platelets',
                    'value': '240',
                    'unit': 'x10^3/uL',
                    'normal_range': '150 - 450',
                    'status': 'Normal',
                    'simple_meaning': 'Clotting cells look healthy.',
                  },
                ],
                'medicines': [
                  {
                    'name': 'Metformin',
                    'dosage': '500 mg',
                    'timing': 'After Food',
                    'duration': '30 Days',
                    'simple_purpose': 'Helps keep blood sugar steady.',
                  },
                ],
                'bill_items': [
                  {
                    'description': 'CBC & Fasting Sugar Panel',
                    'amount': '₹1,450',
                  },
                ],
                'total_amount': '₹1,450',
                'persistence': {
                  'storage_saved': true,
                  'db_saved': true,
                  'log_id': 'log-vision-1',
                },
              },
            ),
            size,
          );

          await tester.tap(find.byKey(const Key('ai_chat_send_btn')));
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('report_structured_card')), findsOneWidget);
          expect(find.text('View Full Lab Report Details (3 tests)'), findsOneWidget);
          expect(find.text('2 Flagged'), findsOneWidget);
          // Abnormal rows auto-expand by default in Phase 2 so flagged values are visible immediately.
          expect(find.textContaining('Ref: 13.0 - 17.0'), findsOneWidget);
          await tester.ensureVisible(
            find.byKey(const Key('toggle_full_report_details_btn')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('toggle_full_report_details_btn')));
          await tester.pumpAndSettle();
          expect(find.textContaining('Ref: 13.0 - 17.0'), findsNothing);
          await tester.tap(find.byKey(const Key('toggle_full_report_details_btn')));
          await tester.pumpAndSettle();
          expect(find.textContaining('Document & Clinic Details'), findsOneWidget);
          expect(find.textContaining('Apollo Diagnostics'), findsWidgets);
          expect(find.textContaining('LAB-8821'), findsOneWidget);
          expect(find.textContaining('Ravi Kumar'), findsWidgets);
          expect(find.textContaining('Dr. Venkat'), findsOneWidget);
          expect(find.textContaining('Hemoglobin'), findsWidgets);
          expect(find.textContaining('Fasting Blood Sugar'), findsWidgets);
          expect(find.textContaining('Platelets'), findsWidgets);
          expect(find.textContaining('Ref: 13.0 - 17.0'), findsOneWidget);
          expect(find.textContaining('Metformin (500 mg • After Food • 30 Days)'), findsOneWidget);
          expect(find.textContaining('₹1,450'), findsWidgets);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'Displays uploaded image preview inside user bubble with tap-to-zoom viewer and handles 503 Retry Reading Report flow on 360x800 and 1280x800',
      (tester) async {
        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          var uploadAttempts = 0;
          final fakeService = _EmergencyFakeAiHealthService();

          await pumpSized(
            tester,
            AiChatScreen(
              aiServiceForTesting: fakeService,
              initialLoadingForTesting: false,
              initialLogsForTesting: const [],
              initialStagedAttachmentForTesting: const {
                'file_name': 'blood_report_photo.png',
                'mime_type': 'image/png',
              },
              uploadReportForTesting: () async {
                uploadAttempts++;
                if (uploadAttempts == 1) {
                  return const {
                    'id': 'ext-503',
                    'report_id': 'rep-503',
                    'file_name': 'blood_report_photo.png',
                    'storage_path': 'u1/blood_report_photo.png',
                    'mime_type': 'image/png',
                    'report_type': 'Medical Document',
                    'report_date': '2026-12-10',
                    'retryable': true,
                    'plain_summary':
                        '1. **Document & Lab / Clinic Details:** "blood_report_photo.png" (2026-12-10) was saved safely in your CareFlow Storage.\n\n'
                        '2. **Complete Test / Item Breakdown (High, Low & Normal):** Our AI reader is experiencing very high demand right now, so it could not finish reading the document yet.\n\n'
                        '3. **Simple Home Care & Next Steps:** Tap **Retry Reading Report** below in a few seconds so CareFlow AI can read it automatically.',
                    'persistence': {
                      'storage_saved': true,
                      'db_saved': true,
                      'report_id': 'rep-503',
                      'extraction_id': 'ext-503',
                      'log_id': 'log-503',
                      'retryable': true,
                    },
                  };
                }
                return const {
                  'id': 'ext-503',
                  'report_id': 'rep-503',
                  'file_name': 'blood_report_photo.png',
                  'storage_path': 'u1/blood_report_photo.png',
                  'mime_type': 'image/png',
                  'report_type': 'Blood Test',
                  'report_date': '2026-12-10',
                  'lab_name': 'City Lab',
                  'retryable': false,
                  'plain_summary':
                      '1. **Document & Lab / Clinic Details:** Center / Lab: City Lab • Date: 2026-12-10\n\n'
                      '2. **Complete Test / Item Breakdown (High, Low & Normal):**\n'
                      '- **Hemoglobin:** 13.8 g/dL — **Normal** (Normal range: 13.0 - 17.0) — Oxygen level in blood looks healthy.\n\n'
                      '3. **Simple Home Care & Next Steps:** Stay hydrated and discuss with [Nearest Clinics & Hospitals](clinic:search).',
                  'extracted_metrics': [
                    {
                      'name': 'Hemoglobin',
                      'value': '13.8',
                      'unit': 'g/dL',
                      'normal_range': '13.0 - 17.0',
                      'status': 'Normal',
                      'simple_meaning': 'Oxygen level in blood looks healthy.',
                    },
                  ],
                  'persistence': {
                    'storage_saved': true,
                    'db_saved': true,
                    'report_id': 'rep-503',
                    'extraction_id': 'ext-503',
                    'log_id': 'log-503',
                    'retryable': false,
                  },
                };
              },
            ),
            size,
          );

          await tester.tap(find.byKey(const Key('ai_chat_send_btn')));
          await tester.pumpAndSettle();

          // Actual uploaded image preview appears inside user bubble (Image.memory)
          expect(find.byKey(const Key('user_uploaded_image_0')), findsOneWidget);
          expect(find.text('Tap to zoom'), findsOneWidget);

          // Ensure no raw JSON 503 dump is visible and Retry Reading Report button renders
          expect(find.textContaining('"code": 503'), findsNothing);
          expect(find.byKey(const Key('retry_reading_report_btn_0')), findsOneWidget);

          // Tap user bubble image to open full-screen zoom viewer
          await tester.ensureVisible(find.byKey(const Key('user_uploaded_image_0')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('user_uploaded_image_0')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('fullscreen_image_viewer')), findsOneWidget);
          expect(find.byType(InteractiveViewer), findsOneWidget);
          await tester.tap(find.byKey(const Key('close_fullscreen_image_btn')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('fullscreen_image_viewer')), findsNothing);

          // Tap Retry Reading Report to recover cleanly in place
          await tester.ensureVisible(
            find.byKey(const Key('retry_reading_report_btn_0')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('retry_reading_report_btn_0')));
          await tester.pumpAndSettle();

          expect(uploadAttempts, 2);
          expect(find.byKey(const Key('retry_reading_report_btn_0')), findsNothing);
          expect(find.byKey(const Key('user_uploaded_image_0')), findsOneWidget);
          expect(find.textContaining('Hemoglobin'), findsWidgets);

          // Also verify reloaded history log with image_url renders user image bubble
          await pumpSized(
            tester,
            AiChatScreen(
              aiServiceForTesting: fakeService,
              initialLoadingForTesting: false,
              initialLogsForTesting: const [
                {
                  'id': 'log-hist-img',
                  'raw_message': 'Uploaded medical report: saved_scan.png',
                  'ai_reply': '1. **Document & Lab / Clinic Details:** Saved Lab scan.',
                  'structured_tags': {
                    'storage_path': 'u1/saved_scan.png',
                    'image_url': 'https://example.com/saved_scan.png',
                    'mime_type': 'image/png',
                    'file_name': 'saved_scan.png',
                  },
                  'created_at': '2026-12-10T09:00:00Z',
                },
              ],
            ),
            size,
          );
          expect(find.byKey(const Key('user_uploaded_image_0')), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'Follow-up food/diet question answers directly with Foods To Take & Avoid without Nearest Clinics clutter across 360x800 and 1280x800',
      (tester) async {
        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          final fakeService = _EmergencyFakeAiHealthService();
          await pumpSized(
            tester,
            AiChatScreen(
              aiServiceForTesting: fakeService,
              initialLoadingForTesting: false,
              initialLogsForTesting: const [],
            ),
            size,
          );

          await tester.enterText(
            find.byKey(const Key('ai_chat_input_field')),
            'so what should I take food and anything',
          );
          await tester.pump();
          await tester.tap(find.byKey(const Key('ai_chat_send_btn')));
          await tester.pumpAndSettle();

          expect(find.textContaining('Foods & Drinks To Take:'), findsOneWidget);
          expect(find.textContaining('Foods & Habits To Avoid:'), findsOneWidget);
          expect(find.byKey(const Key('ai_nearest_hospitals_card')), findsNothing);
          expect(find.textContaining('Nearest Clinics & Hospitals'), findsNothing);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'Periods/menstruation query renders reassuring 5th-grade comfort steps without false trauma emergency card on 360x800 and 1280x800',
      (tester) async {
        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          final fakeService = _EmergencyFakeAiHealthService();
          await pumpSized(
            tester,
            AiChatScreen(
              aiServiceForTesting: fakeService,
              initialLoadingForTesting: false,
              initialLogsForTesting: const [],
            ),
            size,
          );

          await tester.enterText(
            find.byKey(const Key('ai_chat_input_field')),
            'I got period bleeding and cramps what to do',
          );
          await tester.pump();
          await tester.tap(find.byKey(const Key('ai_chat_send_btn')));
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('emergency_action_card')), findsNothing);
          expect(find.textContaining('clean sanitary pad'), findsOneWidget);
          expect(find.textContaining('warm water bag'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'Enforces first-person-only Logged Health Details & Verified badges and renders 4-section Say What About Me summary on 360x800 and 1280x800',
      (tester) async {
        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          final fakeService = _EmergencyFakeAiHealthService();
          await pumpSized(
            tester,
            AiChatScreen(
              aiServiceForTesting: fakeService,
              initialLoadingForTesting: false,
              initialLogsForTesting: const [],
            ),
            size,
          );

          // 1. Third-person query ("my sister got...") must answer helpfully in 5th-grade words
          // and MUST hide Logged Health Details / Verified & Saved badges even if tags appear.
          await tester.enterText(
            find.byKey(const Key('ai_chat_input_field')),
            'my sister got periods and stomach pain',
          );
          await tester.pump();
          await tester.tap(find.byKey(const Key('ai_chat_send_btn')));
          await tester.pumpAndSettle();

          expect(find.textContaining('clean sanitary pad'), findsOneWidget);
          expect(find.text('Logged Health Details'), findsNothing);
          expect(find.text('Verified & Saved to Health Timeline'), findsNothing);
          expect(find.textContaining('Saved to health profile:'), findsNothing);
          expect(tester.takeException(), isNull);

          // 2. First-person health report ("I have cold and fever today") keeps chat UI clean
          // without technical status badges like Logged Health Details or Verified & Saved.
          await tester.enterText(
            find.byKey(const Key('ai_chat_input_field')),
            'I have cold and fever today',
          );
          await tester.pump();
          await tester.tap(find.byKey(const Key('ai_chat_send_btn')));
          await tester.pumpAndSettle();

          await tester.drag(find.byType(ListView).first, const Offset(0, -500));
          await tester.pumpAndSettle();

          expect(find.text('Logged Health Details'), findsNothing);
          expect(find.text('Verified & Saved to Health Timeline'), findsNothing);
          expect(find.textContaining('Saved to health profile:'), findsNothing);
          expect(tester.takeException(), isNull);

          // 3. Holistic personal summary ("say what about me") synthesizes all 4 sections
          // using verified first-person DB records (excluding sister query).
          await tester.enterText(
            find.byKey(const Key('ai_chat_input_field')),
            'say what about me',
          );
          await tester.pump();
          await tester.tap(find.byKey(const Key('ai_chat_send_btn')));
          await tester.pumpAndSettle();

          await tester.drag(find.byType(ListView).first, const Offset(0, -700));
          await tester.pumpAndSettle();

          expect(
            find.textContaining('Your Saved Conditions & Recent Symptoms:'),
            findsOneWidget,
          );
          expect(
            find.textContaining('Your Lab Reports & Key Numbers:'),
            findsOneWidget,
          );
          expect(
            find.textContaining('Your Active Medicines & Doctor Visits:'),
            findsOneWidget,
          );
          expect(
            find.textContaining('Simple Daily Advice For You:'),
            findsOneWidget,
          );
          expect(find.textContaining('City Diagnostics'), findsWidgets);
          expect(find.textContaining('Metformin'), findsWidgets);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'Save Failed Retry re-invokes CareFlow AI in place, renders real response & clears Save Failed badge on 360x800 and 1280x800',
      (tester) async {
        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          final fakeService = _EmergencyFakeAiHealthService()
            ..failSummaryAttemptCount = 1;
          await pumpSized(
            tester,
            AiChatScreen(
              aiServiceForTesting: fakeService,
              initialLoadingForTesting: false,
              initialLogsForTesting: const [],
            ),
            size,
          );

          await tester.enterText(
            find.byKey(const Key('ai_chat_input_field')),
            'say what about me',
          );
          await tester.pump();
          await tester.tap(find.byKey(const Key('ai_chat_send_btn')));
          await tester.pumpAndSettle();

          // Failed first attempt shows friendly timeout note and Save Failed + Retry
          expect(
            find.textContaining('taking a little extra time right now'),
            findsOneWidget,
          );
          expect(find.text('Save Failed'), findsOneWidget);
          expect(
            find.byKey(const Key('retry_failed_msg_btn_0')),
            findsOneWidget,
          );
          expect(fakeService.sendCallCount, equals(1));

          // Tapping Retry replaces the error bubble IN PLACE (still only 1 user message)
          await tester.ensureVisible(
            find.byKey(const Key('retry_failed_msg_btn_0')),
          );
          await tester.tap(find.byKey(const Key('retry_failed_msg_btn_0')));
          await tester.pumpAndSettle();

          expect(fakeService.sendCallCount, equals(2));
          expect(find.text('say what about me'), findsOneWidget);
          expect(
            find.textContaining('taking a little extra time right now'),
            findsNothing,
          );
          expect(find.text('Save Failed'), findsNothing);
          expect(
            find.byKey(const Key('retry_failed_msg_btn_0')),
            findsNothing,
          );
          expect(
            find.textContaining('Your Saved Conditions & Recent Symptoms:'),
            findsOneWidget,
          );
          expect(find.textContaining('City Diagnostics'), findsWidgets);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'say about me renders instant local summary from loaded logs when service fails on 360x800 and 1280x800',
      (tester) async {
        for (final size in const [Size(360, 800), Size(1280, 800)]) {
          final fakeService = _EmergencyFakeAiHealthService()
            ..useLocalFallbackOnThrow = true;
          await pumpSized(
            tester,
            AiChatScreen(
              aiServiceForTesting: fakeService,
              initialLoadingForTesting: false,
              initialLogsForTesting: const [
                {
                  'id': 'log-third-sister',
                  'raw_message': 'my sister got stomach pain',
                  'ai_reply': 'Help her rest safely.',
                  'person_scope': 'third_person',
                  'structured_tags': {
                    'is_third_person': true,
                    'symptoms': ['Stomach Pain'],
                  },
                },
                {
                  'id': 'log-first-cold',
                  'raw_message': 'I have cold today',
                  'ai_reply': 'Drink warm water.',
                  'person_scope': 'first_person',
                  'structured_tags': {
                    'is_third_person': false,
                    'symptoms': ['Cold'],
                  },
                },
                {
                  'id': 'log-report-cbc',
                  'raw_message': 'Uploaded blood_report.png',
                  'ai_reply': 'Your platelets are slightly low.',
                  'structured_tags': {
                    'lab_name': 'City Diagnostics',
                    'report_type': 'Blood Test',
                    'report_date': '2026-12-10',
                    'extracted_metrics': [
                      {
                        'test_name': 'Platelets',
                        'result': '1,32,000',
                        'unit': '/cumm',
                        'flag': 'LOW',
                      },
                    ],
                  },
                },
              ],
            ),
            size,
          );

          await tester.enterText(
            find.byKey(const Key('ai_chat_input_field')),
            'say about me',
          );
          await tester.pump();
          await tester.tap(find.byKey(const Key('ai_chat_send_btn')));
          await tester.pumpAndSettle();

          expect(
            find.textContaining('taking a little extra time right now'),
            findsNothing,
          );
          expect(find.text('Save Failed'), findsNothing);
          expect(
            find.textContaining('Your Saved Conditions & Recent Symptoms:'),
            findsOneWidget,
          );
          expect(
            find.textContaining('Recent first-person symptoms: Cold'),
            findsOneWidget,
          );
          expect(find.textContaining('Stomach Pain'), findsNothing);
          expect(find.textContaining('City Diagnostics'), findsWidgets);
          expect(find.textContaining('Platelets is LOW'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );
  });
}

class _EmergencyFakeAiHealthService extends AiHealthService {
  bool caretakerNotifiedCalled = false;
  bool omitEmergencyFieldsForFallbackTest = false;
  bool useLocalFallbackOnThrow = false;
  int failSummaryAttemptCount = 0;
  int sendCallCount = 0;

  @override
  Future<List<Map<String, dynamic>>> loadLogs({
    required String patientId,
    String? logDate,
  }) async =>
      const [];

  @override
  Future<List<Map<String, dynamic>>> fetchNearbyClinics({
    String? specialtyHint,
  }) async =>
      const [];

  @override
  Future<Map<String, dynamic>> notifyEmergencyContactIfConfigured({
    required String emergencyMessage,
  }) async {
    caretakerNotifiedCalled = true;
    return const {
      'notified': true,
      'caretaker_name': 'Amma',
      'caretaker_phone': '+919988776655',
    };
  }

  @override
  Future<Map<String, dynamic>> sendMessage({
    required String message,
    String? targetDate,
    String? editLogId,
    List<Map<String, String>>? history,
    Map<String, dynamic>? location,
    String language = 'en',
    String detailLevel = 'simple',
  }) async {
    sendCallCount++;
    final lower = message.toLowerCase();
    if (omitEmergencyFieldsForFallbackTest) {
      return {
        'mode': 'emergency',
        'reply':
            '1. **What To Do First:** Please stay calm and get medical help fast.\n2. **Simple First Aid Steps:**\n1. Sit down safely.\n2. Call 108 now.',
        'log_to_timeline': false,
        'persistence': {'db_saved': true, 'chat_saved': true},
        'saved_log': {
          'id': 'log-emg-fallback',
          'created_at': '2026-12-10T11:00:00Z',
        },
      };
    }
    if (useLocalFallbackOnThrow) {
      throw Exception('Simulated network timeout');
    }
    if (lower.contains('about me') ||
        lower.contains('overall health') ||
        lower.contains('what did i get')) {
      if (failSummaryAttemptCount > 0) {
        failSummaryAttemptCount--;
        return {
          'intent': 'general_question',
          'reply':
              'CareFlow AI is taking a little extra time right now. Please try sending your question again in a moment.',
          'is_error': true,
          'retryable': true,
          'error_status': 408,
          'persistence': {'db_saved': false, 'chat_saved': false},
        };
      }
      return {
        'mode': 'history_recall',
        'person_scope': 'first_person',
        'reply':
            '1. **Your Saved Conditions & Recent Symptoms:** Saved conditions: **Diabetes**. Recent symptoms logged: Common Cold (today).\n\n'
            '2. **Your Lab Reports & Key Numbers:** Latest **Blood Test** from **City Diagnostics** (2026-12-10): **Hemoglobin** is **HIGH** (17.2 g/dL); **Platelets** is **LOW** (1,32,000). All other 13 counts are normal.\n\n'
            '3. **Your Active Medicines & Doctor Visits:** Active medicines: [Metformin](medicine:Metformin) (500 mg). Last visit with **Dr. Venkat** for Viral Fever.\n\n'
            '4. **Simple Daily Advice For You:** Drink 8 to 10 glasses of water daily, eat papaya and greens, and share your lab values at [Nearest Clinics & Hospitals](clinic:search).',
        'log_to_timeline': false,
        'persistence': {'db_saved': true, 'chat_saved': true},
        'saved_log': {
          'id': 'log-summary-1',
          'created_at': '2026-12-10T11:15:00Z',
        },
      };
    }

    if (lower.contains('sister') ||
        lower.contains('one girl') ||
        lower.contains('my friend')) {
      return {
        'mode': 'care_procedure',
        'person_scope': 'third_person',
        'reply':
            '1. **What To Do First:** Period cramps are common—help her stay comfortable and warm.\n\n'
            '2. **Simple Care & Comfort Steps:**\n- Make sure she uses a clean sanitary pad or cup and changes it every 4 to 6 hours.\n- Place a warm water bag gently on her lower tummy.\n\n'
            '3. **When To Ask a Doctor:** Visit a clinic only if bleeding is very heavy or pain feels unbearable.',
        'is_emergency': false,
        'log_to_timeline': false,
        // Intentionally supply leaked fields to assert AiChatScreen suppresses badges for third_person
        'structured_tags': {
          'person_scope': 'third_person',
          'is_timeline_event': false,
          'symptoms': ['Periods'],
          'severity': 'mild',
        },
        'saved_memories': [
          {
            'category': 'symptom',
            'fact_key': 'recent_periods',
            'fact_value': 'Periods',
          },
        ],
        'persistence': {
          'db_saved': true,
          'chat_saved': true,
          'log_saved': true,
          'memory_count': 1,
        },
        'saved_log': {
          'id': 'log-third-1',
          'created_at': '2026-12-10T11:08:00Z',
        },
      };
    }

    if (lower.contains('cold and fever')) {
      return {
        'mode': 'health_update',
        'person_scope': 'first_person',
        'reply':
            '1. **What To Do First:** Rest in a cool room and sip warm water.\n\n'
            '2. **Simple First Aid Steps:**\n- Gargle with warm salt water.\n- Ask a doctor about [Dolo 650](medicine:Dolo%20650).\n\n'
            '3. **Nearest Hospitals & Direct Contact:** Visit a clinic if fever lasts over 2 days.',
        'is_emergency': false,
        'log_to_timeline': true,
        'structured_tags': {
          'person_scope': 'first_person',
          'is_timeline_event': true,
          'symptoms': ['Cold', 'Fever'],
          'severity': 'moderate',
        },
        'saved_memories': [
          {
            'category': 'symptom',
            'fact_key': 'recent_cold',
            'fact_value': 'Common Cold',
          },
        ],
        'persistence': {
          'db_saved': true,
          'chat_saved': true,
          'log_saved': true,
          'memory_count': 1,
        },
        'saved_log': {
          'id': 'log-first-1',
          'created_at': '2026-12-10T11:10:00Z',
        },
      };
    }

    if (lower.contains('period') ||
        lower.contains('menstruat') ||
        lower.contains('cramp')) {
      return {
        'mode': 'care_procedure',
        'reply':
            '1. **What To Do First:** Having your period can bring tummy cramps, back ache, or tired feelings—this is common and manageable at home.\n\n'
            '2. **Simple Care & Comfort Steps:**\n- Use a clean sanitary pad or cup and change it every 4 to 6 hours.\n- Place a warm water bag gently on your lower tummy for 15 minutes.\n- Drink warm water and eat dates, spinach, or dal.\n\n'
            '3. **When To Ask a Doctor:** Visit a clinic only if bleeding is very heavy or pain is unbearable.',
        'is_emergency': false,
        'log_to_timeline': true,
        'persistence': {'db_saved': true, 'chat_saved': true},
        'saved_log': {
          'id': 'log-period-1',
          'created_at': '2026-12-10T11:07:00Z',
        },
      };
    }

    if (lower.contains('accident') || lower.contains('bleeding')) {
      return {
        'mode': 'emergency',
        'reply':
            '1. **What To Do First:** Call 108 right away for an ambulance. Keep the person safe.\n2. **Simple First Aid Steps:**\n1. Keep the person still away from traffic.\n2. Press a clean cloth firmly on bleeding wounds.\n3. **Nearest Hospitals & Direct Contact:** Tap a button above to call or get directions.',
        'is_emergency': true,
        'emergency_info': {
          'ambulance_number': '108',
          'helpline_number': '112',
          'first_aid_steps': [
            '1. Keep the person still and safe away from traffic.',
            '2. Press a clean cloth firmly on any bleeding wound.',
            '3. Do not give water or food if they cannot wake up.',
          ],
          'caretaker_notified': true,
          'caretaker_name': 'Amma',
          'caretaker_phone': '+919988776655',
        },
        'nearby_hospitals': [
          {
            'id': 'hosp-1',
            'name': 'Apollo Emergency Hospital',
            'address': 'Road No 1',
            'city': 'Hyderabad',
            'phone': '+919876543210',
            'distance_km': 1.2,
            'latitude': 17.43,
            'longitude': 78.41,
          },
        ],
        'log_to_timeline': false,
        'persistence': {'db_saved': true, 'chat_saved': true},
        'saved_log': {
          'id': 'log-emg-1',
          'created_at': '2026-12-10T11:00:00Z',
        },
      };
    }

    if (lower.contains('food') || lower.contains('eat') || lower.contains('diet')) {
      return {
        'mode': 'general_question',
        'reply':
            '1. **Foods & Drinks To Take:**\n- Plenty of clean water (8-10 glasses daily), fresh papaya, pomegranate, and warm dal soup.\n\n'
            '2. **Foods & Habits To Avoid:**\n- Skip oily junk snacks, sugary drinks, and unprescribed painkillers.\n\n'
            '3. **Why This Helps:** Gentle home meals and water support blood platelets and smooth recovery.',
        'is_emergency': false,
        'log_to_timeline': false,
        'persistence': {'db_saved': true, 'chat_saved': true},
        'saved_log': {
          'id': 'log-food-1',
          'created_at': '2026-12-10T11:06:00Z',
        },
      };
    }

    return {
      'mode': 'care_procedure',
      'reply':
          '1. **What To Do First:** Rest and drink warm water for your sore throat.\n2. **Simple First Aid Steps:**\n1. Gargle gently with warm salt water.\n2. Take [Dolo 650](medicine:Dolo%20650) only after confirming with a doctor.\n3. **Nearest Hospitals & Direct Contact:** You can call or visit the nearby clinics below.',
      'is_emergency': false,
      'nearby_hospitals': [
        {
          'id': 'clinic-1',
          'name': 'Jntu Care Clinic',
          'address': 'Kukatpally',
          'city': 'Hyderabad',
          'phone': '+919111222333',
          'distance_km': 0.8,
        },
      ],
      'log_to_timeline': false,
      'persistence': {'db_saved': true, 'chat_saved': true},
      'saved_log': {
        'id': 'log-sym-1',
        'created_at': '2026-12-10T11:05:00Z',
      },
    };
  }
}
