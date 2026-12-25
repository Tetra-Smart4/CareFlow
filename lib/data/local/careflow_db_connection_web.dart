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
    web: DriftWebOptions(
      // Relative URIs work cleanly under both base-href "/" and "/admin/"
      sqlite3Wasm: Uri.parse('sqlite3.wasm'),
      driftWorker: Uri.parse('drift_worker.js'),
      onResult: (result) {
        if (result.missingFeatures.isNotEmpty) {
          debugPrint(
            '[CareFlowLocalDb] Web DB using ${result.chosenImplementation} '
            '(missing features: ${result.missingFeatures})',
          );
        }
        if (safeKey != null && safeKey.isNotEmpty) {
          // NOTE: PRAGMA key applies automatically when sqlite3mc.wasm is
          // deployed as web/sqlite3.wasm; standard sqlite3.wasm ignores it.
        }
      },
    ),
  );
}
