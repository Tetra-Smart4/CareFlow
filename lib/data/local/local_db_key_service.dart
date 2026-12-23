import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Manages the local database encryption key stored in platform secure storage
/// (Android Keystore via `flutter_secure_storage`, Web Crypto/IndexedDB fallback).
class LocalDbKeyService {
  LocalDbKeyService({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(),
            );

  static const String _keyName = 'careflow_local_db_key_v1';
  static String? _cachedKey;

  final FlutterSecureStorage _storage;

  /// Returns the persisted 256-bit hex key, generating and storing a new one
  /// on first run. Returns `null` only if secure storage throws (e.g. headless
  /// test or restricted browser context) so callers can degrade gracefully.
  Future<String?> getOrCreateKey() async {
    if (_cachedKey != null && _cachedKey!.isNotEmpty) return _cachedKey;
    try {
      final existing = await _storage.read(key: _keyName);
      if (existing != null && existing.trim().length >= 32) {
        _cachedKey = existing.trim();
        return _cachedKey;
      }
      final generated = _generateHexKey(32);
      await _storage.write(key: _keyName, value: generated);
      _cachedKey = generated;
      return generated;
    } catch (e) {
      debugPrint('[LocalDbKeyService] Secure storage unavailable: $e');
      return null;
    }
  }

  /// Clears cached in-memory key reference (does not rotate DB file key).
  @visibleForTesting
  static void resetInMemoryCache() {
    _cachedKey = null;
  }

  static String _generateHexKey(int byteLength) {
    final rng = Random.secure();
    final buffer = StringBuffer();
    for (var i = 0; i < byteLength; i++) {
      buffer.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }
}
