import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'pdf_download_helper.dart';

/// Pure-Dart, zero-dependency, Web- and Android-safe (`compileSdk = 37`) PDF 1.4
/// generator with full Telugu (`U+0C00–U+0C7F`) and Hindi (`U+0900–U+097F`)
/// Unicode preservation:
///
/// 1. **Widget capture path (`downloadReportFromBoundary` / `buildImagePdfBytes`):**
///    Captures the Flutter-rendered `RepaintBoundary` (shaped natively by
///    HarfBuzz for Telugu vattulu & Devanagari matras), flattens onto white
///    RGB (`DeviceRGB`), slices vertically into A4 pages, and embeds each slice
///    as a `/Subtype /Image` XObject using pure-Dart Web-safe RFC 1950/1951
///    zlib stored-block `FlateDecode` (zero `dart:io` `ZLibCodec`).
/// 2. **Headless direct-text path (`buildReportPdfBytes`):**
///    Preserves non-ASCII scripts using lossless PDF UTF-16BE BOM hex strings
///    (`<FEFF...>`) and `/ActualText` metadata instead of stripping Telugu or
///    Hindi codepoints to spaces.
class PdfService {
  static bool hasNonAsciiScript(String input) {
    for (final code in input.runes) {
      if (code > 126) return true;
    }
    return false;
  }

  /// Encodes any Unicode string (including Telugu & Hindi) into a lossless
  /// PDF UTF-16BE hex string with BOM (`<FEFF...>`).
  static String encodeUtf16BeHex(String input) {
    final buf = StringBuffer('<FEFF');
    for (final unit in input.codeUnits) {
      buf.write(unit.toRadixString(16).toUpperCase().padLeft(4, '0'));
    }
    buf.write('>');
    return buf.toString();
  }

  static String _escapeAsciiPdfText(String input) {
    final clean = input
        .replaceAll('\r', ' ')
        .replaceAll('\n', ' ')
        .replaceAll('•', '-')
        .replaceAll('→', '->')
        .replaceAll('₹', 'INR ')
        .replaceAll('—', '-')
        .replaceAll('–', '-');
    final buffer = StringBuffer();
    for (final code in clean.runes) {
      if (code == 0x5C) {
        buffer.write(r'\\');
      } else if (code == 0x28) {
        buffer.write(r'\(');
      } else if (code == 0x29) {
        buffer.write(r'\)');
      } else if (code >= 32 && code <= 126) {
        buffer.writeCharCode(code);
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

  /// Pure-Dart Web-safe RFC 1950 zlib stream wrapper using uncompressed DEFLATE
  /// stored blocks (type `00`). Zero `dart:io` dependency.
  static Uint8List zlibEncodeStored(Uint8List raw) {
    const maxBlock = 65535;
    final numBlocks = raw.isEmpty ? 1 : (raw.length + maxBlock - 1) ~/ maxBlock;
    final out = BytesBuilder(copy: false);

    // Zlib header: CMF=0x78 (DEFLATE, 32K window), FLG=0x01 (no dict, fastest, mod 31 == 0)
    out.addByte(0x78);
    out.addByte(0x01);

    var offset = 0;
    for (var b = 0; b < numBlocks; b++) {
      final isFinal = b == numBlocks - 1;
      final remaining = raw.length - offset;
      final len = remaining > maxBlock ? maxBlock : remaining;
      final nlen = (~len) & 0xFFFF;

      out.addByte(isFinal ? 0x01 : 0x00);
      out.addByte(len & 0xFF);
      out.addByte((len >> 8) & 0xFF);
      out.addByte(nlen & 0xFF);
      out.addByte((nlen >> 8) & 0xFF);
      if (len > 0) {
        out.add(Uint8List.sublistView(raw, offset, offset + len));
      }
      offset += len;
    }

    // Adler-32 checksum (big-endian)
    var s1 = 1;
    var s2 = 0;
    const mod = 65521;
    for (var i = 0; i < raw.length; i++) {
      s1 += raw[i];
      if (s1 >= mod) s1 -= mod;
      s2 += s1;
      if (s2 >= mod) s2 -= mod;
    }
    final adler = ((s2 << 16) | s1) & 0xFFFFFFFF;
    out.addByte((adler >> 24) & 0xFF);
    out.addByte((adler >> 16) & 0xFF);
    out.addByte((adler >> 8) & 0xFF);
    out.addByte(adler & 0xFF);

    return out.takeBytes();
  }

  /// Flattens RGBA pixels onto a solid white background, returning packed RGB bytes.
  static Uint8List rgbaToWhiteRgb(Uint8List rgba, int width, int height) {
    final rgb = Uint8List(width * height * 3);
    for (var i = 0, j = 0; i < width * height * 4; i += 4, j += 3) {
      final r = rgba[i];
      final g = rgba[i + 1];
      final b = rgba[i + 2];
      final a = rgba[i + 3];
      if (a == 255) {
        rgb[j] = r;
        rgb[j + 1] = g;
        rgb[j + 2] = b;
      } else {
        final inv = 255 - a;
        rgb[j] = ((r * a + 255 * inv) ~/ 255).clamp(0, 255);
        rgb[j + 1] = ((g * a + 255 * inv) ~/ 255).clamp(0, 255);
        rgb[j + 2] = ((b * a + 255 * inv) ~/ 255).clamp(0, 255);
      }
    }
    return rgb;
  }

  /// Builds a standards-compliant multi-page A4 PDF 1.4 embedding a crisp
  /// white-flattened RGB raster capture (perfect Telugu & Hindi shaping!).
  static Uint8List buildImagePdfBytes({
    required Uint8List rgbaBytes,
    required int width,
    required int height,
    String title = 'CareFlow Health Report',
    double pageMarginPt = 28.0,
  }) {
    if (width <= 0 || height <= 0 || rgbaBytes.length < width * height * 4) {
      return buildReportPdfBytes({'title': title});
    }

    const a4WidthPt = 595.28;
    const a4HeightPt = 841.89;
    final usableWidthPt = a4WidthPt - pageMarginPt * 2;
    final usableHeightPt = a4HeightPt - pageMarginPt * 2;
    final fullRgb = rgbaToWhiteRgb(rgbaBytes, width, height);

    final sliceHeightPx =
        ((usableHeightPt / usableWidthPt) * width).round().clamp(1, height);

    final slices = <({Uint8List compressed, int sliceHeight})>[];
    for (var y = 0; y < height; y += sliceHeightPx) {
      final sh = (y + sliceHeightPx <= height) ? sliceHeightPx : (height - y);
      final start = y * width * 3;
      final len = sh * width * 3;
      final sliceRgb = Uint8List.sublistView(fullRgb, start, start + len);
      slices.add((
        compressed: zlibEncodeStored(sliceRgb),
        sliceHeight: sh,
      ));
    }

    // Object IDs: 1=Catalog, 2=Pages, 3=Info, then 3 objects per page (Page, Content, Image XObject)
    final pageIds = <int>[
      for (var p = 0; p < slices.length; p++) 4 + p * 3,
    ];

    final out = BytesBuilder(copy: false);
    void writeStr(String s) => out.add(latin1.encode(s));

    writeStr('%PDF-1.4\n%\xE2\xE3\xCF\xD3\n');
    final offsets = <int>[0];

    void addObject(int id, void Function() writeBody) {
      offsets.add(out.length);
      writeStr('$id 0 obj\n');
      writeBody();
      writeStr('\nendobj\n');
    }

    addObject(1, () => writeStr('<< /Type /Catalog /Pages 2 0 R >>'));
    addObject(
      2,
      () => writeStr(
        '<< /Type /Pages /Kids [${pageIds.map((id) => '$id 0 R').join(' ')}] /Count ${slices.length} >>',
      ),
    );
    final titleObj = hasNonAsciiScript(title)
        ? encodeUtf16BeHex(title)
        : '(${_escapeAsciiPdfText(title)})';
    addObject(
      3,
      () => writeStr('<< /Title $titleObj /Producer (CareFlow PDF 1.4) >>'),
    );

    for (var p = 0; p < slices.length; p++) {
      final pageObjId = 4 + p * 3;
      final contentObjId = pageObjId + 1;
      final imgObjId = pageObjId + 2;
      final slice = slices[p];
      final imgHeightPt = (slice.sliceHeight / width) * usableWidthPt;
      final yOffsetPt = a4HeightPt - pageMarginPt - imgHeightPt;
      final imgName = '/Im$p';

      addObject(
        pageObjId,
        () => writeStr(
          '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${a4WidthPt.toStringAsFixed(2)} ${a4HeightPt.toStringAsFixed(2)}] '
          '/Resources << /XObject << $imgName $imgObjId 0 R >> >> '
          '/Contents $contentObjId 0 R >>',
        ),
      );

      final contentStream =
          'q\n${usableWidthPt.toStringAsFixed(2)} 0 0 ${imgHeightPt.toStringAsFixed(2)} '
          '${pageMarginPt.toStringAsFixed(2)} ${yOffsetPt.toStringAsFixed(2)} cm\n$imgName Do\nQ\n';
      addObject(contentObjId, () {
        writeStr('<< /Length ${contentStream.length} >>\nstream\n');
        writeStr(contentStream);
        writeStr('endstream');
      });

      addObject(imgObjId, () {
        writeStr(
          '<< /Type /XObject /Subtype /Image /Width $width /Height ${slice.sliceHeight} '
          '/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode '
          '/Length ${slice.compressed.length} >>\nstream\n',
        );
        out.add(slice.compressed);
        writeStr('\nendstream');
      });
    }

    final xrefOffset = out.length;
    writeStr('xref\n0 ${offsets.length}\n0000000000 65535 f \n');
    for (var i = 1; i < offsets.length; i++) {
      writeStr('${offsets[i].toString().padLeft(10, '0')} 00000 n \n');
    }
    writeStr(
      'trailer\n<< /Size ${offsets.length} /Root 1 0 R /Info 3 0 R >>\n'
      'startxref\n$xrefOffset\n%%EOF',
    );
    return out.takeBytes();
  }

  /// Builds valid single-page or multi-page PDF 1.4 bytes summarizing a CareFlow
  /// report directly from data (used for headless exports and unit tests).
  /// Preserves Telugu/Hindi Unicode losslessly via PDF UTF-16BE hex strings
  /// (`<FEFF...>`) inside `/ActualText` & `/Info` rather than stripping to spaces.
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
    final date =
        (report['report_date'] ?? structured['report_date'] ?? '').toString();
    final time =
        (report['report_time'] ?? structured['report_time'] ?? '').toString();
    final lab = (report['clinic_or_lab_name'] ??
            report['lab_name'] ??
            structured['clinic_or_lab_name'] ??
            structured['lab_name'] ??
            '')
        .toString();
    final doctor =
        (report['doctor_name'] ?? structured['doctor_name'] ?? '').toString();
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
    final rawMetrics =
        report['extracted_metrics'] ?? structured['extracted_metrics'];
    final metrics = rawMetrics is List
        ? rawMetrics
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : const <Map<String, dynamic>>[];
    final rawMeds = report['medicines_json'] ??
        report['medicines'] ??
        structured['medicines_json'] ??
        structured['medicines'];
    final meds = rawMeds is List
        ? rawMeds
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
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
    contentLines.add(
      '--------------------------------------------------------------------------------',
    );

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
        final name =
            (med['name'] ?? med['medicine_name'] ?? 'Medicine').toString();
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
    final pageIds = <int>[
      for (int p = 0; p < pages.length; p++) 5 + p * 2,
    ];
    final hasUnicode = contentLines.any(hasNonAsciiScript);
    final infoTitle = hasNonAsciiScript(title)
        ? encodeUtf16BeHex(title)
        : '(${_escapeAsciiPdfText(title)})';
    final infoSubject = hasUnicode
        ? encodeUtf16BeHex(contentLines.join('\n'))
        : '(${_escapeAsciiPdfText('$category $date')})';

    objects.add('1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n');
    objects.add(
      '2 0 obj\n<< /Type /Pages /Kids [${pageIds.map((id) => '$id 0 R').join(' ')}] /Count ${pages.length} >>\nendobj\n',
    );
    objects.add(
      '3 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n',
    );
    objects.add(
      '4 0 obj\n<< /Title $infoTitle /Subject $infoSubject /Producer (CareFlow PDF 1.4) >>\nendobj\n',
    );

    for (int p = 0; p < pages.length; p++) {
      final pageObjId = 5 + p * 2;
      final contentObjId = pageObjId + 1;
      final streamBuf = StringBuffer()..writeln('BT');
      streamBuf.writeln('/F1 10 Tf');
      var y = 760;
      for (final line in pages[p]) {
        if (hasNonAsciiScript(line)) {
          // Preserve Telugu/Hindi/Unicode losslessly in PDF /Span /ActualText + UTF-16BE hex
          final actualHex = encodeUtf16BeHex(line);
          final asciiHint = _escapeAsciiPdfText(line).trim();
          streamBuf.writeln('/Span <</ActualText $actualHex>> BDC');
          streamBuf.writeln('1 0 0 1 40 $y Tm ($asciiHint) Tj');
          streamBuf.writeln('EMC');
        } else {
          final escaped = _escapeAsciiPdfText(line);
          streamBuf.writeln('1 0 0 1 40 $y Tm ($escaped) Tj');
        }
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
    pdf.writeln('<< /Size ${objects.length + 1} /Root 1 0 R /Info 4 0 R >>');
    pdf.writeln('startxref');
    pdf.writeln('$xrefOffset');
    pdf.write('%%EOF');

    return Uint8List.fromList(latin1.encode(pdf.toString()));
  }

  /// Captures a rendered Flutter [RepaintBoundary] (preserving native complex
  /// script shaping for Telugu vattulu and Hindi Devanagari matras) and saves
  /// a multi-page A4 PDF. Falls back cleanly to [buildReportPdfBytes] if the
  /// boundary is unavailable (e.g., headless tests).
  Future<String?> downloadReportFromBoundary({
    required GlobalKey boundaryKey,
    required Map<String, dynamic> fallbackReport,
    String? fileName,
    double pixelRatio = 2.0,
  }) async {
    Uint8List pdfBytes;
    final title = (fallbackReport['title'] ??
            fallbackReport['file_name'] ??
            'CareFlow Health Report')
        .toString();
    try {
      final renderObj = boundaryKey.currentContext?.findRenderObject();
      if (renderObj is RenderRepaintBoundary) {
        final ui.Image image = await renderObj.toImage(pixelRatio: pixelRatio);
        try {
          final byteData =
              await image.toByteData(format: ui.ImageByteFormat.rawRgba);
          if (byteData != null) {
            pdfBytes = buildImagePdfBytes(
              rgbaBytes: byteData.buffer.asUint8List(),
              width: image.width,
              height: image.height,
              title: title,
            );
          } else {
            pdfBytes = buildReportPdfBytes(fallbackReport);
          }
        } finally {
          image.dispose();
        }
      } else {
        pdfBytes = buildReportPdfBytes(fallbackReport);
      }
    } catch (_) {
      pdfBytes = buildReportPdfBytes(fallbackReport);
    }

    final safeName = _sanitizeFileName(fileName, fallbackReport);
    return savePdfBytes(bytes: pdfBytes, fileName: safeName);
  }

  String _sanitizeFileName(String? fileName, Map<String, dynamic> report) {
    final rawName = fileName ??
        (report['file_name'] ?? report['title'] ?? 'careflow_report').toString();
    final safeBase = rawName
        .replaceAll(RegExp(r'\.[a-zA-Z0-9]+$'), '')
        .replaceAll(RegExp(r'[^a-zA-Z0-9_\-]+'), '_')
        .trim();
    return '${safeBase.isEmpty ? 'careflow_report' : safeBase}.pdf';
  }

  Future<String?> downloadReportPdf({
    required Map<String, dynamic> report,
    String? fileName,
  }) async {
    final bytes = buildReportPdfBytes(report);
    final safeName = _sanitizeFileName(fileName, report);
    return savePdfBytes(bytes: bytes, fileName: safeName);
  }

  Future<void> generatePrescriptionPdf(String prescriptionId) async {}
  Future<void> generatePatientReport(String patientId) async {}
}
