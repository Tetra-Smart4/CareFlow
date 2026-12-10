import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:careflow/repositories/ai_daily_log_repository.dart';
import 'package:careflow/repositories/report_extraction_repository.dart';
import 'package:careflow/services/report_analysis_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('ReportAnalysisService.normalizeMimeType', () {
    test('detects PNG, JPEG, PDF, and WEBP from file magic bytes', () {
      expect(
        ReportAnalysisService.normalizeMimeType(
          'application/octet-stream',
          'unknown.bin',
          Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A]),
        ),
        equals('image/png'),
      );

      expect(
        ReportAnalysisService.normalizeMimeType(
          'image/jpg',
          'photo.jpg',
          Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]),
        ),
        equals('image/jpeg'),
      );

      expect(
        ReportAnalysisService.normalizeMimeType(
          'application/octet-stream',
          'scan.dat',
          Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 0x2D, 0x31]),
        ),
        equals('application/pdf'),
      );

      expect(
        ReportAnalysisService.normalizeMimeType(
          'application/octet-stream',
          'rx.webp',
          Uint8List.fromList([
            0x52, 0x49, 0x46, 0x46, 0x00, 0x00, 0x00, 0x00,
            0x57, 0x45, 0x42, 0x50,
          ]),
        ),
        equals('image/webp'),
      );
    });

    test('normalizes image/jpg and extensions cleanly without magic bytes', () {
      expect(
        ReportAnalysisService.normalizeMimeType(
          'image/jpg',
          'report.JPG',
          Uint8List.fromList([1, 2, 3]),
        ),
        equals('image/jpeg'),
      );
      expect(
        ReportAnalysisService.normalizeMimeType(
          '',
          'prescription.png',
          Uint8List.fromList([1, 2, 3]),
        ),
        equals('image/png'),
      );
      expect(
        ReportAnalysisService.normalizeMimeType(
          '',
          'lab_summary.pdf',
          Uint8List.fromList([1, 2, 3]),
        ),
        equals('application/pdf'),
      );
    });
  });

  group('ReportExtractionRepository payload & retryable handling', () {
    test(
      'sends base64, normalized mimeType, storage_path/file_path, signed_url, and propagates retryable metadata',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        final requests = <String>[];
        Map<String, dynamic>? edgeBody;
        var invokeCount = 0;

        server.listen((HttpRequest req) async {
          requests.add('${req.method} ${req.uri.path}');
          final bodyBytes = await req.fold<List<int>>(
            <int>[],
            (acc, chunk) => acc..addAll(chunk),
          );
          req.response.headers.contentType = ContentType.json;

          if (req.uri.path.contains('/storage/v1/object/sign/')) {
            req.response.statusCode = 200;
            req.response.write(jsonEncode({
              'signedURL': '/object/sign/careflow-reports/pat-1/test.png?token=abc',
            }));
          } else if (req.uri.path.contains('/storage/v1/object/')) {
            req.response.statusCode = 200;
            req.response.write(jsonEncode({'Key': 'careflow-reports/pat-1/test.png'}));
          } else if (req.uri.path.contains('/functions/v1/careflow-analyze-report')) {
            invokeCount++;
            final raw = utf8.decode(bodyBytes);
            edgeBody = jsonDecode(raw) as Map<String, dynamic>;
            req.response.statusCode = 200;
            req.response.write(jsonEncode({
              'success': true,
              'retryable': invokeCount == 1,
              'storage_path': edgeBody?['storage_path'],
              'mime_type': edgeBody?['mime_type'],
              'file_url': 'http://127.0.0.1:${server.port}/signed.png',
              'image_url': 'http://127.0.0.1:${server.port}/signed.png',
              'extraction': {
                'id': 'ext-1',
                'report_id': 'rep-1',
                'file_name': 'blood_test.png',
                'plain_summary': invokeCount == 1
                    ? 'High demand retryable notice'
                    : '1. **Document & Lab / Clinic Details:** Apollo Lab',
                'retryable': invokeCount == 1,
              },
              'persistence': {
                'storage_saved': true,
                'db_saved': true,
                'report_id': 'rep-1',
                'extraction_id': 'ext-1',
                'log_id': 'log-1',
                'retryable': invokeCount == 1,
              },
            }));
          } else {
            req.response.statusCode = 200;
            req.response.write(jsonEncode({}));
          }
          await req.response.close();
        });

        final client = SupabaseClient(
          'http://127.0.0.1:${server.port}',
          'sb_publishable_test_key',
          accessToken: () async => 'user_jwt_token_123',
        );
        addTearDown(client.dispose);

        final repo = ReportExtractionRepository(clientOverride: client);
        final pngBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2]);

        // Initial upload -> returns retryable: true
        final res1 = await repo.uploadAndAnalyzeReport(
          patientId: 'pat-1',
          fileName: 'blood_test.png',
          bytes: pngBytes,
          mimeType: 'application/octet-stream',
          userNote: 'Check hemoglobin',
        );

        expect(edgeBody?['mime_type'], equals('image/png'));
        expect(edgeBody?['file_base64'], equals(base64Encode(pngBytes)));
        expect(edgeBody?['storage_path'], equals(edgeBody?['file_path']));
        expect(edgeBody?['signed_url'], isNotEmpty);
        expect(edgeBody?['user_note'], equals('Check hemoglobin'));
        expect(res1['retryable'], isTrue);
        expect(res1['image_url'], isNotEmpty);

        // Retry with existing storage_path -> updates cleanly in place without re-uploading storage
        final res2 = await repo.uploadAndAnalyzeReport(
          patientId: 'pat-1',
          fileName: 'blood_test.png',
          bytes: Uint8List(0),
          mimeType: 'image/png',
          existingStoragePath: 'pat-1/existing_blood_test.png',
          retryReportId: 'rep-1',
          retryExtractionId: 'ext-1',
          retryLogId: 'log-1',
        );

        expect(edgeBody?['storage_path'], equals('pat-1/existing_blood_test.png'));
        expect(edgeBody?['retry_report_id'], equals('rep-1'));
        expect(edgeBody?['retry_extraction_id'], equals('ext-1'));
        expect(edgeBody?['retry_log_id'], equals('log-1'));
        expect(res2['retryable'], isFalse);
      },
    );

    test(
      'AiDailyLogRepository.listLogs hydrates fresh signed image_url on reloaded uploaded reports',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        server.listen((HttpRequest req) async {
          await req.drain<void>();
          req.response.headers.contentType = ContentType.json;
          req.response.statusCode = 200;

          if (req.uri.path.contains('/rest/v1/careflow_ai_daily_logs')) {
            req.response.write(jsonEncode([
              {
                'id': 'log-reloaded-1',
                'raw_message': 'Uploaded medical report: cbc.png',
                'ai_reply': '1. **Document & Lab / Clinic Details:** City Lab',
                'structured_tags': {
                  'storage_path': 'pat-1/cbc.png',
                  'mime_type': 'image/png',
                  'file_name': 'cbc.png',
                  'report_id': 'rep-1',
                  'extraction_id': 'ext-1',
                },
                'created_at': '2026-12-10T10:00:00Z',
              },
            ]));
          } else if (req.uri.path.contains('/storage/v1/object/sign/')) {
            req.response.write(jsonEncode({
              'signedURL': '/object/sign/careflow-reports/pat-1/cbc.png?token=fresh123',
            }));
          } else {
            req.response.write(jsonEncode([]));
          }
          await req.response.close();
        });

        final client = SupabaseClient(
          'http://127.0.0.1:${server.port}',
          'sb_publishable_test_key',
          accessToken: () async => 'user_jwt_token_123',
        );
        addTearDown(client.dispose);

        final repo = AiDailyLogRepository(client: client);
        final logs = await repo.listLogs(patientId: 'pat-1');

        expect(logs, hasLength(1));
        expect(
          logs.first['image_url'].toString(),
          contains('pat-1/cbc.png?token=fresh123'),
        );
        expect(
          logs.first['structured_tags']['image_url'].toString(),
          contains('pat-1/cbc.png?token=fresh123'),
        );
      },
    );
  });
}
