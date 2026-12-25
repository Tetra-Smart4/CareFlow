import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/medication_reminder.dart';

class MedicationReminderRepository {
  SupabaseClient get _client => Supabase.instance.client;

  static const Set<String> _optionalColumns = {
    'medicine_type',
    'frequency',
    'caretaker_contact_id',
    'paused_at',
    'resumed_at',
    'removed_at',
    'deleted_at',
  };

  static bool _isMissingColumnError(Object error) {
    final msg = error.toString().toLowerCase();
    return msg.contains('pgrst204') ||
        msg.contains('42703') ||
        (msg.contains('column') && msg.contains('does not exist'));
  }

  static bool _isMissingFunctionError(Object error) {
    final msg = error.toString().toLowerCase();
    return msg.contains('pgrst202') ||
        msg.contains('42883') ||
        (msg.contains('function') && msg.contains('does not exist')) ||
        msg.contains('could not find the function');
  }

  static Map<String, dynamic> _stripOptionalColumns(Map<String, dynamic> data) {
    final copy = Map<String, dynamic>.from(data);
    for (final col in _optionalColumns) {
      copy.remove(col);
    }
    return copy;
  }

  /// Lists live (non-deleted) reminders for [patientId] from `public.medication_reminders`.
  /// Resolves prescriber names cleanly for `source = 'doctor'` entries when
  /// `doctor_name` is missing.
  Future<List<MedicationReminder>> listReminders({
    required String patientId,
    bool activeOnly = false,
    bool throwOnError = false,
  }) async {
    try {
      var query = _client
          .from('medication_reminders')
          .select()
          .eq('patient_id', patientId);
      if (activeOnly) {
        query = query.eq('is_active', true);
      }
      final rows = await query.order('created_at', ascending: false);
      final rawList = List<Map<String, dynamic>>.from(rows)
          .where((r) => r['deleted_at'] == null)
          .toList();
      if (rawList.isEmpty) return [];

      // Resolve doctor names when doctor_name column wasn't populated
      final missingDocIds = rawList
          .where(
            (r) =>
                (r['source'] ?? '').toString().toLowerCase() == 'doctor' &&
                (r['doctor_name'] ?? '').toString().trim().isEmpty &&
                (r['added_by_user_id'] ?? '').toString().isNotEmpty,
          )
          .map((r) => r['added_by_user_id'].toString())
          .toSet()
          .toList();

      final docNames = <String, String>{};
      if (missingDocIds.isNotEmpty) {
        try {
          final profs = await _client
              .from('profiles')
              .select('id, full_name')
              .inFilter('id', missingDocIds);
          for (final p in List<Map<String, dynamic>>.from(profs)) {
            final full = (p['full_name'] ?? '').toString().trim();
            if (full.isNotEmpty) {
              docNames[p['id'].toString()] = full;
            }
          }
        } catch (_) {}
      }

      return rawList.map((r) {
        final enriched = Map<String, dynamic>.from(r);
        final docId = (r['added_by_user_id'] ?? '').toString();
        if ((enriched['doctor_name'] ?? '').toString().trim().isEmpty &&
            docNames.containsKey(docId)) {
          enriched['doctor_name'] = docNames[docId];
        }
        return MedicationReminder.fromJson(enriched);
      }).toList();
    } catch (e) {
      debugPrint('Error listing medication_reminders: $e');
      if (throwOnError) rethrow;
      return [];
    }
  }

  /// Upserts a reminder map cleanly (used by offline outbox drain), falling back
  /// only if optional new columns are not yet present in the remote schema.
  Future<void> upsertReminderPayload(Map<String, dynamic> payload) async {
    try {
      await _client.from('medication_reminders').upsert(payload);
    } catch (e) {
      if (_isMissingColumnError(e)) {
        await _client
            .from('medication_reminders')
            .upsert(_stripOptionalColumns(payload));
        return;
      }
      rethrow;
    }
  }

  /// Creates a reminder (doctor or patient) and idempotently generates today's
  /// and tomorrow's pending rows in `public.medication_dose_logs`.
  Future<MedicationReminder> createReminder({
    required String patientId,
    required String addedByUserId,
    required String source, // 'doctor' | 'patient'
    required String medicineName,
    String? medicineType,
    String dosage = '1 tablet',
    String? frequency,
    String mealInstruction = 'After food',
    required List<String> reminderTimes,
    DateTime? startDate,
    DateTime? endDate,
    int graceMinutes = 30,
    bool isActive = true,
    String? caretakerContactId,
    String? prescriptionId,
    String? doctorName,
    String timezone = 'Asia/Kolkata',
  }) async {
    final normalizedTimes = reminderTimes
        .map(MedicationReminder.normalizeHhmm)
        .whereType<String>()
        .toSet()
        .toList()
      ..sort();

    final effectiveTimes =
        normalizedTimes.isNotEmpty ? normalizedTimes : <String>['09:30'];
    final now = DateTime.now();
    final effectiveStart = startDate != null
        ? DateTime(startDate.year, startDate.month, startDate.day)
        : DateTime(now.year, now.month, now.day);

    final cleanMedName = medicineName.trim();

    // Duplicate protection: if a doctor re-saves the same prescription medicine,
    // update the existing reminder instead of creating a duplicate row.
    if (source.toLowerCase() == 'doctor' &&
        prescriptionId != null &&
        prescriptionId.isNotEmpty) {
      try {
        final existingRows = await _client
            .from('medication_reminders')
            .select()
            .eq('patient_id', patientId)
            .eq('prescription_id', prescriptionId);
        for (final row in List<Map<String, dynamic>>.from(existingRows)) {
          if (row['deleted_at'] != null) continue;
          final existingName =
              (row['medicine_name'] ?? '').toString().trim().toLowerCase();
          if (existingName == cleanMedName.toLowerCase()) {
            final existingId = row['id']?.toString() ?? '';
            if (existingId.isNotEmpty) {
              final updated = await updateReminder(existingId, {
                if (medicineType != null && medicineType.trim().isNotEmpty)
                  'medicine_type': medicineType.trim().toLowerCase(),
                'dosage': dosage.trim().isEmpty ? '1 tablet' : dosage.trim(),
                if (frequency != null && frequency.trim().isNotEmpty)
                  'frequency': frequency.trim(),
                'meal_instruction': mealInstruction.trim().isEmpty
                    ? 'After food'
                    : mealInstruction.trim(),
                'reminder_times': effectiveTimes,
                'start_date': MedicationReminder.formatDateIso(effectiveStart),
                'end_date': endDate != null
                    ? MedicationReminder.formatDateIso(
                        DateTime(endDate.year, endDate.month, endDate.day),
                      )
                    : null,
                'grace_minutes': graceMinutes,
                'is_active': isActive,
                if (caretakerContactId != null &&
                    caretakerContactId.trim().isNotEmpty)
                  'caretaker_contact_id': caretakerContactId.trim(),
                if (doctorName != null && doctorName.trim().isNotEmpty)
                  'doctor_name': doctorName.trim(),
                'timezone': timezone,
              });
              if (updated != null) return updated;
            }
          }
        }
      } catch (_) {}
    }

    final payload = <String, dynamic>{
      'patient_id': patientId,
      'added_by_user_id': addedByUserId,
      'source': source.toLowerCase() == 'doctor' ? 'doctor' : 'patient',
      if (prescriptionId != null && prescriptionId.isNotEmpty)
        'prescription_id': prescriptionId,
      if (doctorName != null && doctorName.trim().isNotEmpty)
        'doctor_name': doctorName.trim(),
      'medicine_name': cleanMedName,
      if (medicineType != null && medicineType.trim().isNotEmpty)
        'medicine_type': medicineType.trim().toLowerCase(),
      'dosage': dosage.trim().isEmpty ? '1 tablet' : dosage.trim(),
      if (frequency != null && frequency.trim().isNotEmpty)
        'frequency': frequency.trim(),
      'meal_instruction': mealInstruction.trim().isEmpty
          ? 'After food'
          : mealInstruction.trim(),
      'reminder_times': effectiveTimes,
      'start_date': MedicationReminder.formatDateIso(effectiveStart),
      if (endDate != null)
        'end_date': MedicationReminder.formatDateIso(
          DateTime(endDate.year, endDate.month, endDate.day),
        ),
      'grace_minutes': graceMinutes,
      'is_active': isActive,
      if (caretakerContactId != null && caretakerContactId.trim().isNotEmpty)
        'caretaker_contact_id': caretakerContactId.trim(),
      'timezone': timezone,
    };

    Map<String, dynamic> inserted;
    try {
      final res = await _client
          .from('medication_reminders')
          .insert(payload)
          .select()
          .single();
      inserted = Map<String, dynamic>.from(res);
    } catch (e) {
      if (_isMissingColumnError(e)) {
        final res = await _client
            .from('medication_reminders')
            .insert(_stripOptionalColumns(payload))
            .select()
            .single();
        inserted = Map<String, dynamic>.from(res);
      } else {
        rethrow;
      }
    }

    final reminder = MedicationReminder.fromJson(inserted);
    await generateDoseLogs(reminderId: reminder.id, daysAhead: 1);
    return reminder;
  }

  /// Updates an existing reminder, supersedes stale pending dose logs when
  /// times/end_date/is_active change, and regenerates upcoming pending logs.
  /// Throws if RLS blocks the update or 0 rows matched.
  Future<MedicationReminder?> updateReminder(
    String reminderId,
    Map<String, dynamic> updates,
  ) async {
    final scheduleChanged = updates.containsKey('reminder_times') ||
        updates.containsKey('end_date') ||
        updates.containsKey('start_date') ||
        updates.containsKey('is_active');

    Map<String, dynamic>? row;
    try {
      final res = await _client
          .from('medication_reminders')
          .update(updates)
          .eq('id', reminderId)
          .select()
          .maybeSingle();
      row = res != null ? Map<String, dynamic>.from(res) : null;
    } catch (e) {
      if (_isMissingColumnError(e)) {
        final stripped = _stripOptionalColumns(updates);
        if (stripped.isEmpty) rethrow;
        final res = await _client
            .from('medication_reminders')
            .update(stripped)
            .eq('id', reminderId)
            .select()
            .maybeSingle();
        row = res != null ? Map<String, dynamic>.from(res) : null;
      } else {
        rethrow;
      }
    }

    if (row == null) {
      throw StateError(
        'Could not update medicine reminder. Please check your permissions or refresh and try again.',
      );
    }
    final reminder = MedicationReminder.fromJson(row);

    if (scheduleChanged) {
      await supersedePendingLogs(reminder.id);
    }
    if (reminder.isActive && !reminder.isDeleted) {
      await generateDoseLogs(
        reminderId: reminder.id,
        daysAhead: 1,
        skipPast: updates['is_active'] == true,
      );
    }
    return reminder;
  }

  /// Marks unnotified pending dose logs for [reminderId] as cancelled/superseded
  /// so stale reminder times never trigger false missed-dose alerts.
  Future<void> supersedePendingLogs(
    String reminderId, {
    DateTime? onlyAfter,
  }) async {
    if (reminderId.isEmpty) return;
    try {
      await _client.rpc(
        'careflow_supersede_pending_reminder_logs',
        params: {
          'p_reminder_id': reminderId,
          if (onlyAfter != null)
            'p_only_after': onlyAfter.toUtc().toIso8601String(),
        },
      );
    } catch (e) {
      debugPrint('careflow_supersede_pending_reminder_logs fallback: $e');
      try {
        var query = _client
            .from('medication_dose_logs')
            .update({
              'status': 'cancelled',
              'superseded_at': DateTime.now().toUtc().toIso8601String(),
            })
            .eq('reminder_id', reminderId)
            .eq('status', 'pending')
            .isFilter('notified_missed_at', null);
        if (onlyAfter != null) {
          query = query.gte('scheduled_at', onlyAfter.toUtc().toIso8601String());
        }
        await query;
      } catch (_) {}
    }
  }

  /// Pauses or resumes a reminder without deleting dose history.
  /// Calls `careflow_set_medicine_reminder_active` RPC when available and
  /// verifies a row was actually updated in fallback mode so RLS rejections
  /// never silently revert.
  Future<void> setReminderActive(String reminderId, bool isActive) async {
    if (reminderId.trim().isEmpty) {
      throw ArgumentError('Reminder ID is required.');
    }

    try {
      final res = await _client.rpc(
        'careflow_set_medicine_reminder_active',
        params: {
          'p_reminder_id': reminderId,
          'p_is_active': isActive,
        },
      );
      if (res is Map && res['success'] == false) {
        throw StateError(
          (res['error'] ?? 'Could not update reminder status.').toString(),
        );
      }
      return;
    } catch (e) {
      if (!_isMissingFunctionError(e)) {
        rethrow;
      }
    }

    final nowIso = DateTime.now().toUtc().toIso8601String();
    final fullUpdate = <String, dynamic>{
      'is_active': isActive,
      if (isActive) ...{
        'paused_at': null,
        'resumed_at': nowIso,
        'removed_at': null,
      } else ...{
        'paused_at': nowIso,
      },
      'updated_at': nowIso,
    };

    Map<String, dynamic>? updated;
    try {
      final res = await _client
          .from('medication_reminders')
          .update(fullUpdate)
          .eq('id', reminderId)
          .select('id')
          .maybeSingle();
      updated = res != null ? Map<String, dynamic>.from(res) : null;
    } catch (e) {
      if (_isMissingColumnError(e)) {
        final res = await _client
            .from('medication_reminders')
            .update({'is_active': isActive})
            .eq('id', reminderId)
            .select('id')
            .maybeSingle();
        updated = res != null ? Map<String, dynamic>.from(res) : null;
      } else {
        rethrow;
      }
    }

    if (updated == null) {
      throw StateError(
        'Could not ${isActive ? 'resume' : 'pause'} this medicine. Permission was denied or the record no longer exists.',
      );
    }

    if (isActive) {
      await generateDoseLogs(
        reminderId: reminderId,
        daysAhead: 1,
        skipPast: true,
      );
    } else {
      await supersedePendingLogs(reminderId);
    }
  }

  /// Soft-deletes a reminder cleanly via `careflow_delete_medicine_reminder`
  /// RPC so FK-protected permanent taken/missed dose history is preserved
  /// while pending doses, alerts, and reminders stop immediately.
  Future<void> deleteReminder(
    String reminderId, {
    String? prescriptionId,
  }) async {
    if (reminderId.trim().isEmpty) {
      throw ArgumentError('Reminder ID is required.');
    }

    try {
      final res = await _client.rpc(
        'careflow_delete_medicine_reminder',
        params: {'p_reminder_id': reminderId},
      );
      if (res is Map && res['success'] == false) {
        throw StateError(
          (res['error'] ?? 'Could not delete medicine.').toString(),
        );
      }
      return;
    } catch (e) {
      if (!_isMissingFunctionError(e)) {
        rethrow;
      }
    }

    final nowIso = DateTime.now().toUtc().toIso8601String();
    Map<String, dynamic>? updated;
    try {
      final res = await _client
          .from('medication_reminders')
          .update({
            'is_active': false,
            'removed_at': nowIso,
            'deleted_at': nowIso,
            'paused_at': null,
            'updated_at': nowIso,
          })
          .eq('id', reminderId)
          .select('id')
          .maybeSingle();
      updated = res != null ? Map<String, dynamic>.from(res) : null;
    } catch (e) {
      if (_isMissingColumnError(e)) {
        try {
          final res = await _client
              .from('medication_reminders')
              .update({
                'is_active': false,
                'removed_at': nowIso,
              })
              .eq('id', reminderId)
              .select('id')
              .maybeSingle();
          updated = res != null ? Map<String, dynamic>.from(res) : null;
        } catch (e2) {
          if (_isMissingColumnError(e2)) {
            final res = await _client
                .from('medication_reminders')
                .update({'is_active': false})
                .eq('id', reminderId)
                .select('id')
                .maybeSingle();
            updated = res != null ? Map<String, dynamic>.from(res) : null;
          } else {
            rethrow;
          }
        }
      } else {
        rethrow;
      }
    }

    if (updated == null) {
      throw StateError(
        'Could not delete this medicine. Permission was denied or the record no longer exists.',
      );
    }

    await supersedePendingLogs(reminderId);

    if (prescriptionId != null && prescriptionId.isNotEmpty) {
      try {
        await _client
            .from('careflow_prescriptions')
            .update({'status': 'discontinued'})
            .eq('id', prescriptionId);
      } catch (_) {}
      try {
        await _client
            .from('careflow_scheduled_doses')
            .update({'status': 'skipped'})
            .eq('prescription_id', prescriptionId)
            .inFilter('status', ['pending', 'scheduled']);
      } catch (_) {}
    }
  }

  /// Backward-compatible wrapper calling [deleteReminder].
  Future<void> softRemoveReminder(
    String reminderId, {
    String? prescriptionId,
  }) =>
      deleteReminder(reminderId, prescriptionId: prescriptionId);

  /// Fetches full day-by-day `medication_dose_logs` history for a single reminder/medicine.
  Future<List<Map<String, dynamic>>> listDoseLogsForMedicine({
    required String patientId,
    String? reminderId,
    String? medicineName,
    int limit = 120,
  }) async {
    try {
      var q = _client
          .from('medication_dose_logs')
          .select()
          .eq('patient_id', patientId);
      if (reminderId != null && reminderId.isNotEmpty) {
        q = q.eq('reminder_id', reminderId);
      } else if (medicineName != null && medicineName.trim().isNotEmpty) {
        q = q.ilike('medicine_name', medicineName.trim());
      }
      final rows = await q.order('scheduled_at', ascending: false).limit(limit);
      return List<Map<String, dynamic>>.from(rows);
    } catch (e) {
      debugPrint('listDoseLogsForMedicine fallback: $e');
      return const [];
    }
  }

  /// Calls the idempotent Supabase RPC that populates pending `medication_dose_logs`.
  Future<void> generateDoseLogs({
    String? reminderId,
    int daysAhead = 1,
    bool skipPast = false,
  }) async {
    try {
      await _client.rpc(
        'careflow_generate_reminder_dose_logs',
        params: {
          if (reminderId != null && reminderId.isNotEmpty)
            'p_reminder_id': reminderId,
          'p_days_ahead': daysAhead,
          if (skipPast) 'p_skip_past': true,
        },
      );
    } catch (e) {
      if (skipPast && _isMissingFunctionError(e)) {
        try {
          await _client.rpc(
            'careflow_generate_reminder_dose_logs',
            params: {
              if (reminderId != null && reminderId.isNotEmpty)
                'p_reminder_id': reminderId,
              'p_days_ahead': daysAhead,
            },
          );
          return;
        } catch (_) {}
      }
      debugPrint('careflow_generate_reminder_dose_logs skipped: $e');
    }
  }

  /// Fetches `medication_dose_logs` rows for [patientId] on local [day].
  Future<List<Map<String, dynamic>>> listDoseLogsForDay({
    required String patientId,
    DateTime? day,
  }) async {
    final target = day ?? DateTime.now();
    final startUtc =
        DateTime(target.year, target.month, target.day).toUtc().toIso8601String();
    final endUtc = DateTime(
      target.year,
      target.month,
      target.day,
      23,
      59,
      59,
      999,
    ).toUtc().toIso8601String();

    try {
      final rows = await _client
          .from('medication_dose_logs')
          .select()
          .eq('patient_id', patientId)
          .or(
            'and(scheduled_at.gte.$startUtc,scheduled_at.lte.$endUtc),'
            'and(scheduled_time.gte.$startUtc,scheduled_time.lte.$endUtc)',
          )
          .order('scheduled_at', ascending: true);
      return List<Map<String, dynamic>>.from(rows);
    } catch (e) {
      debugPrint('Fallback dose logs query: $e');
      try {
        final rows = await _client
            .from('medication_dose_logs')
            .select()
            .eq('patient_id', patientId)
            .order('created_at', ascending: false)
            .limit(100);
        final list = List<Map<String, dynamic>>.from(rows);
        return list.where((row) {
          final raw = (row['scheduled_at'] ?? row['scheduled_time'] ?? '')
              .toString();
          final dt = DateTime.tryParse(raw)?.toLocal();
          if (dt == null) return false;
          return dt.year == target.year &&
              dt.month == target.month &&
              dt.day == target.day;
        }).toList();
      } catch (_) {
        return [];
      }
    }
  }

  /// Marks a reminder dose as `taken` in `public.medication_dose_logs` so
  /// follow-up missed-dose push alerts are cancelled immediately.
  Future<Map<String, dynamic>> markDoseTaken({
    String? logId,
    String? reminderId,
    required String patientId,
    required String medicineName,
    String? dosage,
    String? mealInstruction,
    DateTime? scheduledAt,
  }) async {
    final nowUtc = DateTime.now().toUtc().toIso8601String();

    if (logId != null && logId.isNotEmpty) {
      try {
        final res = await _client.rpc(
          'careflow_mark_reminder_dose_taken',
          params: {'p_log_id': logId},
        );
        if (res is Map && res['success'] == true) {
          return Map<String, dynamic>.from(res);
        }
      } catch (_) {}

      try {
        await _client.from('medication_dose_logs').update({
          'status': 'taken',
          'taken_at': nowUtc,
          'reported_at': nowUtc,
        }).eq('id', logId);
        return {'success': true, 'id': logId, 'status': 'taken'};
      } catch (_) {}
    }

    // Try matching existing pending log by reminder_id + scheduled_at
    if (reminderId != null && reminderId.isNotEmpty && scheduledAt != null) {
      final schedUtc = scheduledAt.toUtc().toIso8601String();
      try {
        final updated = await _client
            .from('medication_dose_logs')
            .update({
              'status': 'taken',
              'taken_at': nowUtc,
              'reported_at': nowUtc,
            })
            .eq('reminder_id', reminderId)
            .eq('scheduled_at', schedUtc)
            .select('id')
            .maybeSingle();
        if (updated != null) {
          return {
            'success': true,
            'id': updated['id'].toString(),
            'status': 'taken',
          };
        }
      } catch (_) {}

      try {
        final inserted = await _client
            .from('medication_dose_logs')
            .insert({
              'reminder_id': reminderId,
              'patient_id': patientId,
              'medicine_name': medicineName,
              'dosage': dosage ?? '1 tablet',
              'scheduled_at': schedUtc,
              'scheduled_time': schedUtc,
              'status': 'taken',
              'taken_at': nowUtc,
              'reported_at': nowUtc,
              'notes': mealInstruction,
            })
            .select('id')
            .single();
        return {
          'success': true,
          'id': inserted['id'].toString(),
          'status': 'taken',
        };
      } catch (_) {}
    }

    return {'success': true, 'status': 'taken'};
  }

  /// Marks a reminder dose as `missed` in `public.medication_dose_logs`.
  Future<Map<String, dynamic>> markDoseMissed({
    String? logId,
    String? reminderId,
    required String patientId,
    required String medicineName,
    String? dosage,
    String? mealInstruction,
    DateTime? scheduledAt,
    String? reason,
  }) async {
    final nowUtc = DateTime.now().toUtc().toIso8601String();

    if (logId != null && logId.isNotEmpty) {
      try {
        await _client.from('medication_dose_logs').update({
          'status': 'missed',
          'reported_at': nowUtc,
          if (reason != null && reason.isNotEmpty) 'notes': reason,
        }).eq('id', logId);
        return {'success': true, 'id': logId, 'status': 'missed'};
      } catch (_) {}
    }

    if (reminderId != null && reminderId.isNotEmpty && scheduledAt != null) {
      final schedUtc = scheduledAt.toUtc().toIso8601String();
      try {
        final inserted = await _client
            .from('medication_dose_logs')
            .insert({
              'reminder_id': reminderId,
              'patient_id': patientId,
              'medicine_name': medicineName,
              'dosage': dosage ?? '1 tablet',
              'scheduled_at': schedUtc,
              'scheduled_time': schedUtc,
              'status': 'missed',
              'reported_at': nowUtc,
              'notes': reason ?? mealInstruction,
            })
            .select('id')
            .single();
        return {
          'success': true,
          'id': inserted['id'].toString(),
          'status': 'missed',
        };
      } catch (_) {}
    }

    return {'success': true, 'status': 'missed'};
  }

  /// Upserts the current device's FCM token into `public.user_fcm_tokens`
  /// (via SECURITY DEFINER RPC so account switching on one phone works cleanly).
  Future<bool> upsertFcmToken(
    String token, {
    String devicePlatform = 'android',
  }) async {
    final clean = token.trim();
    if (clean.isEmpty) return false;

    try {
      await _client.rpc(
        'careflow_upsert_fcm_token',
        params: {
          'p_fcm_token': clean,
          'p_device_platform': devicePlatform,
        },
      );
      return true;
    } catch (_) {
      try {
        final uid = _client.auth.currentUser?.id;
        if (uid == null) return false;
        await _client.from('user_fcm_tokens').upsert(
          {
            'user_id': uid,
            'fcm_token': clean,
            'device_platform': devicePlatform,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          },
          onConflict: 'fcm_token',
        );
        return true;
      } catch (e) {
        debugPrint('Failed to upsert FCM token: $e');
        return false;
      }
    }
  }

  /// Removes the current device's FCM token from `public.user_fcm_tokens` on logout.
  Future<void> deleteFcmToken(String token) async {
    final clean = token.trim();
    if (clean.isEmpty) return;

    try {
      await _client.rpc(
        'careflow_delete_fcm_token',
        params: {'p_fcm_token': clean},
      );
    } catch (_) {
      try {
        await _client
            .from('user_fcm_tokens')
            .delete()
            .eq('fcm_token', clean);
      } catch (_) {}
    }
  }

  /// Combines today's due `medication_reminders` entries with matching
  /// `medication_dose_logs` rows into chronological dose cards ready for UI.
  static List<Map<String, dynamic>> buildTodayDoseMaps({
    required List<MedicationReminder> reminders,
    required List<Map<String, dynamic>> doseLogs,
    DateTime? day,
  }) {
    final target = MedicationReminder.istToday(override: day);
    final logByReminderTime = <String, Map<String, dynamic>>{};

    for (final log in doseLogs) {
      final remId = (log['reminder_id'] ?? '').toString();
      if (remId.isEmpty) continue;
      final rawStatus = (log['status'] ?? '').toString().toLowerCase();
      if (rawStatus == 'cancelled' || log['superseded_at'] != null) continue;
      final rawDt =
          (log['scheduled_at'] ?? log['scheduled_time'] ?? '').toString();
      final parsedDt = DateTime.tryParse(rawDt);
      if (parsedDt == null) continue;
      final dt = MedicationReminder.toIstWallClock(parsedDt);
      if (dt.year != target.year ||
          dt.month != target.month ||
          dt.day != target.day) {
        continue;
      }
      final hhmm =
          '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
      logByReminderTime['$remId|$hhmm'] = log;
    }

    final result = <Map<String, dynamic>>[];

    for (final rem in reminders) {
      if (!rem.isActive || rem.isDeleted) continue;
      if (!rem.isDueOn(target)) continue;
      for (final hhmm in rem.reminderTimes) {
        final parsed = MedicationReminder.parseHhmm(hhmm);
        final schedLocal = DateTime(
          target.year,
          target.month,
          target.day,
          parsed.hour,
          parsed.minute,
        );
        final matchedLog = logByReminderTime['${rem.id}|$hhmm'];
        final rawStatus =
            (matchedLog?['status'] ?? 'pending').toString().toLowerCase();
        final normStatus = rawStatus == 'scheduled'
            ? 'pending'
            : (rawStatus == 'not_taken' ? 'missed' : rawStatus);

        result.add({
          'id': matchedLog?['id']?.toString() ?? 'rem_${rem.id}_$hhmm',
          'log_id': matchedLog?['id']?.toString(),
          'reminder_id': rem.id,
          'patient_id': rem.patientId,
          'prescription_id': rem.prescriptionId,
          'medicine_name': rem.medicineName,
          'dosage': rem.dosage,
          'meal_instruction': rem.mealInstruction,
          'instructions': rem.mealInstruction,
          'time_hhmm': hhmm,
          'scheduled_time': schedLocal.toIso8601String(),
          'scheduled_at': schedLocal.toIso8601String(),
          'status': normStatus,
          'taken_at': matchedLog?['taken_at']?.toString(),
          'reminder_source': rem.source,
          'doctor_name': rem.doctorName,
          'is_reminder_active': rem.isActive,
          'period_group': MedicationReminder.periodGroupForHhmm(hhmm),
          'end_date': rem.endDate != null
              ? MedicationReminder.formatDateIso(rem.endDate!)
              : null,
          'start_date': MedicationReminder.formatDateIso(rem.startDate),
          'grace_minutes': rem.graceMinutes,
          '_source': 'reminder',
          '_reminder': rem,
        });
      }
    }

    result.sort((a, b) {
      final tA = (a['time_hhmm'] ?? a['scheduled_time'] ?? '').toString();
      final tB = (b['time_hhmm'] ?? b['scheduled_time'] ?? '').toString();
      return tA.compareTo(tB);
    });
    return result;
  }

  /// Returns paused/archived reminders (explicitly paused, not deleted or merely finished).
  static List<MedicationReminder> buildPausedReminders(
    List<MedicationReminder> reminders,
  ) {
    return reminders.where((r) => !r.isActive && !r.isDeleted).toList();
  }

  /// Returns active reminders whose fixed-day course finished before IST today.
  static List<MedicationReminder> buildCompletedReminders(
    List<MedicationReminder> reminders, {
    DateTime? nowOverride,
  }) {
    final today = MedicationReminder.istToday(override: nowOverride);
    return reminders.where((r) {
      if (!r.isActive || r.isDeleted || r.endDate == null) return false;
      final endDay =
          DateTime(r.endDate!.year, r.endDate!.month, r.endDate!.day);
      return today.isAfter(endDay);
    }).toList();
  }
}
