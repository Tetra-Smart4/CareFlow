import 'dart:convert';
import 'dart:typed_data';

import 'pdf_download_helper.dart';

/// Pure-Dart zero-dependency PDF 1.4 generator and cross-platform download
/// helper compatible with Android `compileSdk = 37` and Flutter Web.
class PdfService {
  static String _escapePdfText(String input) {
    final ascii = input
        .replaceAll('\r', ' ')
        .replaceAll('\n', ' ')
        .replaceAll('•', '-')
        .replaceAll('→', '->')
        .replaceAll('₹', 'INR ')
        .replaceAll('—', '-')
        .replaceAll('–', '-');
    final buffer = StringBuffer();
    for (final code in ascii.runes) {
      if (code == 0x5C) {
        buffer.write(r'\\');
      } else if (code == 0x28) {
        buffer.write(r'\(');
      } else if (code == 0x29) {
        buffer.write(r'\)');
      } else if (code >= 32 && code <= 126) {
        buffer.writeCharCode(code);
      } else {
        buffer.write(' ');
      }
    }
    return buffer.toString();
  }

  static List<String> _wrapText(String text, {int maxChars = 84}) {
    final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return const [];
    final lines = <String>[];
    var current = '';
    for (final w in words) {
      if (current.isEmpty) {
        current = w;
      } else if (current.length + 1 + w.length <= maxChars) {
        current = '$current $w';
      } else {
        lines.add(current);
        current = w;
      }
    }
    if (current.isNotEmpty) lines.add(current);
    return lines;
  }

  /// Builds valid single-page or multi-page PDF bytes summarizing a CareFlow report.
  static Uint8List buildReportPdfBytes(Map<String, dynamic> report) {
    final structured = report['structured_data'] is Map
        ? Map<String, dynamic>.from(report['structured_data'] as Map)
        : (report['extracted_data'] is Map
            ? Map<String, dynamic>.from(report['extracted_data'] as Map)
            : const <String, dynamic>{});

    final title = (report['title'] ??
            report['file_name'] ??
            report['report_type'] ??
            'CareFlow Medical Report')
        .toString();
    final category = (report['report_category'] ??
            structured['report_category'] ??
            report['report_type'] ??
            'Report')
        .toString()
        .toUpperCase();
    final date = (report['report_date'] ?? structured['report_date'] ?? '').toString();
    final time = (report['report_time'] ?? structured['report_time'] ?? '').toString();
    final lab = (report['clinic_or_lab_name'] ??
            report['lab_name'] ??
            structured['clinic_or_lab_name'] ??
            structured['lab_name'] ??
            '')
        .toString();
    final doctor = (report['doctor_name'] ?? structured['doctor_name'] ?? '').toString();
    final age = (report['patient_age_at_report'] ??
            structured['patient_age_at_report'] ??
            '')
        .toString();
    final diagnosis = (report['diagnosis_summary'] ??
            report['diagnosis'] ??
            structured['diagnosis_summary'] ??
            structured['diagnosis'] ??
            '')
        .toString();
    final summary = (report['plain_summary'] ??
            structured['plain_summary'] ??
            report['summary'] ??
            '')
        .toString();
    final notes = (report['doctor_notes_verbatim'] ??
            structured['doctor_notes_verbatim'] ??
            '')
        .toString();
    final rawMetrics = report['extracted_metrics'] ?? structured['extracted_metrics'];
    final metrics = rawMetrics is List
        ? rawMetrics.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const <Map<String, dynamic>>[];
    final rawMeds = report['medicines_json'] ??
        report['medicines'] ??
        structured['medicines_json'] ??
        structured['medicines'];
    final meds = rawMeds is List
        ? rawMeds.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const <Map<String, dynamic>>[];

    final contentLines = <String>[];
    contentLines.add('CAREFLOW HEALTH REPORT  [$category]');
    contentLines.add(title);
    if (date.isNotEmpty) {
      contentLines.add('Date: $date${time.isNotEmpty ? '  Time: $time' : ''}');
    }
    if (age.isNotEmpty) contentLines.add('Patient Age/Info: $age');
    if (lab.isNotEmpty) contentLines.add('Clinic / Lab: $lab');
    if (doctor.isNotEmpty) contentLines.add('Doctor: $doctor');
    contentLines.add('--------------------------------------------------------------------------------');

    if (diagnosis.isNotEmpty) {
      contentLines.add('DIAGNOSIS SUMMARY:');
      contentLines.addAll(_wrapText(diagnosis));
      contentLines.add('');
    }
    if (summary.isNotEmpty) {
      contentLines.add('SIMPLE SUMMARY:');
      for (final para in summary.split('\n')) {
        if (para.trim().isNotEmpty) contentLines.addAll(_wrapText(para.trim()));
      }
      contentLines.add('');
    }
    if (metrics.isNotEmpty) {
      contentLines.add('TEST RESULTS:');
      for (final m in metrics) {
        final name = (m['name'] ?? m['raw_name'] ?? 'Test').toString();
        final val = (m['value'] ?? m['raw_value'] ?? '-').toString();
        final unit = (m['unit'] ?? m['raw_unit'] ?? '').toString();
        final ref = (m['normal_range'] ?? m['ref_range'] ?? '').toString();
        final status = (m['status'] ?? 'Normal').toString().toUpperCase();
        contentLines.addAll(
          _wrapText(
            '- $name: $val $unit [$status]${ref.isNotEmpty ? ' (Ref: $ref)' : ''}',
          ),
        );
      }
      contentLines.add('');
    }
    if (meds.isNotEmpty) {
      contentLines.add('MEDICINES:');
      for (final med in meds) {
        final name = (med['name'] ?? med['medicine_name'] ?? 'Medicine').toString();
        final dose = (med['dosage'] ?? '').toString();
        final freq = (med['frequency'] ?? '').toString();
        final food = (med['food_timing'] ?? med['timing'] ?? '').toString();
        contentLines.addAll(_wrapText('- $name $dose $freq $food'.trim()));
      }
      contentLines.add('');
    }
    if (notes.isNotEmpty) {
      contentLines.add('DOCTOR NOTES:');
      contentLines.addAll(_wrapText(notes));
    }

    // Build minimal standards-compliant PDF 1.4 with Helvetica Type1 font
    const maxLinesPerPage = 48;
    final pages = <List<String>>[];
    for (int i = 0; i < contentLines.length; i += maxLinesPerPage) {
      pages.add(
        contentLines.sublist(
          i,
          (i + maxLinesPerPage).clamp(0, contentLines.length),
        ),
      );
    }
    if (pages.isEmpty) pages.add(['CareFlow Medical Report']);

    final objects = <String>[];
    // 1: Catalog, 2: Pages, 3: Font
    final pageIds = <int>[];
    for (int p = 0; p < pages.length; p++) {
      pageIds.add(4 + p * 2);
    }
    objects.add('1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n');
    objects.add(
      '2 0 obj\n<< /Type /Pages /Kids [${pageIds.map((id) => '$id 0 R').join(' ')}] /Count ${pages.length} >>\nendobj\n',
    );
    objects.add(
      '3 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n',
    );

    for (int p = 0; p < pages.length; p++) {
      final pageObjId = 4 + p * 2;
      final contentObjId = pageObjId + 1;
      final streamBuf = StringBuffer()..writeln('BT');
      streamBuf.writeln('/F1 10 Tf');
      var y = 760;
      for (final line in pages[p]) {
        final escaped = _escapePdfText(line);
        streamBuf.writeln('1 0 0 1 40 $y Tm ($escaped) Tj');
        y -= 14;
      }
      streamBuf.writeln('ET');
      final stream = streamBuf.toString();
      objects.add(
        '$pageObjId 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 3 0 R >> >> /Contents $contentObjId 0 R >>\nendobj\n',
      );
      objects.add(
        '$contentObjId 0 obj\n<< /Length ${stream.length} >>\nstream\n$stream\nendstream\nendobj\n',
      );
    }

    final pdf = StringBuffer('%PDF-1.4\n');
    final offsets = <int>[0];
    for (final obj in objects) {
      offsets.add(pdf.length);
      pdf.write(obj);
    }
    final xrefOffset = pdf.length;
    pdf.writeln('xref');
    pdf.writeln('0 ${objects.length + 1}');
    pdf.writeln('0000000000 65535 f ');
    for (int i = 1; i < offsets.length; i++) {
      pdf.writeln('${offsets[i].toString().padLeft(10, '0')} 00000 n ');
    }
    pdf.writeln('trailer');
    pdf.writeln('<< /Size ${objects.length + 1} /Root 1 0 R >>');
    pdf.writeln('startxref');
    pdf.writeln('$xrefOffset');
    pdf.write('%%EOF');

    return Uint8List.fromList(latin1.encode(pdf.toString()));
  }

  Future<String?> downloadReportPdf({
    required Map<String, dynamic> report,
    String? fileName,
  }) async {
    final bytes = buildReportPdfBytes(report);
    final rawName = fileName ??
        (report['file_name'] ?? report['title'] ?? 'careflow_report').toString();
    final safeBase = rawName
        .replaceAll(RegExp(r'\.[a-zA-Z0-9]+$'), '')
        .replaceAll(RegExp(r'[^a-zA-Z0-9_\-]+'), '_')
        .trim();
    final finalName = '${safeBase.isEmpty ? 'careflow_report' : safeBase}.pdf';
    return savePdfBytes(bytes: bytes, fileName: finalName);
  }

  Future<void> generatePrescriptionPdf(String prescriptionId) async {}
  Future<void> generatePatientReport(String patientId) async {}
}
