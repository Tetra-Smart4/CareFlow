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
          expect(find.text('I have diabetes and fever'), findsOneWidget);

          // Scroll down to verify uploaded lab report card with normal range & clickable medicine
          await tester.drag(find.byType(ListView).first, const Offset(0, -450));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('report_structured_card')), findsOneWidget);
          expect(find.textContaining('Ref: 70-100 mg/dL'), findsOneWidget);

          // Command bar & uncluttered AppBar checks
          expect(find.byKey(const Key('ai_command_bar')), findsOneWidget);
          expect(find.byKey(const Key('ai_chat_plus_btn')), findsOneWidget);
          expect(find.byKey(const Key('ai_chat_input_field')), findsOneWidget);
          expect(find.text('Ask CareFlow AI...'), findsOneWidget);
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
          expect(find.text('Chat with CareFlow AI'), findsOneWidget);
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
          expect(find.text('Ask CareFlow AI...'), findsOneWidget);

          // Send staged attachment cleanly to analyzer
          await tester.tap(find.byKey(const Key('ai_chat_send_btn')));
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('attached_image_preview_chip')),
            findsNothing,
          );
          expect(find.textContaining('Subclinical Hypothyroidism'), findsOneWidget);
          expect(find.textContaining('Ref: 0.4-4.0 mIU/L'), findsOneWidget);

          // Menu New Chat clears visible screen without deleting remote history
          await tester.tap(find.byKey(const Key('ai_appbar_menu_btn')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('menu_new_chat')));
          await tester.pumpAndSettle();
          expect(find.text('Chat with CareFlow AI'), findsOneWidget);
          expect(fakeService.chatThreadDeleted, isFalse);
        }
      },
    );
  });
}
