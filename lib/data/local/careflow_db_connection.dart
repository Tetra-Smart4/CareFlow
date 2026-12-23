import 'package:drift/drift.dart';

import 'careflow_db_connection_stub.dart'
    if (dart.library.io) 'careflow_db_connection_native.dart'
    if (dart.library.js_interop) 'careflow_db_connection_web.dart'
    as impl;

/// Opens the platform-appropriate Drift [DatabaseConnection] (encrypted via
/// SQLite3MultipleCiphers when compiled with `sqlite3mc`).
DatabaseConnection openCareFlowDatabaseConnection({
  String databaseName = 'careflow_local_db',
  String? encryptionKey,
}) {
  return impl.openPlatformDatabaseConnection(
    databaseName: databaseName,
    encryptionKey: encryptionKey,
  );
}
