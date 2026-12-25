import 'dart:typed_data';

import 'package:careflow/data/local/careflow_local_db.dart';
import 'package:careflow/models/medication_reminder.dart';
import 'package:careflow/services/offline_file_cache_platform.dart';
import 'package:careflow/services/offline_file_cache_service.dart';
import 'package:careflow/services/offline_sync_service.dart';
import 'package:careflow/widgets/common/offline_status_banner.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _InMemoryFileCachePlatform implements OfflineFileCachePlatform {
  final Map<String, Map<String, Uint8List>> store = {};

  @override
  bool get supportsPersistentFiles => true;

  @override
  Future<void> clearUser(String userId) async {
    store.remove(userId);
  }

  @override
  Future<String?> getFilePath({
    required String userId,
    required String fileKey,
  }) async {
    return store[userId]?.containsKey(fileKey) == true
        ? '/mock/$userId/$fileKey'
        : null;
  }

  @override
  Future<bool> hasFile({
    required String userId,
    required String fileKey,
  }) async {
    return store[userId]?.containsKey(fileKey) == true;
  }

  @override
  Future<Uint8List?> readBytes({
    required String userId,
    required String fileKey,
  }) async {
    return store[userId]?[fileKey];
  }

  @override
  Future<String?> writeBytes({
    required String userId,
    required String fileKey,
    required Uint8List bytes,
    int maxBytes = 100 * 1024 * 1024,
  }) async {
    store.putIfAbsent(userId, () => {})[fileKey] = bytes;
    return '/mock/$userId/$fileKey';
  }
}

void main() {
  final uuidV4Pattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  late CareFlowLocalDb db;
  late _InMemoryFileCachePlatform filePlatform;
  late OfflineFileCacheService fileCache;

  setUp(() {
    db = CareFlowLocalDb(NativeDatabase.memory());
    CareFlowLocalDb.setInstanceForTesting(db);
    filePlatform = _InMemoryFileCachePlatform();
    fileCache = OfflineFileCacheService(platform: filePlatform);
  });

  tearDown(() async {
    CareFlowLocalDb.setInstanceForTesting(null);
    await db.close();
  });

  test('Offline read returns cached profile, medicines, reports, and AI chats with zero network calls', () async {
    const uid = 'user-alpha';

    await db.upsertProfile(
      userId: uid,
      profile: {'id': uid, 'full_name': 'Ravi Kumar', 'role': 'patient'},
    );
    await db.upsertReminders(uid, [
      {
        'id': 'rem-1',
        'patient_id': uid,
        'medicine_name': 'Metformin 500mg',
        'dosage': '1 tablet',
        'meal_instruction': 'After food',
        'reminder_times': ['08:00', '20:00'],
        'start_date': '2026-12-01',
        'is_active': true,
        'created_at': '2026-12-01T02:00:00Z',
      },
    ]);
    await db.upsertReportExtractions(uid, [
      {
        'id': 'ext-1',
        'report_id': 'rep-1',
        'patient_id': uid,
        'storage_path': '$uid/12345_blood_test.pdf',
        'report_date': '2026-12-20',
        'overall_status': 'amber',
        'review_status': 'draft',
        'extraction_confidence': '0.94',
        'canonical_metrics': [
          {'key': 'hba1c', 'value': '6.8', 'unit': '%', 'flag': 'high'},
        ],
        'plain_summary': 'Mildly elevated HbA1c.',
      },
    ]);
    await db.upsertAiDailyLogs(uid, [
      {
        'id': 'log-1',
        'patient_id': uid,
        'log_date': '2026-12-23',
        'raw_message': 'What does my blood test say?',
        'ai_reply': 'Your HbA1c is 6.8% — discuss with your doctor.',
        'created_at': '2026-12-23T04:00:00Z',
      },
    ]);

    expect(await db.getProfileFirstName(uid), 'Ravi');
    final meds = await db.getReminders(uid, activeOnly: true);
    expect(meds.single['medicine_name'], 'Metformin 500mg');

    final reports = await db.getReportExtractions(uid);
    expect(reports.single['overall_status'], 'amber');
    expect(reports.single['review_status'], 'draft');
    expect(reports.single['extraction_confidence'], '0.94');
    expect(reports.single['storage_path'], '$uid/12345_blood_test.pdf');

    final chats = await db.getAiDailyLogs(uid, logDate: '2026-12-23');
    expect(chats.single['raw_message'], 'What does my blood test say?');
  });

  test('Offline Mark Taken writes locally, queues UUID v4 outbox item, resists stale remote overwrite, and drains on reconnect', () async {
    const uid = 'user-sync';
    final dispatched = <String>[];
    final sync = OfflineSyncService(
      dbOverride: db,
      fileCacheOverride: fileCache,
      observeLifecycle: false,
      dispatcherOverride: (entityType, operation, payload) async {
        dispatched.add('$entityType:$operation:${payload['id']}');
      },
    );
    sync.setOnlineForTesting(false);

    // Seed initial pending dose
    await db.upsertDoseLogs(uid, [
      {
        'id': 'dose-101',
        'patient_id': uid,
        'reminder_id': 'rem-101',
        'medicine_name': 'Vitamin D',
        'status': 'pending',
        'scheduled_at': '2026-12-23T03:30:00Z',
      },
    ]);

    // User taps Mark Taken while offline
    final res = await sync.queueDoseStatusChange(
      userId: uid,
      logId: 'dose-101',
      reminderId: 'rem-101',
      medicineName: 'Vitamin D',
      status: 'taken',
      scheduledAt: DateTime.utc(2026, 12, 23, 3, 30),
    );
    expect(uuidV4Pattern.hasMatch(res['outbox_id'].toString()), isTrue);
    expect(res['queued_offline'], isTrue);
    expect(sync.pendingCount.value, 1);

    // Attempt stale server overwrite while outbox item is still pending
    await db.upsertDoseLogs(uid, [
      {
        'id': 'dose-101',
        'patient_id': uid,
        'reminder_id': 'rem-101',
        'medicine_name': 'Vitamin D',
        'status': 'pending', // stale server value MUST NOT clobber offline tap!
        'scheduled_at': '2026-12-23T03:30:00Z',
      },
    ]);
    final localBeforeDrain = await db.getDoseLogs(uid);
    expect(localBeforeDrain.single['status'], 'taken');
    expect(localBeforeDrain.single['_pending_sync'], isTrue);

    // Reconnect and pull-after-push
    sync.setOnlineForTesting(true);
    await sync.syncPullAfterPush<void>(
      userId: uid,
      entityType: 'medication_dose_logs',
      remotePull: (_) async {},
    );

    expect(dispatched, ['medication_dose_logs:mark_dose_taken:dose-101']);
    expect(await db.countPendingOutbox(uid), 0);
    expect(sync.pendingCount.value, 0);
    final localAfterDrain = await db.getDoseLogs(uid);
    expect(localAfterDrain.single['status'], 'taken');
    expect(localAfterDrain.single['_pending_sync'], isNull);
    expect(await db.getSyncCursor(uid, 'medication_dose_logs'), isNotNull);
  });

  test('Outbox stops automatic retries after 3 failed attempts', () async {
    const uid = 'user-retry';
    var calls = 0;
    final sync = OfflineSyncService(
      dbOverride: db,
      fileCacheOverride: fileCache,
      observeLifecycle: false,
      dispatcherOverride: (_, _, _) async {
        calls++;
        throw Exception('500 internal server error');
      },
    );
    sync.setOnlineForTesting(false);

    await sync.queueExtractionReviewStatus(
      userId: uid,
      extractionId: 'ext-fail',
      status: 'confirmed',
    );

    sync.setOnlineForTesting(true);
    await sync.drainOutbox(userId: uid);
    await sync.drainOutbox(userId: uid);
    await sync.drainOutbox(userId: uid);
    await sync.drainOutbox(userId: uid); // 4th call must skip!

    expect(calls, 3);
  });

  test('Offline reminder add creates UUID v4 and offline AI chat queues honestly without fake reply', () async {
    const uid = 'user-offline-actions';
    final sync = OfflineSyncService(
      dbOverride: db,
      fileCacheOverride: fileCache,
      observeLifecycle: false,
      dispatcherOverride: (_, _, _) async {},
    );
    sync.setOnlineForTesting(false);

    final rem = await sync.queueUpsertReminder(
      userId: uid,
      reminder: MedicationReminder(
        id: '',
        patientId: uid,
        source: 'patient',
        medicineName: 'Zinc 50mg',
        reminderTimes: const ['20:00'],
        startDate: DateTime(2026, 12, 23),
      ),
    );
    expect(uuidV4Pattern.hasMatch(rem.id), isTrue);

    final queuedMsg = await sync.queueAiChatMessage(
      userId: uid,
      message: 'Is dizziness a side effect?',
      logDate: '2026-12-23',
    );
    expect(uuidV4Pattern.hasMatch(queuedMsg['id'].toString()), isTrue);
    expect(queuedMsg['ai_reply'], isEmpty); // NEVER fake medical reply offline!
    expect(queuedMsg['_pending_sync'], isTrue);
  });

  test('Logout wipes all cached DB rows, sync cursors, outbox items, and files for that user only', () async {
    const userA = 'user-a';
    const userB = 'user-b';

    await db.upsertProfile(userId: userA, profile: {'full_name': 'Alice'});
    await db.upsertProfile(userId: userB, profile: {'full_name': 'Bob'});
    await db.upsertReminders(userA, [
      {'id': 'ra', 'medicine_name': 'Drug A', 'created_at': '2026-12-23T00:00:00Z'},
    ]);
    await db.upsertReminders(userB, [
      {'id': 'rb', 'medicine_name': 'Drug B', 'created_at': '2026-12-23T00:00:00Z'},
    ]);
    await db.enqueueOutbox(
      userId: userA,
      entityType: 'medication_dose_logs',
      operation: 'mark_dose_taken',
      payload: {'id': 'd1'},
    );
    await db.setSyncCursor(userA, 'reports', DateTime.now().toUtc());
    await fileCache.saveBytesForStoragePath(
      userId: userA,
      storagePath: '$userA/report.pdf',
      bytes: Uint8List.fromList([1, 2, 3, 4]),
    );
    await fileCache.saveBytesForStoragePath(
      userId: userB,
      storagePath: '$userB/report.pdf',
      bytes: Uint8List.fromList([5, 6, 7, 8]),
    );

    final sync = OfflineSyncService(
      dbOverride: db,
      fileCacheOverride: fileCache,
      observeLifecycle: false,
    );
    await sync.clearUserCacheOnSignOut(userA);

    // User A wiped completely
    expect(await db.getProfile(userA), isNull);
    expect(await db.getReminders(userA), isEmpty);
    expect(await db.countPendingOutbox(userA), 0);
    expect(await db.getSyncCursor(userA, 'reports'), isNull);
    expect(
      await fileCache.isAvailableOffline(
        userId: userA,
        storagePath: '$userA/report.pdf',
      ),
      isFalse,
    );

    // User B untouched
    expect(await db.getProfileFirstName(userB), 'Bob');
    expect(await db.getReminders(userB), hasLength(1));
    expect(
      await fileCache.isAvailableOffline(
        userId: userB,
        storagePath: '$userB/report.pdf',
      ),
      isTrue,
    );
  });

  test('File cache keys strictly by durable storage_path even when signed URL rotates', () async {
    const uid = 'user-files';
    const storagePath = 'user-files/1700000_cbc_report.pdf';
    final key1 = OfflineFileCacheService.cacheKeyForStoragePath(storagePath);
    final key2 = OfflineFileCacheService.cacheKeyForStoragePath(storagePath);
    expect(key1, equals(key2));
    expect(key1.endsWith('.pdf'), isTrue);

    final payload = Uint8List.fromList([37, 80, 68, 70, 45, 49, 46, 52]);
    await fileCache.saveBytesForStoragePath(
      userId: uid,
      storagePath: storagePath,
      bytes: payload,
      mimeType: 'application/pdf',
    );

    // Even with a brand-new rotated signed URL, readCachedBytes / downloadAndCache hits cache!
    final hit = await fileCache.downloadAndCache(
      userId: uid,
      storagePath: storagePath,
      signedUrl: 'https://cwzymgamqijeoeqnnkvc.supabase.co/storage/v1/object/sign/careflow-reports/$storagePath?token=rotated-new-token',
      mimeType: 'application/pdf',
    );
    expect(hit, equals(payload));
  });

  testWidgets('OfflineStatusBanner renders slim notice offline and hides when online & synced', (tester) async {
    final sync = OfflineSyncService(
      dbOverride: db,
      fileCacheOverride: fileCache,
      observeLifecycle: false,
    );
    sync.setOnlineForTesting(true);
    sync.pendingCount.value = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              OfflineStatusBanner(syncService: sync),
              const Text('Screen Body'),
            ],
          ),
        ),
      ),
    );
    expect(find.textContaining('Offline'), findsNothing);
    expect(find.text('Screen Body'), findsOneWidget);

    sync.setOnlineForTesting(false);
    await tester.pump();
    expect(
      find.textContaining('Offline — showing saved data'),
      findsOneWidget,
    );
    expect(find.text('Screen Body'), findsOneWidget);
  });
}
