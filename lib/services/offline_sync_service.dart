import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../core/config/supabase_config.dart';
import '../data/local/careflow_local_db.dart';
import '../models/medication_reminder.dart';
import '../repositories/ai_daily_log_repository.dart';
import '../repositories/medication_reminder_repository.dart';
import '../repositories/report_extraction_repository.dart';
import 'notification_service.dart';
import 'offline_file_cache_service.dart';

typedef OutboxDispatcher = Future<void> Function(
  String entityType,
  String operation,
  Map<String, dynamic> payload,
);

/// Offline-first sync engine, connectivity observer, and outbox queue.
///
/// Design invariants:
/// - **Stale-while-revalidate**: screens render Drift rows immediately, then
///   refresh in background via delta pull when online.
/// - **Pull-after-push**: drains pending outbox rows for an entity *before*
///   applying remote rows so offline user taps never get overwritten.
/// - **Retry cap**: transient failures retry with backoff capped at 3 attempts.
/// - **Logout hygiene**: `clearUserCacheOnSignOut` wipes Drift rows, cursors,
///   and cached report files/images for the departing user.
class OfflineSyncService with WidgetsBindingObserver {
  OfflineSyncService({
    this._dbOverride,
    OfflineFileCacheService? fileCacheOverride,
    this._dispatcherOverride,
    this._observeLifecycle = true,
  }) : _fileCache = fileCacheOverride ?? OfflineFileCacheService.instance;

  static final OfflineSyncService instance = OfflineSyncService();

  static const int maxAutoAttempts = 3;
  static const Duration networkTimeout = Duration(seconds: 10);
  static const Uuid _uuid = Uuid();

  final CareFlowLocalDb? _dbOverride;
  final OfflineFileCacheService _fileCache;
  final OutboxDispatcher? _dispatcherOverride;
  final bool _observeLifecycle;

  final ValueNotifier<bool> isOnline = ValueNotifier<bool>(true);
  final ValueNotifier<bool> isSyncing = ValueNotifier<bool>(false);
  final ValueNotifier<int> pendingCount = ValueNotifier<int>(0);
  final ValueNotifier<DateTime?> lastSyncedAt = ValueNotifier<DateTime?>(null);

  StreamSubscription<List<ConnectivityResult>>? _connSub;
  bool _initialized = false;
  bool _draining = false;

  Future<CareFlowLocalDb> get _db async =>
      _dbOverride ?? await CareFlowLocalDb.getInstance();

  /// Generates a client-side UUID v4 suitable for offline-created reminders,
  /// chat messages, and outbox rows.
  static String generateUuidV4() => _uuid.v4();

  /// Returns true when the error looks like a network/timeout/offline failure.
  static bool isNetworkError(Object error) {
    final s = error.toString().toLowerCase();
    return s.contains('socketexception') ||
        s.contains('failed host lookup') ||
        s.contains('clientexception') ||
        s.contains('connection refused') ||
        s.contains('connection reset') ||
        s.contains('connection closed') ||
        s.contains('network is unreachable') ||
        s.contains('timed out') ||
        s.contains('timeoutexception') ||
        s.contains('xmlhttprequest') ||
        s.contains('failed to fetch') ||
        s.contains('functionsfetch');
  }

  /// Initializes connectivity listening and app-resume sync checks.
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    if (_observeLifecycle) {
      try {
        WidgetsBinding.instance.addObserver(this);
      } catch (_) {}
    }

    try {
      final connectivity = Connectivity();
      final initial = await connectivity.checkConnectivity();
      _updateConnectivity(initial);
      _connSub = connectivity.onConnectivityChanged.listen((results) {
        final wasOffline = !isOnline.value;
        _updateConnectivity(results);
        if (isOnline.value && wasOffline) {
          unawaited(_triggerAutoSync());
        }
      });
    } catch (e) {
      debugPrint('[OfflineSyncService] connectivity init skipped: $e');
    }

    await refreshPendingCount();
  }

  void dispose() {
    _connSub?.cancel();
    _connSub = null;
    if (_observeLifecycle) {
      try {
        WidgetsBinding.instance.removeObserver(this);
      } catch (_) {}
    }
    _initialized = false;
  }

  void _updateConnectivity(List<ConnectivityResult> results) {
    final online = results.isNotEmpty &&
        results.any((r) => r != ConnectivityResult.none);
    if (isOnline.value != online) {
      isOnline.value = online;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(checkConnectivityAndSync());
    }
  }

  /// Checks connectivity (e.g. on app resume or manual retry) and drains outbox.
  Future<void> checkConnectivityAndSync({String? userId}) async {
    try {
      final results = await Connectivity()
          .checkConnectivity()
          .timeout(const Duration(seconds: 4));
      _updateConnectivity(results);
    } catch (_) {}
    if (isOnline.value) {
      await _triggerAutoSync(userId: userId);
    }
  }

  String? _currentUserId() {
    if (!SupabaseConfig.isConfigured) return null;
    try {
      return Supabase.instance.client.auth.currentUser?.id;
    } catch (_) {
      return null;
    }
  }

  Future<void> _triggerAutoSync({String? userId}) async {
    final uid = userId ?? _currentUserId();
    if (uid == null || uid.isEmpty) return;
    await drainOutbox(userId: uid);
  }

  Future<void> refreshPendingCount({String? userId}) async {
    final uid = userId ?? _currentUserId();
    if (uid == null || uid.isEmpty) {
      pendingCount.value = 0;
      return;
    }
    try {
      final db = await _db;
      pendingCount.value = await db.countPendingOutbox(uid);
    } catch (_) {}
  }

  @visibleForTesting
  void setOnlineForTesting(bool online) {
    isOnline.value = online;
  }

  // ---------------------------------------------------------------------------
  // Offline-safe Mutation Queueing (Write Local -> Enqueue Outbox -> Drain)
  // ---------------------------------------------------------------------------

  /// Records a medication dose `taken` / `missed` immediately in Drift and
  /// queues it in `sync_outbox` with a client UUID v4.
  Future<Map<String, dynamic>> queueDoseStatusChange({
    required String userId,
    String? logId,
    String? reminderId,
    required String medicineName,
    String? dosage,
    String? mealInstruction,
    DateTime? scheduledAt,
    required String status, // 'taken' | 'missed'
    String? reason,
  }) async {
    final db = await _db;
    final nowUtc = DateTime.now().toUtc().toIso8601String();
    final effectiveId = (logId != null && logId.trim().isNotEmpty)
        ? logId.trim()
        : generateUuidV4();
    final schedIso = (scheduledAt ?? DateTime.now()).toUtc().toIso8601String();

    final localRow = <String, dynamic>{
      'id': effectiveId,
      'log_id': effectiveId,
      'reminder_id': reminderId,
      'patient_id': userId,
      'medicine_name': medicineName,
      'dosage': dosage ?? '1 tablet',
      'notes': reason ?? mealInstruction ?? 'After food',
      'meal_instruction': mealInstruction ?? 'After food',
      'scheduled_at': schedIso,
      'scheduled_time': schedIso,
      'status': status,
      if (status == 'taken') 'taken_at': nowUtc,
      'reported_at': nowUtc,
      'updated_at': nowUtc,
      '_pending_sync': true,
    };

    await db.upsertDoseLogs(
      userId,
      [localRow],
      isPendingSync: true,
      preservePending: false,
    );

    final outboxId = await db.enqueueOutbox(
      userId: userId,
      entityType: 'medication_dose_logs',
      operation: status == 'taken' ? 'mark_dose_taken' : 'mark_dose_missed',
      payload: localRow,
    );
    pendingCount.value = await db.countPendingOutbox(userId);

    if (isOnline.value) {
      unawaited(drainOutbox(userId: userId, entityType: 'medication_dose_logs'));
    }

    return {
      'success': true,
      'id': effectiveId,
      'outbox_id': outboxId,
      'status': status,
      'queued_offline': !isOnline.value,
    };
  }

  /// Creates or edits a `medication_reminder` offline with a client UUID v4,
  /// writes immediately to Drift, reschedules local Android alarms, and queues
  /// the upsert in `sync_outbox`.
  Future<MedicationReminder> queueUpsertReminder({
    required String userId,
    required MedicationReminder reminder,
    bool isNew = true,
  }) async {
    final db = await _db;
    final ensuredId = reminder.id.trim().isNotEmpty
        ? reminder.id.trim()
        : generateUuidV4();
    final map = reminder.toJson();
    map['id'] = ensuredId;
    map['patient_id'] = userId;
    map['updated_at'] = DateTime.now().toUtc().toIso8601String();
    final normalized = MedicationReminder.fromJson(map);

    await db.upsertReminders(
      userId,
      [map],
      isPendingSync: true,
      preservePending: false,
    );

    // Reschedule local exact-time Android alarms immediately offline.
    try {
      await NotificationService.instance
          .upsertCachedReminderAndReschedule(normalized);
    } catch (_) {}

    await db.enqueueOutbox(
      userId: userId,
      entityType: 'medication_reminders',
      operation: isNew ? 'create_reminder' : 'update_reminder',
      payload: map,
    );
    pendingCount.value = await db.countPendingOutbox(userId);

    if (isOnline.value) {
      unawaited(drainOutbox(userId: userId, entityType: 'medication_reminders'));
    }
    return normalized;
  }

  /// Pauses or resumes a reminder offline immediately, updating Drift + local
  /// Android alarms and queueing the toggle in `sync_outbox`.
  Future<void> queueSetReminderActive({
    required String userId,
    required MedicationReminder reminder,
    required bool isActive,
  }) async {
    final db = await _db;
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final map = reminder.toJson()
      ..['is_active'] = isActive
      ..['updated_at'] = nowIso;
    if (isActive) {
      map.remove('paused_at');
      map.remove('removed_at');
      map['resumed_at'] = nowIso;
    } else {
      map['paused_at'] = nowIso;
    }

    await db.upsertReminders(
      userId,
      [map],
      isPendingSync: true,
      preservePending: false,
    );
    if (!isActive) {
      await db.cancelPendingDoseLogsForReminder(userId, reminder.id);
    }

    try {
      await NotificationService.instance
          .setCachedReminderActiveAndSyncAlarms(reminder, isActive);
    } catch (_) {}

    await db.enqueueOutbox(
      userId: userId,
      entityType: 'medication_reminders',
      operation: 'set_reminder_active',
      payload: {
        'id': reminder.id,
        'patient_id': userId,
        'is_active': isActive,
        'updated_at': nowIso,
      },
    );
    pendingCount.value = await db.countPendingOutbox(userId);

    if (isOnline.value) {
      unawaited(drainOutbox(userId: userId, entityType: 'medication_reminders'));
    }
  }

  /// Soft-deletes a reminder immediately from Drift cache + pending local dose
  /// logs + SharedPreferences/OS alarms, cancels earlier non-delete outbox
  /// ops for the same reminder, and queues `delete_reminder` in `sync_outbox`.
  Future<void> queueDeleteReminder({
    required String userId,
    required MedicationReminder reminder,
  }) async {
    final db = await _db;
    final nowIso = DateTime.now().toUtc().toIso8601String();

    await db.deleteReminderLocal(userId, reminder.id);

    try {
      await NotificationService.instance
          .removeCachedReminderAndCancelAlarms(reminder);
    } catch (_) {}

    await db.enqueueOutbox(
      userId: userId,
      entityType: 'medication_reminders',
      operation: 'delete_reminder',
      payload: {
        'id': reminder.id,
        'patient_id': userId,
        if (reminder.prescriptionId != null &&
            reminder.prescriptionId!.isNotEmpty)
          'prescription_id': reminder.prescriptionId,
        'deleted_at': nowIso,
        'updated_at': nowIso,
      },
    );
    pendingCount.value = await db.countPendingOutbox(userId);

    if (isOnline.value) {
      unawaited(drainOutbox(userId: userId, entityType: 'medication_reminders'));
    }
  }

  /// Confirms or rejects an AI report extraction draft offline and queues sync.
  Future<void> queueExtractionReviewStatus({
    required String userId,
    required String extractionId,
    required String status, // 'confirmed' | 'rejected'
  }) async {
    final db = await _db;
    await db.updateLocalExtractionReviewStatus(
      userId: userId,
      extractionId: extractionId,
      status: status,
    );
    await db.enqueueOutbox(
      userId: userId,
      entityType: 'report_extractions',
      operation: 'update_review_status',
      payload: {
        'id': extractionId,
        'extraction_id': extractionId,
        'review_status': status,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
    );
    pendingCount.value = await db.countPendingOutbox(userId);

    if (isOnline.value) {
      unawaited(drainOutbox(userId: userId, entityType: 'report_extractions'));
    }
  }

  /// Queues an offline AI chat message so it shows a clock icon ("Waiting to
  /// send") and auto-sends on reconnect. **Never** fabricates a fake medical
  /// reply when offline!
  Future<Map<String, dynamic>> queueAiChatMessage({
    required String userId,
    required String message,
    required String logDate,
    String language = 'en',
    String detailLevel = 'simple',
    Map<String, dynamic>? location,
  }) async {
    final db = await _db;
    final clientMsgId = generateUuidV4();
    final nowUtc = DateTime.now().toUtc().toIso8601String();
    final localRow = <String, dynamic>{
      'id': clientMsgId,
      'patient_id': userId,
      'log_date': logDate,
      'raw_message': message,
      'ai_reply': '',
      'created_at': nowUtc,
      'updated_at': nowUtc,
      'structured_tags': <String, dynamic>{
        'pending_offline': true,
        'status_label': 'Waiting to send',
      },
      '_pending_sync': true,
    };

    await db.upsertAiDailyLogs(userId, [localRow], isPendingSync: true);
    await db.enqueueOutbox(
      id: clientMsgId,
      userId: userId,
      entityType: 'careflow_ai_daily_logs',
      operation: 'send_ai_chat_message',
      payload: {
        'id': clientMsgId,
        'patient_id': userId,
        'message': message,
        'log_date': logDate,
        'language': language,
        'detail_level': detailLevel,
        if (location != null && location.isNotEmpty) 'location': location,
      },
    );
    pendingCount.value = await db.countPendingOutbox(userId);
    return localRow;
  }

  // ---------------------------------------------------------------------------
  // Pull-After-Push Outbox Draining (capped at 3 automatic attempts)
  // ---------------------------------------------------------------------------

  /// Drains pending outbox items for [userId] (optionally scoped to [entityType]).
  /// Always call this *before* pulling fresh rows from Supabase for the same table.
  Future<int> drainOutbox({
    required String userId,
    String? entityType,
  }) async {
    if (_draining) return 0;
    _draining = true;
    isSyncing.value = true;
    var drained = 0;

    try {
      final db = await _db;
      final items = await db.listOutbox(
        userId,
        entityType: entityType,
        maxAttempts: maxAutoAttempts,
      );
      if (items.isEmpty) {
        pendingCount.value = await db.countPendingOutbox(userId);
        return 0;
      }

      for (final item in items) {
        final payload = _decodeJsonMap(item.payloadJson);
        try {
          if (item.attempts > 0) {
            final delayMs = 400 * (1 << (item.attempts - 1));
            await Future<void>.delayed(Duration(milliseconds: delayMs));
          }
          await _dispatchOutboxItem(item.entityType, item.operation, payload);
          await db.removeOutboxItem(item.id);

          // Update local pending marker cleanly after server confirms.
          if (item.entityType == 'medication_dose_logs') {
            final doseId = (payload['id'] ?? '').toString();
            if (doseId.isNotEmpty) {
              await db.clearPendingFlagForDoseLog(userId, doseId);
            }
          } else if (item.entityType == 'careflow_ai_daily_logs') {
            final localId = (payload['id'] ?? '').toString();
            if (localId.isNotEmpty) {
              await db.deleteAiDailyLog(userId, localId);
            }
          }
          drained++;
        } catch (e) {
          final nextAttempts = item.attempts + 1;
          await db.markOutboxAttemptFailed(
            outboxId: item.id,
            nextAttempts: nextAttempts,
            error: e.toString(),
          );
          if (isNetworkError(e)) {
            isOnline.value = false;
            break;
          }
        }
      }

      pendingCount.value = await db.countPendingOutbox(userId);
      if (drained > 0) {
        lastSyncedAt.value = DateTime.now().toUtc();
      }
      return drained;
    } finally {
      _draining = false;
      isSyncing.value = false;
    }
  }

  Future<void> _dispatchOutboxItem(
    String entityType,
    String operation,
    Map<String, dynamic> payload,
  ) async {
    if (_dispatcherOverride != null) {
      await _dispatcherOverride(entityType, operation, payload);
      return;
    }

    switch (operation) {
      case 'mark_dose_taken':
        await MedicationReminderRepository()
            .markDoseTaken(
              logId: payload['log_id']?.toString() ?? payload['id']?.toString(),
              reminderId: payload['reminder_id']?.toString(),
              patientId: (payload['patient_id'] ?? '').toString(),
              medicineName: (payload['medicine_name'] ?? 'Medicine').toString(),
              dosage: payload['dosage']?.toString(),
              mealInstruction: payload['meal_instruction']?.toString(),
              scheduledAt: DateTime.tryParse(
                (payload['scheduled_at'] ?? payload['scheduled_time'] ?? '')
                    .toString(),
              ),
            )
            .timeout(networkTimeout);
        return;

      case 'mark_dose_missed':
        await MedicationReminderRepository()
            .markDoseMissed(
              logId: payload['log_id']?.toString() ?? payload['id']?.toString(),
              reminderId: payload['reminder_id']?.toString(),
              patientId: (payload['patient_id'] ?? '').toString(),
              medicineName: (payload['medicine_name'] ?? 'Medicine').toString(),
              dosage: payload['dosage']?.toString(),
              mealInstruction: payload['meal_instruction']?.toString(),
              scheduledAt: DateTime.tryParse(
                (payload['scheduled_at'] ?? payload['scheduled_time'] ?? '')
                    .toString(),
              ),
              reason: payload['notes']?.toString(),
            )
            .timeout(networkTimeout);
        return;

      case 'create_reminder':
      case 'update_reminder':
        final clean = Map<String, dynamic>.from(payload)
          ..remove('_pending_sync');
        await MedicationReminderRepository()
            .upsertReminderPayload(clean)
            .timeout(networkTimeout);
        await MedicationReminderRepository()
            .generateDoseLogs(
              reminderId: clean['id']?.toString(),
              daysAhead: 1,
            )
            .timeout(networkTimeout);
        return;

      case 'set_reminder_active':
        await MedicationReminderRepository()
            .setReminderActive(
              (payload['id'] ?? '').toString(),
              payload['is_active'] != false,
            )
            .timeout(networkTimeout);
        return;

      case 'delete_reminder':
        await MedicationReminderRepository()
            .deleteReminder(
              (payload['id'] ?? '').toString(),
              prescriptionId: payload['prescription_id']?.toString(),
            )
            .timeout(networkTimeout);
        return;

      case 'update_review_status':
        await ReportExtractionRepository()
            .updateReviewStatus(
              extractionId:
                  (payload['extraction_id'] ?? payload['id'] ?? '').toString(),
              status: (payload['review_status'] ?? 'confirmed').toString(),
            )
            .timeout(networkTimeout);
        return;

      case 'send_ai_chat_message':
        final res = await AiDailyLogRepository()
            .sendChatMessage(
              message: (payload['message'] ?? '').toString(),
              targetDate: payload['log_date']?.toString(),
              language: (payload['language'] ?? 'en').toString(),
              detailLevel: (payload['detail_level'] ?? 'simple').toString(),
              location: payload['location'] is Map
                  ? Map<String, dynamic>.from(payload['location'] as Map)
                  : null,
            )
            .timeout(const Duration(seconds: 45));
        if (res['is_error'] == true) {
          throw StateError(
            (res['error_message'] ?? 'AI chat retry failed').toString(),
          );
        }
        return;
    }
  }

  /// Helper enforcing pull-after-push ordering for any table refresh:
  /// 1) Drain pending outbox rows for [entityType]
  /// 2) Run [remotePull] with the current `sync_cursors` watermark
  /// 3) Advance watermark only after successful completion
  Future<T?> syncPullAfterPush<T>({
    required String userId,
    required String entityType,
    required Future<T> Function(DateTime? sinceWatermark) remotePull,
  }) async {
    final db = await _db;
    if (!isOnline.value) return null;

    await drainOutbox(userId: userId, entityType: entityType);
    final cursor = await db.getSyncCursor(userId, entityType);
    try {
      final result = await remotePull(cursor).timeout(networkTimeout);
      await db.setSyncCursor(userId, entityType, DateTime.now().toUtc());
      isOnline.value = true;
      lastSyncedAt.value = DateTime.now().toUtc();
      return result;
    } catch (e) {
      if (isNetworkError(e)) {
        isOnline.value = false;
      }
      debugPrint('[OfflineSyncService] pull failed for $entityType: $e');
      return null;
    }
  }

  /// Wipes ALL cached Drift records, sync cursors, outbox rows, and downloaded
  /// report files/images for [userId] on Sign Out.
  Future<void> clearUserCacheOnSignOut(String userId) async {
    if (userId.trim().isEmpty) return;
    try {
      final db = await _db;
      await db.clearUserData(userId);
    } catch (e) {
      debugPrint('[OfflineSyncService] clearUserData failed: $e');
    }
    try {
      await _fileCache.clearUserCache(userId);
    } catch (e) {
      debugPrint('[OfflineSyncService] clearUserCache failed: $e');
    }
    pendingCount.value = 0;
    lastSyncedAt.value = null;
  }

  static Map<String, dynamic> _decodeJsonMap(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return <String, dynamic>{};
  }
}
