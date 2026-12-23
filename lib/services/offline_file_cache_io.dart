import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'offline_file_cache_platform.dart';

OfflineFileCachePlatform createOfflineFileCachePlatform() =>
    _IoOfflineFileCachePlatform();

class _IoOfflineFileCachePlatform implements OfflineFileCachePlatform {
  static const String _rootFolder = 'careflow_report_cache';

  @override
  bool get supportsPersistentFiles => true;

  Future<Directory> _userDir(String userId) async {
    final safeUser = userId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final base = await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, _rootFolder, safeUser));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File> _resolveFile(String userId, String fileKey) async {
    final dir = await _userDir(userId);
    return File(p.join(dir.path, fileKey));
  }

  @override
  Future<bool> hasFile({
    required String userId,
    required String fileKey,
  }) async {
    try {
      final file = await _resolveFile(userId, fileKey);
      return await file.exists() && await file.length() > 0;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String?> getFilePath({
    required String userId,
    required String fileKey,
  }) async {
    try {
      final file = await _resolveFile(userId, fileKey);
      if (await file.exists() && await file.length() > 0) {
        return file.path;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Uint8List?> readBytes({
    required String userId,
    required String fileKey,
  }) async {
    try {
      final file = await _resolveFile(userId, fileKey);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return null;
      // Touch mtime for simple LRU eviction.
      try {
        await file.setLastModified(DateTime.now());
      } catch (_) {}
      return bytes;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String?> writeBytes({
    required String userId,
    required String fileKey,
    required Uint8List bytes,
    int maxBytes = 100 * 1024 * 1024,
  }) async {
    if (bytes.isEmpty) return null;
    try {
      final dir = await _userDir(userId);
      final file = File(p.join(dir.path, fileKey));
      await file.writeAsBytes(bytes, flush: true);
      await _enforceLruCap(dir, maxBytes: maxBytes);
      return file.path;
    } catch (e) {
      debugPrint('[OfflineFileCache] writeBytes failed: $e');
      return null;
    }
  }

  Future<void> _enforceLruCap(Directory dir, {required int maxBytes}) async {
    try {
      final entries = <({File file, int size, DateTime modified})>[];
      var total = 0;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final stat = await entity.stat();
        total += stat.size;
        entries.add((file: entity, size: stat.size, modified: stat.modified));
      }
      if (total <= maxBytes) return;
      entries.sort((a, b) => a.modified.compareTo(b.modified));
      for (final entry in entries) {
        if (total <= maxBytes) break;
        try {
          await entry.file.delete();
          total -= entry.size;
        } catch (_) {}
      }
    } catch (_) {}
  }

  @override
  Future<void> clearUser(String userId) async {
    try {
      final safeUser = userId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final base = await getApplicationSupportDirectory();
      final dir = Directory(p.join(base.path, _rootFolder, safeUser));
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (e) {
      debugPrint('[OfflineFileCache] clearUser failed: $e');
    }
  }
}
