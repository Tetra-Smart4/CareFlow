import 'dart:typed_data';

import 'offline_file_cache_platform.dart';

OfflineFileCachePlatform createOfflineFileCachePlatform() =>
    _WebOfflineFileCachePlatform();

/// In-memory session-only cache on Flutter Web so uncached binaries fail
/// gracefully offline without crashing or touching `dart:io`.
class _WebOfflineFileCachePlatform implements OfflineFileCachePlatform {
  final Map<String, Map<String, Uint8List>> _memory = {};

  @override
  bool get supportsPersistentFiles => false;

  @override
  Future<bool> hasFile({
    required String userId,
    required String fileKey,
  }) async {
    return _memory[userId]?.containsKey(fileKey) == true;
  }

  @override
  Future<String?> getFilePath({
    required String userId,
    required String fileKey,
  }) async {
    return null;
  }

  @override
  Future<Uint8List?> readBytes({
    required String userId,
    required String fileKey,
  }) async {
    return _memory[userId]?[fileKey];
  }

  @override
  Future<String?> writeBytes({
    required String userId,
    required String fileKey,
    required Uint8List bytes,
    int maxBytes = 25 * 1024 * 1024,
  }) async {
    if (bytes.isEmpty || bytes.length > maxBytes) return null;
    final userMap = _memory.putIfAbsent(userId, () => <String, Uint8List>{});
    userMap[fileKey] = bytes;
    return null;
  }

  @override
  Future<void> clearUser(String userId) async {
    _memory.remove(userId);
  }
}
