import 'package:supabase_flutter/supabase_flutter.dart';

import 'clinic_repository.dart';

class AppointmentRepository {
  SupabaseClient get client => Supabase.instance.client;

  /// Loads appointments from the real CareFlow appointment table.
  ///
  /// Filterable by [patientId], [doctorId], [clinicId], or [status].
  Future<List<Map<String, dynamic>>> list({
    String? patientId,
    String? doctorId,
    String? clinicId,
    String? status,
  }) async {
    var query = client.from('careflow_appointments').select();

    if (patientId != null && patientId.trim().isNotEmpty) {
      query = query.eq('patient_id', patientId);
    }
    if (doctorId != null && doctorId.trim().isNotEmpty) {
      query = query.eq('doctor_id', doctorId);
    }
    if (clinicId != null && clinicId.trim().isNotEmpty) {
      query = query.eq('clinic_id', clinicId);
    }
    if (status != null && status.trim().isNotEmpty) {
      query = query.eq('status', status);
    }

    final data = await query
        .order('appointment_date', ascending: true)
        .order('appointment_time', ascending: true);

    final appointments = List<Map<String, dynamic>>.from(data);
    if (appointments.isEmpty) return appointments;

    try {
      final patientIds = appointments
          .map((a) => a['patient_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      final doctorIds = appointments
          .map((a) => a['doctor_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      final clinicIds = appointments
          .map((a) => a['clinic_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();

      final profileIds = {...patientIds, ...doctorIds}.toList();
      final profileById = <String, Map<String, dynamic>>{};
      if (profileIds.isNotEmpty) {
        final profRows = await client
            .from('profiles')
            .select('id, full_name, phone, email, gender, date_of_birth')
            .inFilter('id', profileIds);
        for (final p in List<Map<String, dynamic>>.from(profRows)) {
          profileById[p['id'].toString()] = p;
        }
      }

      final clinicById = <String, Map<String, dynamic>>{};
      if (clinicIds.isNotEmpty) {
        final clinicRows = await client
            .from('clinics')
            .select('id, name, city')
            .inFilter('id', clinicIds);
        for (final c in List<Map<String, dynamic>>.from(clinicRows)) {
          clinicById[c['id'].toString()] = c;
        }
      }

      return appointments.map((a) {
        final pid = a['patient_id']?.toString() ?? '';
        final did = a['doctor_id']?.toString() ?? '';
        final cid = a['clinic_id']?.toString() ?? '';
        final p = profileById[pid];
        final d = profileById[did];
        final c = clinicById[cid];
        final fee = ClinicRepository.extractFeeValue(a);
        final reasonText =
            (a['reason'] ?? a['reason_for_visit'])?.toString().trim();
        final tokenNumber = a['token_number'] ?? a['token_no'];
        return {
          ...a,
          if (fee != null) 'fee': fee,
          if (fee != null && a['approved_fee'] == null) 'approved_fee': fee,
          if (reasonText != null && reasonText.isNotEmpty) 'reason': reasonText,
          if (tokenNumber != null) 'token_number': tokenNumber,
          if ((a['patient_name'] ?? '').toString().trim().isEmpty &&
              p?['full_name'] != null)
            'patient_name': p!['full_name'].toString(),
          if (p?['phone'] != null) 'patient_phone': p!['phone'].toString(),
          if (p?['email'] != null) 'patient_email': p!['email'].toString(),
          if ((a['doctor_name'] ?? '').toString().trim().isEmpty &&
              d?['full_name'] != null)
            'doctor_name': d!['full_name'].toString(),
          if ((a['clinic_name'] ?? '').toString().trim().isEmpty &&
              c?['name'] != null)
            'clinic_name': c!['name'].toString(),
          if (c?['city'] != null) 'clinic_city': c!['city'].toString(),
        };
      }).toList();
    } catch (_) {
      return appointments;
    }
  }

  /// Loads real available time slots for [doctorId] on [date] via `careflow_get_available_slots`.
  Future<List<String>> getAvailableSlots({
    required String doctorId,
    required DateTime date,
    String? clinicId,
  }) async {
    final dateStr =
        '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

    final res = await client.rpc(
      'careflow_get_available_slots',
      params: {
        'p_doctor_id': doctorId,
        'p_date': dateStr,
        if (clinicId != null && clinicId.isNotEmpty) 'p_clinic_id': clinicId,
      },
    );

    if (res is List) {
      return res
          .whereType<Map>()
          .where((row) => row['is_available'] == true && row['slot_time'] != null)
          .map((row) => row['slot_time'].toString())
          .toList();
    }
    return const [];
  }

  /// Books an appointment via the transactional `careflow_book_appointment` RPC
  /// and returns the created record (including server-generated UUID `qr_token` and resolved fee).
  Future<Map<String, dynamic>> bookAppointment({
    required String patientId,
    required String doctorId,
    required String clinicId,
    required String appointmentDate,
    required String appointmentTime,
    String? reason,
    num? fee,
  }) async {
    final res = await client.rpc(
      'careflow_book_appointment',
      params: {
        'p_patient_id': patientId,
        'p_doctor_id': doctorId,
        'p_clinic_id': clinicId,
        'p_date': appointmentDate,
        'p_time': appointmentTime,
        if (reason != null && reason.isNotEmpty) 'p_reason': reason,
        if (fee != null && fee > 0) 'p_fee': fee,
      },
    );

    if (res is Map) {
      final appt = Map<String, dynamic>.from(res);
      if (appt['qr_token'] == null && appt['id'] != null) {
        try {
          final qrRes = await client.rpc(
            'careflow_generate_qr_token',
            params: {'p_appointment_id': appt['id']},
          );
          if (qrRes is Map && qrRes['qr_token'] != null) {
            appt['qr_token'] = qrRes['qr_token'];
          }
        } catch (_) {}
      }
      final resolvedFee = ClinicRepository.pickPreferredFee([
        ClinicRepository.extractFeeValue(appt),
        fee,
      ]);
      appt['fee'] ??= resolvedFee;
      appt['approved_fee'] ??= resolvedFee;
      return appt;
    }

    throw const PostgrestException(message: 'Failed to book appointment.');
  }

  /// Creates an appointment (delegating to `careflow_book_appointment` RPC when fields are present).
  Future<Map<String, dynamic>> create(Map<String, dynamic> values) async {
    if (values['patient_id'] != null &&
        values['doctor_id'] != null &&
        values['clinic_id'] != null &&
        values['appointment_date'] != null &&
        values['appointment_time'] != null) {
      try {
        return await bookAppointment(
          patientId: values['patient_id'].toString(),
          doctorId: values['doctor_id'].toString(),
          clinicId: values['clinic_id'].toString(),
          appointmentDate: values['appointment_date'].toString(),
          appointmentTime: _normalizeTime24h(
            values['appointment_time'].toString(),
          ),
          reason: values['reason']?.toString(),
          fee: ClinicRepository.extractFeeValue(values),
        );
      } catch (_) {}
    }

    final payload = Map<String, dynamic>.from(values);
    if (payload['appointment_time'] != null) {
      payload['appointment_time'] =
          _normalizeTime24h(payload['appointment_time'].toString());
    }
    final data = await client
        .from('careflow_appointments')
        .insert(payload)
        .select()
        .single();

    return Map<String, dynamic>.from(data);
  }

  static String _normalizeTime24h(String raw) {
    final trimmed = raw.trim();
    final match = RegExp(
      r'^(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(AM|PM)?$',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (match == null) return trimmed;
    var h = int.tryParse(match.group(1) ?? '') ?? 9;
    final m = int.tryParse(match.group(2) ?? '') ?? 0;
    final s = int.tryParse(match.group(3) ?? '') ?? 0;
    final period = (match.group(4) ?? '').toUpperCase();
    if (period == 'AM' && h == 12) h = 0;
    if (period == 'PM' && h != 12) h += 12;
    return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  /// Cancels an existing appointment.
  Future<void> cancel(String id) async {
    await client
        .from('careflow_appointments')
        .update({'status': 'cancelled'})
        .eq('id', id);
  }

  /// Checks in an appointment by ID (patient self check-in via `careflow_patient_check_in`,
  /// falling back to `careflow_clinic_scan_qr`).
  Future<Map<String, dynamic>> checkIn(
    String appointmentId, {
    String? clinicId,
  }) async {
    if (appointmentId.isNotEmpty) {
      try {
        final res = await client.rpc(
          'careflow_patient_check_in',
          params: {'p_appointment_id': appointmentId},
        );
        if (res is Map) {
          final map = Map<String, dynamic>.from(res);
          if (map['success'] == true) {
            await _ensureQueueEntry(map);
            return map;
          }
        }
      } catch (_) {}
    }

    final appt = await client
        .from('careflow_appointments')
        .select('id, clinic_id, doctor_id, patient_id, qr_token')
        .eq('id', appointmentId)
        .maybeSingle();

    final resolvedClinicId = clinicId ?? appt?['clinic_id']?.toString();
    var qrToken = appt?['qr_token']?.toString();

    if ((qrToken == null || qrToken.isEmpty) && appointmentId.isNotEmpty) {
      try {
        final gen = await client.rpc(
          'careflow_generate_qr_token',
          params: {'p_appointment_id': appointmentId},
        );
        if (gen is Map) {
          qrToken = gen['qr_token']?.toString();
        }
      } catch (_) {}
    }

    if (qrToken != null &&
        qrToken.isNotEmpty &&
        resolvedClinicId != null &&
        resolvedClinicId.isNotEmpty) {
      return await checkInByQr(qrToken, clinicId: resolvedClinicId);
    }

    final updated = await client
        .from('careflow_appointments')
        .update({'status': 'checked_in'})
        .eq('id', appointmentId)
        .select()
        .maybeSingle();
    return {
      ...?updated,
      'success': updated != null,
      'token_number': updated?['token_number'] ?? 1,
    };
  }

  /// Clinic QR check-in via `careflow_clinic_scan_qr` RPC (also syncs `careflow_queue` for realtime tracking).
  Future<Map<String, dynamic>> checkInByQr(
    String qrToken, {
    String? clinicId,
  }) async {
    String? resolvedClinicId = clinicId;
    Map<String, dynamic>? appt;

    if (resolvedClinicId == null || resolvedClinicId.isEmpty) {
      appt = await client
          .from('careflow_appointments')
          .select('id, clinic_id, doctor_id, patient_id')
          .eq('qr_token', qrToken)
          .maybeSingle();
      resolvedClinicId = appt?['clinic_id']?.toString();
    }

    if (resolvedClinicId != null && resolvedClinicId.isNotEmpty) {
      final res = await client.rpc(
        'careflow_clinic_scan_qr',
        params: {
          'p_qr_token': qrToken,
          'p_clinic_id': resolvedClinicId,
        },
      );
      if (res is Map) {
        final resultMap = Map<String, dynamic>.from(res);
        if (resultMap['success'] == true && resultMap['appointment_id'] != null) {
          await _ensureQueueEntry(resultMap);
        }
        return resultMap;
      }
      return {'success': true, 'data': res};
    }

    // Last-resort direct check-in if appointment lookup was unavailable under strict RLS
    final updated = await client
        .from('careflow_appointments')
        .update({'status': 'checked_in'})
        .eq('qr_token', qrToken)
        .select()
        .maybeSingle();
    return updated ?? {'success': false, 'message': 'Unable to resolve clinic for QR check-in.'};
  }

  Future<void> _ensureQueueEntry(Map<String, dynamic> scanResult) async {
    try {
      final apptId = scanResult['appointment_id']?.toString();
      if (apptId == null || apptId.isEmpty) return;

      final existing = await client
          .from('careflow_queue')
          .select('id')
          .eq('appointment_id', apptId)
          .maybeSingle();
      if (existing != null) return;

      await client.from('careflow_queue').insert({
        'appointment_id': apptId,
        'clinic_id': scanResult['clinic_id'],
        'doctor_id': scanResult['doctor_id'],
        'patient_id': scanResult['patient_id'],
        'token_no': scanResult['token_number'],
        'status': 'WAITING',
      });
    } catch (_) {}
  }
}
