import 'dart:typed_data';

import 'package:careflow/services/report_analysis_service.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
