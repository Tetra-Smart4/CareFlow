import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'offline_file_cache_platform.dart';
import 'offline_file_cache_web.dart'
    if (dart.library.io) 'offline_file_cache_io.dart'
    as platform_impl;

/// Offline report image/PDF cache strictly keyed by durable **`storage_path`**
/// (never by the rotating 1-hour Supabase signed URL).
class OfflineFileCacheService {
  OfflineFileCacheService({
    OfflineFileCachePlatform? platform,
    http.Client? httpClient,
  })  : _platform = platform ?? platform_impl.createOfflineFileCachePlatform(),
        _httpClient = httpClient ?? http.Client();

  static final OfflineFileCacheService instance = OfflineFileCacheService();

  static const int defaultMaxCacheBytes = 100 * 1024 * 1024; // 100 MB LRU cap
  static const Duration _downloadTimeout = Duration(seconds: 20);

  final OfflineFileCachePlatform _platform;
  final http.Client _httpClient;

  bool get supportsPersistentFiles => _platform.supportsPersistentFiles;

  /// Deterministic cache key derived purely from durable [storagePath].
  /// Rotating signed URLs for the same [storagePath] always map to the exact
  /// same cache key!
  static String cacheKeyForStoragePath(String storagePath, {String? mimeType}) {
    final normalized = storagePath.trim();
    final hash = sha256.convert(utf8.encode(normalized)).toString();
    final ext = _extractSafeExtension(normalized, mimeType: mimeType);
    return '$hash$ext';
  }

  static String _extractSafeExtension(String storagePath, {String? mimeType}) {
    final lowerPath = storagePath.split('?').first.toLowerCase();
    for (final ext in const ['.pdf', '.png', '.jpg', '.jpeg', '.webp', '.heic']) {
      if (lowerPath.endsWith(ext)) return ext;
    }
    final lowerMime = (mimeType ?? '').toLowerCase();
    if (lowerMime.contains('pdf')) return '.pdf';
    if (lowerMime.contains('png')) return '.png';
    if (lowerMime.contains('webp')) return '.webp';
    if (lowerMime.contains('jpeg') || lowerMime.contains('jpg')) return '.jpg';
    return '.bin';
  }

  Future<bool> isAvailableOffline({
    required String userId,
    required String storagePath,
    String? mimeType,
  }) async {
    if (userId.trim().isEmpty || storagePath.trim().isEmpty) return false;
    final key = cacheKeyForStoragePath(storagePath, mimeType: mimeType);
    return _platform.hasFile(userId: userId, fileKey: key);
  }

  Future<String?> getCachedFilePath({
    required String userId,
    required String storagePath,
    String? mimeType,
  }) async {
    if (userId.trim().isEmpty || storagePath.trim().isEmpty) return null;
    final key = cacheKeyForStoragePath(storagePath, mimeType: mimeType);
    return _platform.getFilePath(userId: userId, fileKey: key);
  }

  Future<Uint8List?> readCachedBytes({
    required String userId,
    required String storagePath,
    String? mimeType,
  }) async {
    if (userId.trim().isEmpty || storagePath.trim().isEmpty) return null;
    final key = cacheKeyForStoragePath(storagePath, mimeType: mimeType);
    return _platform.readBytes(userId: userId, fileKey: key);
  }

  Future<String?> saveBytesForStoragePath({
    required String userId,
    required String storagePath,
    required Uint8List bytes,
    String? mimeType,
    int maxBytes = defaultMaxCacheBytes,
  }) async {
    if (userId.trim().isEmpty || storagePath.trim().isEmpty || bytes.isEmpty) {
      return null;
    }
    final key = cacheKeyForStoragePath(storagePath, mimeType: mimeType);
    return _platform.writeBytes(
      userId: userId,
      fileKey: key,
      bytes: bytes,
      maxBytes: maxBytes,
    );
  }

  /// Downloads a report from [signedUrl] (or creates a fresh signed URL from
  /// Supabase Storage using [storagePath]) and persists it under the durable
  /// `storage_path` cache key.
  Future<Uint8List?> downloadAndCache({
    required String userId,
    required String storagePath,
    String? signedUrl,
    String? mimeType,
    String bucket = 'careflow-reports',
  }) async {
    if (userId.trim().isEmpty || storagePath.trim().isEmpty) return null;

    // 1. Check cache first (same hit even if signed URL rotated!)
    final cached = await readCachedBytes(
      userId: userId,
      storagePath: storagePath,
      mimeType: mimeType,
    );
    if (cached != null && cached.isNotEmpty) {
      return cached;
    }

    // 2. Try downloading from provided signedUrl, else mint a fresh one.
    var targetUrl = (signedUrl ?? '').trim();
    if (!targetUrl.startsWith('http')) {
      try {
        targetUrl = await Supabase.instance.client.storage
            .from(bucket)
            .createSignedUrl(storagePath.trim(), 3600)
            .timeout(const Duration(seconds: 10));
      } catch (_) {
        return null;
      }
    }

    try {
      final resp =
          await _httpClient.get(Uri.parse(targetUrl)).timeout(_downloadTimeout);
      if (resp.statusCode >= 200 &&
          resp.statusCode < 300 &&
          resp.bodyBytes.isNotEmpty) {
        await saveBytesForStoragePath(
          userId: userId,
          storagePath: storagePath,
          bytes: resp.bodyBytes,
          mimeType: mimeType,
        );
        return resp.bodyBytes;
      }
    } catch (e) {
      debugPrint('[OfflineFileCacheService] downloadAndCache failed: $e');
    }
    return null;
  }

  /// Wipes all cached report files/images for [userId] on logout.
  Future<void> clearUserCache(String userId) async {
    if (userId.trim().isEmpty) return;
    await _platform.clearUser(userId);
  }
}
