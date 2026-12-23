import 'package:drift/drift.dart';

DatabaseConnection openPlatformDatabaseConnection({
  required String databaseName,
  String? encryptionKey,
}) {
  throw UnsupportedError(
    'CareFlow local database is not supported on this platform.',
  );
}
