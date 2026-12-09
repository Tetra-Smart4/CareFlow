import 'package:supabase_flutter/supabase_flutter.dart';

class QueueRepository {
  SupabaseClient get client => Supabase.instance.client;

  /// Loads queue entries from live `careflow_queue`.
  Future<List<Map<String, dynamic>>> list({
    String? doctorId,
    String? clinicId,
    String? status,
  }) async {
    try {
      var q = client.from('careflow_queue').select();
      if (doctorId != null && doctorId.isNotEmpty) {
        q = q.eq('doctor_id', doctorId);
      }
      if (clinicId != null && clinicId.isNotEmpty) {
        q = q.eq('clinic_id', clinicId);
      }
      if (status != null && status.isNotEmpty) {
        q = q.eq('status', status.toUpperCase());
      }
      final data = await q.order('token_no', ascending: true);
      return List<Map<String, dynamic>>.from(data);
    } catch (_) {
      var q = client.from('careflow_queue').select();
      if (doctorId != null && doctorId.isNotEmpty) {
        q = q.eq('doctor_id', doctorId);
      }
      final data = await q;
      return List<Map<String, dynamic>>.from(data);
    }
  }

  /// Fetches live clinic queue counter row from `careflow_queue_counters`.
  Future<Map<String, dynamic>> getCounter(String clinicId) async {
    try {
      final row = await client
          .from('careflow_queue_counters')
          .select()
          .eq('clinic_id', clinicId)
          .maybeSingle();
      if (row != null) return Map<String, dynamic>.from(row);
    } catch (_) {}
    return {
      'clinic_id': clinicId,
      'now_serving': 0,
      'current_token': 0,
    };
  }

  /// Patient or clinic joins live queue (supports atomic QR scan RPC when `qr_token` & `clinic_id` are supplied).
  Future<Map<String, dynamic>> checkIn(Map<String, dynamic> values) async {
    final qrToken = values['qr_token']?.toString().trim();
    final clinicId = values['clinic_id']?.toString().trim();
    if (qrToken != null &&
        qrToken.isNotEmpty &&
        clinicId != null &&
        clinicId.isNotEmpty) {
      final rpcRes = await client.rpc(
        'careflow_clinic_scan_qr',
        params: {
          'p_qr_token': qrToken,
          'p_clinic_id': clinicId,
        },
      );
      final map = rpcRes is Map
          ? Map<String, dynamic>.from(rpcRes)
          : <String, dynamic>{'success': true};
      if (map['success'] == true && map['appointment_id'] != null) {
        await _syncQueueRowForAppointment(map);
      }
      return map;
    }

    final payload = Map<String, dynamic>.from(values);
    if (!payload.containsKey('status')) {
      payload['status'] = 'WAITING';
    }
    final data = await client
        .from('careflow_queue')
        .insert(payload)
        .select()
        .single();
    return {
      ...Map<String, dynamic>.from(data),
      'success': true,
      if (!data.containsKey('token_number') && data['token_no'] != null)
        'token_number': data['token_no'],
    };
  }

  Future<void> _syncQueueRowForAppointment(Map<String, dynamic> scanResult) async {
    try {
      final apptId = scanResult['appointment_id']?.toString();
      if (apptId == null || apptId.isEmpty) return;

      final existing = await client
          .from('careflow_queue')
          .select('id')
          .eq('appointment_id', apptId)
          .maybeSingle();
      if (existing != null) return;

      String? patientName;
      final pid = scanResult['patient_id']?.toString();
      if (pid != null && pid.isNotEmpty) {
        final prof = await client
            .from('profiles')
            .select('full_name')
            .eq('id', pid)
            .maybeSingle();
        patientName = prof?['full_name']?.toString();
      }

      await client.from('careflow_queue').insert({
        'appointment_id': apptId,
        'clinic_id': scanResult['clinic_id'],
        'doctor_id': scanResult['doctor_id'],
        'patient_id': pid,
        'patient_name': ?patientName,
        'token_no': scanResult['token_number'],
        'status': 'WAITING',
      });
    } catch (_) {}
  }

  /// Loads unified today's token queue for a clinic (merging `careflow_queue`
  /// and today's `careflow_appointments` with patient & doctor names).
  Future<List<Map<String, dynamic>>> listClinicTodayQueue(String clinicId) async {
    final now = DateTime.now();
    final todayStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    List<Map<String, dynamic>> queueRows = [];
    List<Map<String, dynamic>> apptRows = [];

    try {
      final qData = await client
          .from('careflow_queue')
          .select()
          .eq('clinic_id', clinicId)
          .order('token_no', ascending: true);
      queueRows = List<Map<String, dynamic>>.from(qData);
    } catch (_) {}

    try {
      final aData = await client
          .from('careflow_appointments')
          .select()
          .eq('clinic_id', clinicId)
          .eq('appointment_date', todayStr)
          .inFilter('status', [
            'checked_in',
            'waiting',
            'called',
            'in_consultation',
            'completed',
          ])
          .order('token_number', ascending: true);
      apptRows = List<Map<String, dynamic>>.from(aData);
    } catch (_) {}

    final byApptId = <String, Map<String, dynamic>>{};
    final standalone = <Map<String, dynamic>>[];

    for (final a in apptRows) {
      final apptId = a['id']?.toString() ?? '';
      if (apptId.isEmpty) continue;
      byApptId[apptId] = {
        ...a,
        'appointment_id': apptId,
        'token_number': (a['token_number'] as num?)?.toInt() ?? 0,
        'status': (a['status'] ?? 'checked_in').toString().toLowerCase(),
      };
    }

    for (final q in queueRows) {
      final createdStr = (q['created_at'] ?? '').toString();
      final isToday = createdStr.isEmpty || createdStr.startsWith(todayStr);
      final apptId = q['appointment_id']?.toString() ?? '';
      final token = (q['token_no'] ?? q['token_number'] as num?) is num
          ? ((q['token_no'] ?? q['token_number']) as num).toInt()
          : 0;
      final qStatus = _normalizeStatus(q['status']?.toString() ?? 'WAITING');

      if (apptId.isNotEmpty && byApptId.containsKey(apptId)) {
        final merged = byApptId[apptId]!;
        merged['queue_id'] = q['id']?.toString();
        if ((merged['token_number'] as int? ?? 0) == 0 && token > 0) {
          merged['token_number'] = token;
        }
        if ((merged['patient_name'] ?? '').toString().trim().isEmpty &&
            (q['patient_name'] ?? '').toString().trim().isNotEmpty) {
          merged['patient_name'] = q['patient_name'];
        }
        // Keep the further-progressed status if careflow_queue was updated directly
        if (_statusRank(qStatus) > _statusRank(merged['status'].toString())) {
          merged['status'] = qStatus;
        }
      } else if (isToday) {
        standalone.add({
          ...q,
          'queue_id': q['id']?.toString(),
          'token_number': token,
          'status': qStatus,
        });
      }
    }

    final mergedList = <Map<String, dynamic>>[
      ...byApptId.values,
      ...standalone,
    ];

    // Enrich missing patient & doctor names
    final idsToFetch = <String>{};
    for (final item in mergedList) {
      final pName = (item['patient_name'] ?? '').toString().trim();
      final dName = (item['doctor_name'] ?? '').toString().trim();
      final pid = item['patient_id']?.toString() ?? '';
      final did = item['doctor_id']?.toString() ?? '';
      if (pName.isEmpty && pid.isNotEmpty) idsToFetch.add(pid);
      if (dName.isEmpty && did.isNotEmpty) idsToFetch.add(did);
    }

    if (idsToFetch.isNotEmpty) {
      try {
        final profiles = await client
            .from('profiles')
            .select('id, full_name')
            .inFilter('id', idsToFetch.toList());
        final nameMap = <String, String>{};
        for (final p in profiles) {
          final id = p['id']?.toString() ?? '';
          final name = p['full_name']?.toString().trim() ?? '';
          if (id.isNotEmpty && name.isNotEmpty) nameMap[id] = name;
        }
        for (final item in mergedList) {
          final pid = item['patient_id']?.toString() ?? '';
          final did = item['doctor_id']?.toString() ?? '';
          if ((item['patient_name'] ?? '').toString().trim().isEmpty &&
              nameMap.containsKey(pid)) {
            item['patient_name'] = nameMap[pid];
          }
          if ((item['doctor_name'] ?? '').toString().trim().isEmpty &&
              nameMap.containsKey(did)) {
            item['doctor_name'] = nameMap[did];
          }
        }
      } catch (_) {}
    }

    mergedList.sort((a, b) {
      final ta = (a['token_number'] as num?)?.toInt() ?? 0;
      final tb = (b['token_number'] as num?)?.toInt() ?? 0;
      return ta.compareTo(tb);
    });
    return mergedList;
  }

  static String _normalizeStatus(String raw) {
    final s = raw.trim().toLowerCase();
    if (s == 'waiting' || s == 'checked_in') return 'checked_in';
    if (s == 'called') return 'called';
    if (s == 'in_consultation') return 'in_consultation';
    if (s == 'completed') return 'completed';
    if (s == 'no_show') return 'no_show';
    if (s == 'cancelled') return 'cancelled';
    return s;
  }

  static int _statusRank(String s) {
    switch (s) {
      case 'checked_in':
        return 1;
      case 'called':
        return 2;
      case 'in_consultation':
        return 3;
      case 'completed':
      case 'no_show':
      case 'cancelled':
        return 4;
      default:
        return 0;
    }
  }

  /// Update queue status: WAITING -> CALLED -> IN_CONSULTATION -> COMPLETED (syncing appointment when present)
  Future<void> updateStatus(
    String id,
    String status, {
    String? queueId,
    String? appointmentId,
  }) async {
    final upper = status.toUpperCase();
    final lower = status.toLowerCase();
    final updates = <String, dynamic>{
      'status': upper,
    };
    if (upper == 'CALLED') {
      updates['called_at'] = DateTime.now().toIso8601String();
    } else if (upper == 'IN_CONSULTATION') {
      updates['consultation_start'] = DateTime.now().toIso8601String();
    } else if (upper == 'COMPLETED') {
      updates['consultation_end'] = DateTime.now().toIso8601String();
    }

    final targetQueueId = queueId ?? id;
    try {
      await client.from('careflow_queue').update(updates).eq('id', targetQueueId);
    } catch (_) {}

    final resolvedApptId = appointmentId ?? (queueId == null ? id : null);
    if (resolvedApptId != null && resolvedApptId.isNotEmpty) {
      final apptStatus = lower == 'waiting' ? 'checked_in' : lower;
      final apptUpdates = <String, dynamic>{'status': apptStatus};
      if (apptStatus == 'in_consultation') {
        apptUpdates['consultation_started_at'] =
            DateTime.now().toUtc().toIso8601String();
      } else if (apptStatus == 'completed') {
        apptUpdates['consultation_completed_at'] =
            DateTime.now().toUtc().toIso8601String();
      }
      try {
        await client
            .from('careflow_appointments')
            .update(apptUpdates)
            .eq('id', resolvedApptId);
      } catch (_) {}
      try {
        await client
            .from('careflow_queue')
            .update(updates)
            .eq('appointment_id', resolvedApptId);
      } catch (_) {}
    }
  }

  /// Clinic-level race-safe "Call Next Patient" backed by `careflow_call_next_patient` RPC (`FOR UPDATE SKIP LOCKED`).
  Future<Map<String, dynamic>> callNext(String clinicId) async {
    final rpcRes = await client.rpc(
      'careflow_call_next_patient',
      params: {'p_clinic_id': clinicId},
    );
    final res = rpcRes is Map
        ? Map<String, dynamic>.from(rpcRes)
        : <String, dynamic>{'success': false};

    if (res['success'] == true && res['appointment_id'] != null) {
      try {
        await client
            .from('careflow_queue')
            .update({'status': 'IN_CONSULTATION'})
            .eq('appointment_id', res['appointment_id']);
      } catch (_) {}
    }

    return res;
  }

  /// Doctor's "Call Next Patient" workflow:
  /// Calls `careflow_call_next_patient` RPC (`FOR UPDATE SKIP LOCKED`) when a clinic context
  /// is present and keeps `careflow_queue` synchronized for Realtime views.
  Future<Map<String, dynamic>?> callNextPatient(String doctorId) async {
    try {
      // Mark currently active entries for this doctor as COMPLETED first
      final active = await client
          .from('careflow_queue')
          .select('id, appointment_id, clinic_id')
          .eq('doctor_id', doctorId)
          .inFilter('status', ['CALLED', 'IN_CONSULTATION']);

      String? clinicId;
      for (final row in active) {
        clinicId ??= row['clinic_id']?.toString();
        await updateStatus(row['id'].toString(), 'COMPLETED');
        if (row['appointment_id'] != null) {
          await client
              .from('careflow_appointments')
              .update({'status': 'completed'})
              .eq('id', row['appointment_id']);
        }
      }

      if (clinicId == null || clinicId.isEmpty) {
        final nextQueueRow = await client
            .from('careflow_queue')
            .select('clinic_id')
            .eq('doctor_id', doctorId)
            .eq('status', 'WAITING')
            .order('token_no', ascending: true)
            .limit(1)
            .maybeSingle();
        clinicId = nextQueueRow?['clinic_id']?.toString();
      }

      if (clinicId == null || clinicId.isEmpty) {
        final assoc = await client
            .from('clinic_doctors')
            .select('clinic_id')
            .eq('doctor_id', doctorId)
            .eq('active', true)
            .limit(1)
            .maybeSingle();
        clinicId = assoc?['clinic_id']?.toString();
      }

      if (clinicId != null && clinicId.isNotEmpty) {
        final rpcRes = await client.rpc(
          'careflow_call_next_patient',
          params: {'p_clinic_id': clinicId},
        );
        if (rpcRes is Map && rpcRes['success'] == true) {
          final apptId = rpcRes['appointment_id']?.toString();
          final tokenNo = rpcRes['now_serving'];
          if (apptId != null && apptId.isNotEmpty) {
            final matchingQueue = await client
                .from('careflow_queue')
                .select()
                .eq('appointment_id', apptId)
                .maybeSingle();
            if (matchingQueue != null) {
              await updateStatus(matchingQueue['id'].toString(), 'CALLED');
              return {
                ...Map<String, dynamic>.from(matchingQueue),
                'status': 'CALLED',
                'token_no': matchingQueue['token_no'] ?? tokenNo,
              };
            }
          }
          return {
            ...Map<String, dynamic>.from(rpcRes),
            'token_no': tokenNo,
            'status': 'CALLED',
          };
        }
      }

      // Graceful fallback for walk-in queue rows not backed by an appointment row
      final nextList = await client
          .from('careflow_queue')
          .select()
          .eq('doctor_id', doctorId)
          .eq('status', 'WAITING')
          .order('token_no', ascending: true)
          .limit(1);

      if (nextList.isEmpty) return null;

      final nextPatient = nextList.first;
      await updateStatus(nextPatient['id'].toString(), 'CALLED');

      final appointmentId = nextPatient['appointment_id'];
      if (appointmentId != null) {
        await client
            .from('careflow_appointments')
            .update({'status': 'called'})
            .eq('id', appointmentId);
      }

      return Map<String, dynamic>.from(nextPatient);
    } catch (_) {
      return null;
    }
  }
}
