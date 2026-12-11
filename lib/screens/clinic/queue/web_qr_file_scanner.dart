import 'dart:js_interop';
import 'package:flutter/foundation.dart';

@JS('careflowScanQrFromFile')
external JSPromise<JSString>? _careflowScanQrFromFile();

Future<String?> scanQrViaNativeCameraFile() async {
  if (!kIsWeb) return null;
  try {
    final promise = _careflowScanQrFromFile();
    if (promise == null) return null;
    final res = await promise.toDart;
    final text = res.toDart.trim();
    return text.isEmpty ? null : text;
  } catch (_) {
    return null;
  }
}
