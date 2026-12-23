import 'dart:typed_data';

import 'package:flutter/foundation.dart';

abstract class OfflineFileCachePlatform {
  bool get supportsPersistentFiles;

  Future<bool> hasFile({
    required String userId,
    required String fileKey,
  });

  Future<String?> getFilePath({
    required String userId,
    required String fileKey,
  });

  Future<Uint8List?> readBytes({
    required String userId,
    required String fileKey,
  });

  Future<String?> writeBytes({
    required String userId,
    required String fileKey,
    required Uint8List bytes,
    int maxBytes,
  });

  Future<void> clearUser(String userId);
}
