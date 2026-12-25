import 'dart:typed_data';

import 'pdf_download_helper_stub.dart'
    if (dart.library.io) 'pdf_download_helper_io.dart'
    if (dart.library.js_interop) 'pdf_download_helper_web.dart';

Future<String?> savePdfBytes({
  required Uint8List bytes,
  required String fileName,
}) =>
    savePdfBytesPlatform(bytes: bytes, fileName: fileName);
