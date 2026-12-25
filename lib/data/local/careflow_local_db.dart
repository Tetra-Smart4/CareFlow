import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'careflow_db_connection.dart';
import 'local_db_key_service.dart';

part 'careflow_local_db.g.dart';

/// Cached user profile (`name`, `role`, `preferences`, `rawJson`) scoped by `user_id`.
@DataClassName('CachedProfileRow')
class CachedProfiles extends Table {
  @override
  String get tableName => 'cached_profiles';

  TextColumn get userId => text()();
  TextColumn get fullName => text().withDefault(const Constant(''))();
  TextColumn get role => text().withDefault(const Constant('patient'))();
  TextColumn get preferencesJson => text().withDefault(const Constant('{}'))();
  TextColumn get rawJson => text().withDefault(const Constant('{}'))();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  DateTimeColumn get cachedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {userId};
}

/// Cached `medication_reminders` scoped by `user_id`.
@DataClassName('CachedMedicationReminderRow')
class CachedMedicationReminders extends Table {
  @override
  String get tableName => 'cached_medication_reminders';

  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get medicineName => text().withDefault(const Constant(''))();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  BoolColumn get isPendingSync => boolean().withDefault(const Constant(false))();
  TextColumn get rawJson => text()();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  DateTimeColumn get cachedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {userId, id};
}

/// Cached `medication_dose_logs` (and legacy dose history) scoped by `user_id`.
@DataClassName('CachedMedicationDoseLogRow')
class CachedMedicationDoseLogs extends Table {
  @override
  String get tableName => 'cached_medication_dose_logs';

  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get reminderId => text().nullable()();
  TextColumn get status => text().withDefault(const Constant('pending'))();
  TextColumn get scheduledAtIso => text().nullable()();
  TextColumn get istDate => text().nullable()();
  BoolColumn get isPendingSync => boolean().withDefault(const Constant(false))();
  TextColumn get rawJson => text()();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  DateTimeColumn get cachedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {userId, id};
}

/// Cached `careflow_prescriptions` scoped by `user_id`.
@DataClassName('CachedPrescriptionRow')
class CachedPrescriptions extends Table {
  @override
  String get tableName => 'cached_prescriptions';

  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get rawJson => text()();
  DateTimeColumn get createdAt => dateTime().nullable()();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  DateTimeColumn get cachedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {userId, id};
}

/// Cached `careflow_reports` metadata scoped by `user_id`.
@DataClassName('CachedReportRow')
class CachedReports extends Table {
  @override
  String get tableName => 'cached_reports';

  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get storagePath => text().nullable()();
  TextColumn get reportDate => text().nullable()();
  TextColumn get rawJson => text()();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  DateTimeColumn get cachedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {userId, id};
}

/// Cached `careflow_report_extractions` including `canonical_metrics`,
/// `overall_status`, `review_status`, `extraction_confidence`, and `storage_path`.
@DataClassName('CachedReportExtractionRow')
class CachedReportExtractions extends Table {
  @override
  String get tableName => 'cached_report_extractions';

  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get reportId => text().nullable()();
  TextColumn get storagePath => text().nullable()();
  TextColumn get reportDate => text().nullable()();
  TextColumn get overallStatus => text().nullable()();
  TextColumn get reviewStatus => text().nullable()();
  TextColumn get extractionConfidence => text().nullable()();
  TextColumn get canonicalMetricsJson =>
      text().withDefault(const Constant('[]'))();
  BoolColumn get isPendingSync => boolean().withDefault(const Constant(false))();
  TextColumn get rawJson => text()();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  DateTimeColumn get cachedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {userId, id};
}

/// Cached `careflow_ai_daily_logs` (today IST + recent past chats) scoped by `user_id`.
@DataClassName('CachedAiDailyLogRow')
class CachedAiDailyLogs extends Table {
  @override
  String get tableName => 'cached_ai_daily_logs';

  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get logDate => text()();
  BoolColumn get isPendingSync => boolean().withDefault(const Constant(false))();
  TextColumn get rawJson => text()();
  DateTimeColumn get createdAt => dateTime().nullable()();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  DateTimeColumn get cachedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {userId, id};
}

/// Cached `careflow_ai_memory` & `careflow_patient_health_memory` scoped by `user_id`.
@DataClassName('CachedAiMemoryRow')
class CachedAiMemory extends Table {
  @override
  String get tableName => 'cached_ai_memory';

  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get sourceTable => text().withDefault(const Constant('careflow_ai_memory'))();
  TextColumn get rawJson => text()();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  DateTimeColumn get cachedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {userId, id};
}

/// Cached `early_risk_alerts` scoped by `user_id`.
@DataClassName('CachedEarlyRiskAlertRow')
class CachedEarlyRiskAlerts extends Table {
  @override
  String get tableName => 'cached_early_risk_alerts';

  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get rawJson => text()();
  DateTimeColumn get createdAt => dateTime().nullable()();
  DateTimeColumn get cachedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {userId, id};
}

/// Cached `emergency_contacts` scoped by `user_id`.
@DataClassName('CachedEmergencyContactRow')
class CachedEmergencyContacts extends Table {
  @override
  String get tableName => 'cached_emergency_contacts';

  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get rawJson => text()();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  DateTimeColumn get cachedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {userId, id};
}

/// Read-only snapshot of browsed approved clinics and doctors scoped by `user_id`.
@DataClassName('CachedClinicDoctorRow')
class CachedClinicsDoctors extends Table {
  @override
  String get tableName => 'cached_clinics_doctors';

  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get entityKind => text().withDefault(const Constant('clinic'))();
  TextColumn get rawJson => text()();
  DateTimeColumn get cachedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {userId, entityKind, id};
}

/// Durable offline mutation outbox with client-generated UUID v4 keys.
@DataClassName('SyncOutboxRow')
class SyncOutbox extends Table {
  @override
  String get tableName => 'sync_outbox';

  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get entityType => text()();
  TextColumn get operation => text()();
  TextColumn get payloadJson => text()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Delta pull sync cursors scoped by `(user_id, entity_type)`.
@DataClassName('SyncCursorRow')
class SyncCursors extends Table {
  @override
  String get tableName => 'sync_cursors';

  TextColumn get userId => text()();
  TextColumn get entityType => text()();
  DateTimeColumn get lastSyncedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {userId, entityType};
}

@DriftDatabase(
  tables: [
    CachedProfiles,
    CachedMedicationReminders,
    CachedMedicationDoseLogs,
    CachedPrescriptions,
    CachedReports,
    CachedReportExtractions,
    CachedAiDailyLogs,
    CachedAiMemory,
    CachedEarlyRiskAlerts,
    CachedEmergencyContacts,
    CachedClinicsDoctors,
    SyncOutbox,
    SyncCursors,
  ],
)
class CareFlowLocalDb extends _$CareFlowLocalDb {
  CareFlowLocalDb(super.executor, {this.isEncrypted = false});

  /// True when opened with a non-empty secure-storage encryption key.
  final bool isEncrypted;

  static const Uuid _uuid = Uuid();
  static CareFlowLocalDb? _instance;
  static Future<CareFlowLocalDb>? _opening;

  /// Returns the singleton app database, opening it lazily on first use.
  static Future<CareFlowLocalDb> getInstance() async {
    if (_instance != null) return _instance!;
    _opening ??= _openDefault();
    _instance = await _opening!;
    return _instance!;
  }

  /// Injects an in-memory or custom database instance (used in unit/widget tests).
  static void setInstanceForTesting(CareFlowLocalDb? db) {
    _instance = db;
    _opening = null;
  }

  static Future<CareFlowLocalDb> _openDefault() async {
    final key = await LocalDbKeyService().getOrCreateKey();
    final connection = openCareFlowDatabaseConnection(
      databaseName: 'careflow_local_db',
      encryptionKey: key,
    );
    return CareFlowLocalDb(connection, isEncrypted: key != null && key.isNotEmpty);
  }

  @override
  int get schemaVersion => 1;

  static Map<String, dynamic> _decodeMap(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return <String, dynamic>{};
  }

  static DateTime? _parseDate(dynamic raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw.toUtc();
    return DateTime.tryParse(raw.toString())?.toUtc();
  }

  // ---------------------------------------------------------------------------
  // Profiles
  // ---------------------------------------------------------------------------
  Future<void> upsertProfile({
    required String userId,
    required Map<String, dynamic> profile,
    Map<String, dynamic>? preferences,
  }) async {
    final prefs = preferences ??
        (profile['preferences'] is Map
            ? Map<String, dynamic>.from(profile['preferences'] as Map)
            : const <String, dynamic>{});
    await into(cachedProfiles).insertOnConflictUpdate(
      CachedProfilesCompanion.insert(
        userId: userId,
        fullName: Value((profile['full_name'] ?? '').toString().trim()),
        role: Value((profile['role'] ?? 'patient').toString().trim()),
        preferencesJson: Value(jsonEncode(prefs)),
        rawJson: Value(jsonEncode(profile)),
        updatedAt: Value(_parseDate(profile['updated_at'] ?? profile['created_at'])),
        cachedAt: DateTime.now().toUtc(),
      ),
    );
  }

  Future<Map<String, dynamic>?> getProfile(String userId) async {
    final row = await (select(cachedProfiles)
          ..where((t) => t.userId.equals(userId)))
        .getSingleOrNull();
    if (row == null) return null;
    final map = _decodeMap(row.rawJson);
    if (row.fullName.isNotEmpty && (map['full_name'] ?? '').toString().isEmpty) {
      map['full_name'] = row.fullName;
    }
    map['role'] ??= row.role;
    return map;
  }

  Future<String?> getProfileFirstName(String userId) async {
    final profile = await getProfile(userId);
    final full = (profile?['full_name'] ?? '').toString().trim();
    if (full.isEmpty) return null;
    return full.split(RegExp(r'\s+')).first;
  }

  // ---------------------------------------------------------------------------
  // Medication Reminders
  // ---------------------------------------------------------------------------
  Future<void> upsertReminders(
    String userId,
    List<Map<String, dynamic>> rows, {
    bool isPendingSync = false,
    bool preservePending = true,
  }) async {
    if (rows.isEmpty) return;
    final now = DateTime.now().toUtc();
    final pendingIds = preservePending
        ? await _pendingEntityIds(userId, 'medication_reminders')
        : <String>{};

    await batch((b) {
      for (final raw in rows) {
        final id = (raw['id'] ?? '').toString().trim();
        if (id.isEmpty) continue;
        if (preservePending && !isPendingSync && pendingIds.contains(id)) {
          continue;
        }
        b.insert(
          cachedMedicationReminders,
          CachedMedicationRemindersCompanion.insert(
            id: id,
            userId: userId,
            medicineName: Value((raw['medicine_name'] ?? '').toString()),
            isActive: Value(raw['is_active'] != false),
            isPendingSync: Value(isPendingSync),
            rawJson: jsonEncode(raw),
            updatedAt: Value(_parseDate(raw['updated_at'] ?? raw['created_at'])),
            cachedAt: now,
          ),
          mode: InsertMode.insertOrReplace,
        );
      }
    });
  }

  Future<List<Map<String, dynamic>>> getReminders(
    String userId, {
    bool activeOnly = false,
    bool includeDeleted = false,
  }) async {
    final q = select(cachedMedicationReminders)
      ..where((t) {
        final base = t.userId.equals(userId);
        return activeOnly ? base & t.isActive.equals(true) : base;
      })
      ..orderBy([(t) => OrderingTerm.desc(t.cachedAt)]);
    final rows = await q.get();
    final list = <Map<String, dynamic>>[];
    for (final r in rows) {
      final m = _decodeMap(r.rawJson);
      if (!includeDeleted && m['deleted_at'] != null) continue;
      if (r.isPendingSync) m['_pending_sync'] = true;
      list.add(m);
    }
    list.sort((a, b) =>
        (b['created_at'] ?? '').toString().compareTo((a['created_at'] ?? '').toString()));
    return list;
  }

  /// Replaces the user's cached reminders with the authoritative server snapshot
  /// while preserving rows that still have pending offline outbox operations
  /// (and excluding rows queued for offline deletion).
  Future<void> replaceRemindersFromServer(
    String userId,
    List<Map<String, dynamic>> serverRows,
  ) async {
    final now = DateTime.now().toUtc();
    final pendingIds = await _pendingEntityIds(userId, 'medication_reminders');
    final pendingDeleteIds = await getPendingDeletedReminderIds(userId);
    final serverLiveIds = <String>{};

    await transaction(() async {
      final existingRows = await (select(cachedMedicationReminders)
            ..where((t) => t.userId.equals(userId)))
          .get();

      await batch((b) {
        for (final raw in serverRows) {
          final id = (raw['id'] ?? '').toString().trim();
          if (id.isEmpty) continue;
          if (raw['deleted_at'] != null) continue;
          if (pendingDeleteIds.contains(id)) continue;
          serverLiveIds.add(id);
          if (pendingIds.contains(id)) continue;
          b.insert(
            cachedMedicationReminders,
            CachedMedicationRemindersCompanion.insert(
              id: id,
              userId: userId,
              medicineName: Value((raw['medicine_name'] ?? '').toString()),
              isActive: Value(raw['is_active'] != false),
              isPendingSync: const Value(false),
              rawJson: jsonEncode(raw),
              updatedAt: Value(_parseDate(raw['updated_at'] ?? raw['created_at'])),
              cachedAt: now,
            ),
            mode: InsertMode.insertOrReplace,
          );
        }
      });

      // Prune stale rows deleted on server (or queued for delete locally)
      for (final existing in existingRows) {
        final keep = serverLiveIds.contains(existing.id) ||
            (pendingIds.contains(existing.id) &&
                !pendingDeleteIds.contains(existing.id));
        if (!keep) {
          await (delete(cachedMedicationReminders)
                ..where((t) =>
                    t.userId.equals(userId) & t.id.equals(existing.id)))
              .go();
        }
      }
    });
  }

  /// Updates a single cached reminder's active/paused state immediately in Drift.
  Future<void> setReminderActiveLocal({
    required String userId,
    required String reminderId,
    required bool isActive,
    bool isPendingSync = false,
  }) async {
    final row = await (select(cachedMedicationReminders)
          ..where((t) => t.userId.equals(userId) & t.id.equals(reminderId)))
        .getSingleOrNull();
    if (row == null) return;
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final m = _decodeMap(row.rawJson)
      ..['is_active'] = isActive
      ..['updated_at'] = nowIso;
    if (isActive) {
      m.remove('paused_at');
      m.remove('removed_at');
      m['resumed_at'] = nowIso;
    } else {
      m['paused_at'] = nowIso;
    }
    if (isPendingSync) {
      m['_pending_sync'] = true;
    } else {
      m.remove('_pending_sync');
    }
    await (update(cachedMedicationReminders)
          ..where((t) => t.userId.equals(userId) & t.id.equals(reminderId)))
        .write(
      CachedMedicationRemindersCompanion(
        isActive: Value(isActive),
        isPendingSync: Value(isPendingSync),
        rawJson: Value(jsonEncode(m)),
        updatedAt: Value(DateTime.now().toUtc()),
        cachedAt: Value(DateTime.now().toUtc()),
      ),
    );
  }

  /// Removes a deleted reminder from Drift cache, clears pending/scheduled local
  /// dose logs (while keeping taken/missed history permanently), and drops any
  /// earlier queued non-delete outbox mutations for the same reminder.
  Future<void> deleteReminderLocal(String userId, String reminderId) async {
    await transaction(() async {
      await (delete(cachedMedicationReminders)
            ..where((t) => t.userId.equals(userId) & t.id.equals(reminderId)))
          .go();
      await cancelPendingDoseLogsForReminder(userId, reminderId);
      await removeOutboxMutationsForReminder(userId, reminderId, keepDelete: false);
    });
  }

  /// Removes cached pending/scheduled dose logs for [reminderId] while leaving
  /// permanent taken/missed records untouched in history.
  Future<void> cancelPendingDoseLogsForReminder(
    String userId,
    String reminderId,
  ) async {
    if (reminderId.isEmpty) return;
    await (delete(cachedMedicationDoseLogs)
          ..where((t) =>
              t.userId.equals(userId) &
              t.reminderId.equals(reminderId) &
              t.status.isIn(const ['pending', 'scheduled'])))
        .go();
  }

  /// Removes earlier queued outbox operations targeting [reminderId].
  Future<void> removeOutboxMutationsForReminder(
    String userId,
    String reminderId, {
    bool keepDelete = false,
  }) async {
    final rows = await (select(syncOutbox)
          ..where((t) =>
              t.userId.equals(userId) &
              t.entityType.equals('medication_reminders')))
        .get();
    for (final row in rows) {
      if (keepDelete && row.operation == 'delete_reminder') continue;
      final p = _decodeMap(row.payloadJson);
      if ((p['id'] ?? '').toString() == reminderId) {
        await (delete(syncOutbox)..where((t) => t.id.equals(row.id))).go();
      }
    }
  }

  /// Returns reminder IDs with a queued offline `delete_reminder` mutation so
  /// pull refreshes never resurrect them before the delete syncs.
  Future<Set<String>> getPendingDeletedReminderIds(String userId) async {
    final rows = await (select(syncOutbox)
          ..where((t) =>
              t.userId.equals(userId) &
              t.entityType.equals('medication_reminders') &
              t.operation.equals('delete_reminder')))
        .get();
    final ids = <String>{};
    for (final row in rows) {
      final p = _decodeMap(row.payloadJson);
      final id = (p['id'] ?? '').toString();
      if (id.isNotEmpty) ids.add(id);
    }
    return ids;
  }

  // ---------------------------------------------------------------------------
  // Medication Dose Logs
  // ---------------------------------------------------------------------------
  Future<void> upsertDoseLogs(
    String userId,
    List<Map<String, dynamic>> rows, {
    bool isPendingSync = false,
    bool preservePending = true,
  }) async {
    if (rows.isEmpty) return;
    final now = DateTime.now().toUtc();
    final pendingIds = preservePending
        ? await _pendingEntityIds(userId, 'medication_dose_logs')
        : <String>{};

    await batch((b) {
      for (final raw in rows) {
        final id = (raw['id'] ?? '').toString().trim();
        if (id.isEmpty) continue;
        if (preservePending && !isPendingSync && pendingIds.contains(id)) {
          continue;
        }
        final schedRaw =
            (raw['scheduled_at'] ?? raw['scheduled_time'] ?? '').toString();
        String? istDate;
        final parsed = DateTime.tryParse(schedRaw);
        if (parsed != null) {
          final ist = parsed.toUtc().add(const Duration(hours: 5, minutes: 30));
          istDate =
              '${ist.year.toString().padLeft(4, '0')}-${ist.month.toString().padLeft(2, '0')}-${ist.day.toString().padLeft(2, '0')}';
        }
        b.insert(
          cachedMedicationDoseLogs,
          CachedMedicationDoseLogsCompanion.insert(
            id: id,
            userId: userId,
            reminderId: Value(raw['reminder_id']?.toString()),
            status: Value((raw['status'] ?? 'pending').toString().toLowerCase()),
            scheduledAtIso: Value(schedRaw.isEmpty ? null : schedRaw),
            istDate: Value(istDate),
            isPendingSync: Value(isPendingSync),
            rawJson: jsonEncode(raw),
            updatedAt: Value(_parseDate(raw['updated_at'] ?? raw['reported_at'] ?? raw['taken_at'] ?? raw['created_at'])),
            cachedAt: now,
          ),
          mode: InsertMode.insertOrReplace,
        );
      }
    });
  }

  Future<List<Map<String, dynamic>>> getDoseLogs(
    String userId, {
    String? istDate,
    int limit = 200,
  }) async {
    final q = select(cachedMedicationDoseLogs)
      ..where((t) {
        final base = t.userId.equals(userId);
        return (istDate != null && istDate.isNotEmpty)
            ? base & t.istDate.equals(istDate)
            : base;
      })
      ..limit(limit);
    final rows = await q.get();
    final list = rows.map((r) {
      final m = _decodeMap(r.rawJson);
      if (r.isPendingSync) m['_pending_sync'] = true;
      return m;
    }).toList();
    list.sort((a, b) {
      final tB = (b['scheduled_at'] ?? b['scheduled_time'] ?? b['created_at'] ?? '').toString();
      final tA = (a['scheduled_at'] ?? a['scheduled_time'] ?? a['created_at'] ?? '').toString();
      return tB.compareTo(tA);
    });
    return list;
  }

  Future<void> clearPendingFlagForDoseLog(String userId, String id) async {
    final row = await (select(cachedMedicationDoseLogs)
          ..where((t) => t.userId.equals(userId) & t.id.equals(id)))
        .getSingleOrNull();
    if (row == null) return;
    final m = _decodeMap(row.rawJson)..remove('_pending_sync');
    await (update(cachedMedicationDoseLogs)
          ..where((t) => t.userId.equals(userId) & t.id.equals(id)))
        .write(
      CachedMedicationDoseLogsCompanion(
        isPendingSync: const Value(false),
        rawJson: Value(jsonEncode(m)),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Prescriptions
  // ---------------------------------------------------------------------------
  Future<void> upsertPrescriptions(
    String userId,
    List<Map<String, dynamic>> rows,
  ) async {
    if (rows.isEmpty) return;
    final now = DateTime.now().toUtc();
    await batch((b) {
      for (final raw in rows) {
        final id = (raw['id'] ?? '').toString().trim();
        if (id.isEmpty) continue;
        b.insert(
          cachedPrescriptions,
          CachedPrescriptionsCompanion.insert(
            id: id,
            userId: userId,
            rawJson: jsonEncode(raw),
            createdAt: Value(_parseDate(raw['created_at'])),
            updatedAt: Value(_parseDate(raw['updated_at'] ?? raw['created_at'])),
            cachedAt: now,
          ),
          mode: InsertMode.insertOrReplace,
        );
      }
    });
  }

  Future<List<Map<String, dynamic>>> getPrescriptions(String userId) async {
    final rows = await (select(cachedPrescriptions)
          ..where((t) => t.userId.equals(userId))
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .get();
    return rows.map((r) => _decodeMap(r.rawJson)).toList();
  }

  // ---------------------------------------------------------------------------
  // Reports & Report Extractions
  // ---------------------------------------------------------------------------
  Future<void> upsertReports(
    String userId,
    List<Map<String, dynamic>> rows,
  ) async {
    if (rows.isEmpty) return;
    final now = DateTime.now().toUtc();
    await batch((b) {
      for (final raw in rows) {
        final id = (raw['id'] ?? raw['report_id'] ?? '').toString().trim();
        if (id.isEmpty) continue;
        b.insert(
          cachedReports,
          CachedReportsCompanion.insert(
            id: id,
            userId: userId,
            storagePath: Value(raw['storage_path']?.toString()),
            reportDate: Value(raw['report_date']?.toString()),
            rawJson: jsonEncode(raw),
            updatedAt: Value(_parseDate(raw['updated_at'] ?? raw['created_at'])),
            cachedAt: now,
          ),
          mode: InsertMode.insertOrReplace,
        );
      }
    });
  }

  Future<List<Map<String, dynamic>>> getReports(String userId) async {
    final rows = await (select(cachedReports)
          ..where((t) => t.userId.equals(userId))
          ..orderBy([(t) => OrderingTerm.desc(t.reportDate)]))
        .get();
    return rows.map((r) => _decodeMap(r.rawJson)).toList();
  }

  Future<void> upsertReportExtractions(
    String userId,
    List<Map<String, dynamic>> rows, {
    bool isPendingSync = false,
    bool preservePending = true,
  }) async {
    if (rows.isEmpty) return;
    final now = DateTime.now().toUtc();
    final pendingIds = preservePending
        ? await _pendingEntityIds(userId, 'report_extractions')
        : <String>{};

    await batch((b) {
      for (final raw in rows) {
        final id = (raw['id'] ?? raw['extraction_id'] ?? raw['report_id'] ?? '')
            .toString()
            .trim();
        if (id.isEmpty) continue;
        if (preservePending && !isPendingSync && pendingIds.contains(id)) {
          continue;
        }
        final structured = raw['structured_data'] is Map
            ? Map<String, dynamic>.from(raw['structured_data'] as Map)
            : const <String, dynamic>{};
        final canonical = raw['canonical_metrics'] ??
            structured['canonical_metrics'] ??
            const <dynamic>[];
        final overallStatus =
            (raw['overall_status'] ?? structured['overall_status'])?.toString();
        final reviewStatus =
            (raw['review_status'] ?? structured['review_status'])?.toString();
        final confidence = (raw['extraction_confidence'] ??
                raw['confidence'] ??
                structured['confidence'])
            ?.toString();

        b.insert(
          cachedReportExtractions,
          CachedReportExtractionsCompanion.insert(
            id: id,
            userId: userId,
            reportId: Value(raw['report_id']?.toString()),
            storagePath: Value(raw['storage_path']?.toString()),
            reportDate: Value(raw['report_date']?.toString()),
            overallStatus: Value(overallStatus),
            reviewStatus: Value(reviewStatus),
            extractionConfidence: Value(confidence),
            canonicalMetricsJson: Value(jsonEncode(canonical)),
            isPendingSync: Value(isPendingSync),
            rawJson: jsonEncode(raw),
            updatedAt: Value(_parseDate(raw['updated_at'] ?? raw['created_at'])),
            cachedAt: now,
          ),
          mode: InsertMode.insertOrReplace,
        );
      }
    });
  }

  Future<List<Map<String, dynamic>>> getReportExtractions(String userId) async {
    final rows = await (select(cachedReportExtractions)
          ..where((t) => t.userId.equals(userId))
          ..orderBy([(t) => OrderingTerm.desc(t.reportDate)]))
        .get();
    return rows.map((r) {
      final m = _decodeMap(r.rawJson);
      if (r.overallStatus != null) m['overall_status'] ??= r.overallStatus;
      if (r.reviewStatus != null) m['review_status'] = r.reviewStatus;
      if (r.extractionConfidence != null) {
        m['extraction_confidence'] ??= r.extractionConfidence;
      }
      if (r.storagePath != null && r.storagePath!.isNotEmpty) {
        m['storage_path'] ??= r.storagePath;
      }
      if (r.isPendingSync) m['_pending_sync'] = true;
      return m;
    }).toList();
  }

  Future<void> updateLocalExtractionReviewStatus({
    required String userId,
    required String extractionId,
    required String status,
  }) async {
    final row = await (select(cachedReportExtractions)
          ..where((t) => t.userId.equals(userId) & t.id.equals(extractionId)))
        .getSingleOrNull();
    if (row == null) return;
    final m = _decodeMap(row.rawJson);
    m['review_status'] = status;
    if (m['structured_data'] is Map) {
      m['structured_data'] = {
        ...Map<String, dynamic>.from(m['structured_data'] as Map),
        'review_status': status,
      };
    }
    await (update(cachedReportExtractions)
          ..where((t) => t.userId.equals(userId) & t.id.equals(extractionId)))
        .write(
      CachedReportExtractionsCompanion(
        reviewStatus: Value(status),
        isPendingSync: const Value(true),
        rawJson: Value(jsonEncode(m)),
        cachedAt: Value(DateTime.now().toUtc()),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // AI Daily Logs & Memory
  // ---------------------------------------------------------------------------
  Future<void> upsertAiDailyLogs(
    String userId,
    List<Map<String, dynamic>> rows, {
    bool isPendingSync = false,
  }) async {
    if (rows.isEmpty) return;
    final now = DateTime.now().toUtc();
    await batch((b) {
      for (final raw in rows) {
        final id = (raw['id'] ?? '').toString().trim();
        if (id.isEmpty) continue;
        final logDate = (raw['log_date'] ?? '').toString().trim();
        b.insert(
          cachedAiDailyLogs,
          CachedAiDailyLogsCompanion.insert(
            id: id,
            userId: userId,
            logDate: logDate.isEmpty
                ? DateTime.now().toUtc().toIso8601String().split('T').first
                : logDate,
            isPendingSync: Value(isPendingSync),
            rawJson: jsonEncode(raw),
            createdAt: Value(_parseDate(raw['created_at'])),
            updatedAt: Value(_parseDate(raw['updated_at'] ?? raw['created_at'])),
            cachedAt: now,
          ),
          mode: InsertMode.insertOrReplace,
        );
      }
    });
  }

  Future<List<Map<String, dynamic>>> getAiDailyLogs(
    String userId, {
    String? logDate,
  }) async {
    final q = select(cachedAiDailyLogs)
      ..where((t) {
        final base = t.userId.equals(userId);
        return (logDate != null && logDate.isNotEmpty)
            ? base & t.logDate.equals(logDate)
            : base;
      })
      ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]);
    final rows = await q.get();
    return rows.map((r) {
      final m = _decodeMap(r.rawJson);
      if (r.isPendingSync) m['_pending_sync'] = true;
      return m;
    }).toList();
  }

  Future<List<Map<String, dynamic>>> getAiPastChatDates(String userId) async {
    final rows = await (select(cachedAiDailyLogs)
          ..where((t) => t.userId.equals(userId))
          ..orderBy([
            (t) => OrderingTerm.desc(t.logDate),
            (t) => OrderingTerm.desc(t.createdAt),
          ]))
        .get();
    final grouped = <String, Map<String, dynamic>>{};
    for (final r in rows) {
      final m = _decodeMap(r.rawJson);
      final date = r.logDate;
      final existing = grouped[date];
      if (existing == null) {
        grouped[date] = {
          'date': date,
          'count': 1,
          'preview': (m['raw_message'] ?? '').toString().trim(),
        };
      } else {
        existing['count'] = (existing['count'] as int) + 1;
      }
    }
    final list = grouped.values.toList()
      ..sort((a, b) => b['date'].toString().compareTo(a['date'].toString()));
    return list;
  }

  Future<void> deleteAiDailyLog(String userId, String id) async {
    await (delete(cachedAiDailyLogs)
          ..where((t) => t.userId.equals(userId) & t.id.equals(id)))
        .go();
  }

  Future<void> upsertAiMemory(
    String userId,
    List<Map<String, dynamic>> rows, {
    String sourceTable = 'careflow_ai_memory',
  }) async {
    if (rows.isEmpty) return;
    final now = DateTime.now().toUtc();
    await batch((b) {
      for (final raw in rows) {
        final fallbackKey =
            '${sourceTable}_${raw['category'] ?? ''}_${raw['fact_key'] ?? raw['condition_key'] ?? ''}';
        final id = (raw['id'] ?? fallbackKey).toString().trim();
        if (id.isEmpty) continue;
        b.insert(
          cachedAiMemory,
          CachedAiMemoryCompanion.insert(
            id: id,
            userId: userId,
            sourceTable: Value(sourceTable),
            rawJson: jsonEncode(raw),
            updatedAt: Value(_parseDate(raw['updated_at'] ?? raw['last_updated_at'])),
            cachedAt: now,
          ),
          mode: InsertMode.insertOrReplace,
        );
      }
    });
  }

  Future<List<Map<String, dynamic>>> getAiMemory(
    String userId, {
    String? sourceTable,
  }) async {
    final rows = await (select(cachedAiMemory)
          ..where((t) {
            final base = t.userId.equals(userId);
            return sourceTable != null
                ? base & t.sourceTable.equals(sourceTable)
                : base;
          })
          ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)]))
        .get();
    return rows.map((r) => _decodeMap(r.rawJson)).toList();
  }

  // ---------------------------------------------------------------------------
  // Early Risk Alerts & Emergency Contacts
  // ---------------------------------------------------------------------------
  Future<void> upsertEarlyRiskAlerts(
    String userId,
    List<Map<String, dynamic>> rows,
  ) async {
    if (rows.isEmpty) return;
    final now = DateTime.now().toUtc();
    await batch((b) {
      for (final raw in rows) {
        final id = (raw['id'] ?? '').toString().trim();
        if (id.isEmpty) continue;
        b.insert(
          cachedEarlyRiskAlerts,
          CachedEarlyRiskAlertsCompanion.insert(
            id: id,
            userId: userId,
            rawJson: jsonEncode(raw),
            createdAt: Value(_parseDate(raw['created_at'])),
            cachedAt: now,
          ),
          mode: InsertMode.insertOrReplace,
        );
      }
    });
  }

  Future<List<Map<String, dynamic>>> getEarlyRiskAlerts(String userId) async {
    final rows = await (select(cachedEarlyRiskAlerts)
          ..where((t) => t.userId.equals(userId))
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .get();
    return rows.map((r) => _decodeMap(r.rawJson)).toList();
  }

  Future<void> upsertEmergencyContacts(
    String userId,
    List<Map<String, dynamic>> rows,
  ) async {
    if (rows.isEmpty) return;
    final now = DateTime.now().toUtc();
    await batch((b) {
      for (final raw in rows) {
        final id = (raw['id'] ?? '').toString().trim();
        if (id.isEmpty) continue;
        b.insert(
          cachedEmergencyContacts,
          CachedEmergencyContactsCompanion.insert(
            id: id,
            userId: userId,
            rawJson: jsonEncode(raw),
            updatedAt: Value(_parseDate(raw['updated_at'] ?? raw['created_at'])),
            cachedAt: now,
          ),
          mode: InsertMode.insertOrReplace,
        );
      }
    });
  }

  Future<List<Map<String, dynamic>>> getEmergencyContacts(String userId) async {
    final rows = await (select(cachedEmergencyContacts)
          ..where((t) => t.userId.equals(userId))
          ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)]))
        .get();
    return rows.map((r) => _decodeMap(r.rawJson)).toList();
  }

  // ---------------------------------------------------------------------------
  // Clinics & Doctors (read-only snapshot)
  // ---------------------------------------------------------------------------
  Future<void> upsertClinicsDoctors(
    String userId,
    List<Map<String, dynamic>> rows, {
    String entityKind = 'clinic',
  }) async {
    if (rows.isEmpty) return;
    final now = DateTime.now().toUtc();
    await batch((b) {
      for (final raw in rows) {
        final id = (raw['id'] ?? '').toString().trim();
        if (id.isEmpty) continue;
        b.insert(
          cachedClinicsDoctors,
          CachedClinicsDoctorsCompanion.insert(
            id: id,
            userId: userId,
            entityKind: Value(entityKind),
            rawJson: jsonEncode(raw),
            cachedAt: now,
          ),
          mode: InsertMode.insertOrReplace,
        );
      }
    });
  }

  Future<List<Map<String, dynamic>>> getClinicsDoctors(
    String userId, {
    String? entityKind,
  }) async {
    final rows = await (select(cachedClinicsDoctors)
          ..where((t) {
            final base = t.userId.equals(userId);
            return entityKind != null
                ? base & t.entityKind.equals(entityKind)
                : base;
          })
          ..orderBy([(t) => OrderingTerm.desc(t.cachedAt)]))
        .get();
    return rows.map((r) => _decodeMap(r.rawJson)).toList();
  }

  // ---------------------------------------------------------------------------
  // Sync Outbox (UUID v4)
  // ---------------------------------------------------------------------------
  Future<String> enqueueOutbox({
    String? id,
    required String userId,
    required String entityType,
    required String operation,
    required Map<String, dynamic> payload,
  }) async {
    final outboxId = (id != null && id.trim().isNotEmpty) ? id.trim() : _uuid.v4();
    await into(syncOutbox).insertOnConflictUpdate(
      SyncOutboxCompanion.insert(
        id: outboxId,
        userId: userId,
        entityType: entityType,
        operation: operation,
        payloadJson: jsonEncode(payload),
        attempts: const Value(0),
        createdAt: DateTime.now().toUtc(),
      ),
    );
    return outboxId;
  }

  Future<List<SyncOutboxRow>> listOutbox(
    String userId, {
    String? entityType,
    int maxAttempts = 3,
  }) async {
    final q = select(syncOutbox)
      ..where((t) {
        var cond = t.userId.equals(userId) &
            t.attempts.isSmallerThanValue(maxAttempts);
        if (entityType != null && entityType.isNotEmpty) {
          cond = cond & t.entityType.equals(entityType);
        }
        return cond;
      })
      ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]);
    return q.get();
  }

  Future<int> countPendingOutbox(String userId) async {
    final rows = await (select(syncOutbox)
          ..where((t) => t.userId.equals(userId)))
        .get();
    return rows.length;
  }

  Future<bool> hasPendingOutboxForEntity(
    String userId,
    String entityType,
  ) async {
    final rows = await (select(syncOutbox)
          ..where((t) =>
              t.userId.equals(userId) & t.entityType.equals(entityType))
          ..limit(1))
        .get();
    return rows.isNotEmpty;
  }

  Future<void> markOutboxAttemptFailed({
    required String outboxId,
    required int nextAttempts,
    required String error,
  }) async {
    await (update(syncOutbox)..where((t) => t.id.equals(outboxId))).write(
      SyncOutboxCompanion(
        attempts: Value(nextAttempts),
        lastError: Value(error),
      ),
    );
  }

  Future<void> removeOutboxItem(String outboxId) async {
    await (delete(syncOutbox)..where((t) => t.id.equals(outboxId))).go();
  }

  Future<Set<String>> _pendingEntityIds(String userId, String entityType) async {
    final rows = await (select(syncOutbox)
          ..where((t) =>
              t.userId.equals(userId) & t.entityType.equals(entityType)))
        .get();
    final ids = <String>{};
    for (final row in rows) {
      final p = _decodeMap(row.payloadJson);
      final entityId = (p['id'] ?? p['log_id'] ?? p['extraction_id'] ?? '').toString();
      if (entityId.isNotEmpty) ids.add(entityId);
    }
    return ids;
  }

  // ---------------------------------------------------------------------------
  // Sync Cursors
  // ---------------------------------------------------------------------------
  Future<DateTime?> getSyncCursor(String userId, String entityType) async {
    final row = await (select(syncCursors)
          ..where((t) =>
              t.userId.equals(userId) & t.entityType.equals(entityType)))
        .getSingleOrNull();
    return row?.lastSyncedAt;
  }

  Future<void> setSyncCursor(
    String userId,
    String entityType,
    DateTime syncedAt,
  ) async {
    await into(syncCursors).insertOnConflictUpdate(
      SyncCursorsCompanion.insert(
        userId: userId,
        entityType: entityType,
        lastSyncedAt: syncedAt.toUtc(),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Logout Hygiene — NEVER leak one user's data to the next user!
  // ---------------------------------------------------------------------------
  Future<void> clearUserData(String userId) async {
    await transaction(() async {
      await (delete(cachedProfiles)..where((t) => t.userId.equals(userId))).go();
      await (delete(cachedMedicationReminders)
            ..where((t) => t.userId.equals(userId)))
          .go();
      await (delete(cachedMedicationDoseLogs)
            ..where((t) => t.userId.equals(userId)))
          .go();
      await (delete(cachedPrescriptions)
            ..where((t) => t.userId.equals(userId)))
          .go();
      await (delete(cachedReports)..where((t) => t.userId.equals(userId))).go();
      await (delete(cachedReportExtractions)
            ..where((t) => t.userId.equals(userId)))
          .go();
      await (delete(cachedAiDailyLogs)
            ..where((t) => t.userId.equals(userId)))
          .go();
      await (delete(cachedAiMemory)..where((t) => t.userId.equals(userId))).go();
      await (delete(cachedEarlyRiskAlerts)
            ..where((t) => t.userId.equals(userId)))
          .go();
      await (delete(cachedEmergencyContacts)
            ..where((t) => t.userId.equals(userId)))
          .go();
      await (delete(cachedClinicsDoctors)
            ..where((t) => t.userId.equals(userId)))
          .go();
      await (delete(syncOutbox)..where((t) => t.userId.equals(userId))).go();
      await (delete(syncCursors)..where((t) => t.userId.equals(userId))).go();
    });
  }
}
