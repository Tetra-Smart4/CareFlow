import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/foundation.dart';

DatabaseConnection openPlatformDatabaseConnection({
  required String databaseName,
  String? encryptionKey,
}) {
  final safeKey = encryptionKey?.replaceAll("'", "''");
  return driftDatabase(
    name: databaseName,
    native: DriftNativeOptions(
      shareAcrossIsolates: false,
      setup: (db) {
        if (safeKey != null && safeKey.isNotEmpty) {
          try {
            db.execute("PRAGMA key = '$safeKey';");
          } catch (e) {
            debugPrint('[CareFlowLocalDb] PRAGMA key skipped on native: $e');
          }
        }
        try {
          db.execute('PRAGMA foreign_keys = ON;');
          db.execute('PRAGMA journal_mode = WAL;');
        } catch (_) {}
      },
    ),
  );
}
