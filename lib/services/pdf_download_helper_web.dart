import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

@JS('document.createElement')
external _HtmlElement _createElement(String tag);

extension type _HtmlElement(JSObject _) implements JSObject {
  external set href(String value);
  external set download(String value);
  external void click();
}

Future<String?> savePdfBytesPlatform({
  required Uint8List bytes,
  required String fileName,
}) async {
  final base64Data = base64Encode(bytes);
  final anchor = _createElement('a');
  anchor.href = 'data:application/pdf;base64,$base64Data';
  anchor.download = fileName;
  anchor.click();
  return fileName;
}
