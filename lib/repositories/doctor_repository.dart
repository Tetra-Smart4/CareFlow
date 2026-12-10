import 'package:supabase_flutter/supabase_flutter.dart';
import 'clinic_repository.dart';

class DoctorRepository {
  SupabaseClient get client => Supabase.instance.client;

  /// Returns all doctors from profiles, enriched with doctor profile and clinic link details.
  Future<List<Map<String, dynamic>>> list({String? orderBy}) async {
    final query = client
        .from('profiles')
        .select('id, full_name, role, status, phone, gender, age, email, qualification, bio, registration_number, created_at')
        .eq('role', 'doctor');

    final result = orderBy == null
        ? await query.order('full_name')
        : await query.order(orderBy);

    final profiles = List<Map<String, dynamic>>.from(result);
    if (profiles.isEmpty) return profiles;

    final doctorIds = profiles.map((p) => p['id'].toString()).toList();
    try {
      final [doctorsRaw, linksRaw] = await Future.wait([
        client
            .from('doctors')
            .select('id, doctor_id, specialization, qualification, experience, consultation_fee, is_available, approval_status, rejection_reason')
            .inFilter('id', doctorIds),
        client
            .from('clinic_doctors')
            .select('clinic_id, doctor_id, active, status')
            .inFilter('doctor_id', doctorIds),
      ]);

      final docById = {
        for (final d in List<Map<String, dynamic>>.from(doctorsRaw))
          d['id'].toString(): d,
      };
      final links = List<Map<String, dynamic>>.from(linksRaw);
      final clinicIds = links
          .map((l) => l['clinic_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();

      final clinicNameById = <String, String>{};
      if (clinicIds.isNotEmpty) {
        final clinicsRaw = await client
            .from('clinics')
            .select('id, name')
            .inFilter('id', clinicIds);
        for (final c in List<Map<String, dynamic>>.from(clinicsRaw)) {
          clinicNameById[c['id'].toString()] = (c['name'] ?? 'Clinic').toString();
        }
      }

      final linkByDocId = <String, Map<String, dynamic>>{};
      for (final l in links) {
        linkByDocId[l['doctor_id'].toString()] = l;
      }

      return profiles.map((p) {
        final id = p['id'].toString();
        final d = docById[id] ?? {};
        final l = linkByDocId[id] ?? {};
        final cid = l['clinic_id']?.toString();
        return {
          ...p,
          if (d['doctor_id'] != null) 'doctor_code': d['doctor_id'],
          'specialization': d['specialization'] ?? 'General Physician',
          if (d['qualification'] != null) 'qualification': d['qualification'],
          if (d['experience'] != null) 'experience': d['experience'],
          if (d['consultation_fee'] != null) 'consultation_fee': d['consultation_fee'],
          'approval_status': (d['approval_status'] ?? p['status'] ?? 'pending_admin').toString(),
          if (d['rejection_reason'] != null) 'rejection_reason': d['rejection_reason'],
          'clinic_id': ?cid,
          if (cid != null) 'clinic_name': clinicNameById[cid] ?? 'Clinic',
          if (l['status'] != null) 'link_status': l['status'],
        };
      }).toList();
    } catch (_) {
      return profiles;
    }
  }

  /// Discovers all active doctors & newly created doctors working at approved clinics
  /// (`clinics.is_approved = true OR clinics.status = 'approved'`), along with specialty,
  /// approved fee, geo-distance (sorted nearest first), rating, and weekly schedule slots.
  Future<List<Map<String, dynamic>>> discoverApprovedClinicDoctors({
    double? patientLatitude,
    double? patientLongitude,
    String? preferredCity,
  }) async {
    const blockedStatuses = {'rejected', 'suspended', 'removed', 'inactive'};

    List<Map<String, dynamic>> clinicsRaw = [];
    try {
      final res = await client
          .from('clinics')
          .select(
            'id, name, address, city, state, phone, clinic_type, status, is_approved, latitude, longitude, rating, review_count',
          )
          .or('status.eq.approved,is_approved.eq.true');
      clinicsRaw = List<Map<String, dynamic>>.from(res);
    } catch (_) {
      final fallback = await client
          .from('clinics')
          .select(
            'id, name, address, city, state, phone, clinic_type, status, is_approved, latitude, longitude, rating, review_count',
          );
      clinicsRaw = List<Map<String, dynamic>>.from(fallback);
    }

    final clinicById = <String, Map<String, dynamic>>{};
    for (final c in clinicsRaw) {
      if (ClinicRepository.isApprovedClinicMap(c)) {
        clinicById[c['id'].toString()] = c;
      }
    }
    if (clinicById.isEmpty) return [];

    final approvedClinicIds = clinicById.keys.toList();

    final [associationsRaw, doctorProfilesRaw, doctorsAllRaw] = await Future.wait([
      client
          .from('clinic_doctors')
          .select('clinic_id, doctor_id, active, status, is_available, consultation_fee')
          .inFilter('clinic_id', approvedClinicIds),
      client
          .from('profiles')
          .select(
            'id, full_name, role, status, clinic_id, phone, gender, age, email, qualification, registration_number',
          )
          .eq('role', 'doctor'),
      client
          .from('doctors')
          .select(
            'id, doctor_id, specialization, qualification, experience, consultation_fee, is_available, approval_status, bio, registration_number, rating, review_count',
          ),
    ]);

    final profileById = {
      for (final p in List<Map<String, dynamic>>.from(doctorProfilesRaw))
        p['id'].toString(): p,
    };
    final doctorById = {
      for (final d in List<Map<String, dynamic>>.from(doctorsAllRaw))
        d['id'].toString(): d,
    };

    // Merge clinic_doctors associations + doctors whose profile.clinic_id belongs to an approved clinic
    final mergedPairs = <String, Map<String, dynamic>>{};
    for (final assoc in List<Map<String, dynamic>>.from(associationsRaw)) {
      final docId = assoc['doctor_id']?.toString() ?? '';
      final clinId = assoc['clinic_id']?.toString() ?? '';
      final linkStatus = (assoc['status'] ?? 'active').toString().toLowerCase();
      if (docId.isEmpty || clinId.isEmpty || blockedStatuses.contains(linkStatus)) {
        continue;
      }
      if (!clinicById.containsKey(clinId)) continue;
      mergedPairs['$clinId:$docId'] = assoc;
    }

    for (final p in profileById.values) {
      final docId = p['id']?.toString() ?? '';
      final clinId = p['clinic_id']?.toString() ?? '';
      if (docId.isEmpty || clinId.isEmpty || !clinicById.containsKey(clinId)) {
        continue;
      }
      final key = '$clinId:$docId';
      mergedPairs.putIfAbsent(
        key,
        () => {
          'clinic_id': clinId,
          'doctor_id': docId,
          'active': true,
          'status': 'active',
          'is_available': true,
        },
      );
    }

    if (mergedPairs.isEmpty) return [];

    final doctorIds = mergedPairs.values
        .map((m) => m['doctor_id'].toString())
        .toSet()
        .toList();

    final [feesRaw, availabilityRaw] = await Future.wait([
      client
          .from('careflow_doctor_clinic_fees')
          .select('clinic_id, doctor_id, approved_fee, proposal_status')
          .inFilter('doctor_id', doctorIds)
          .inFilter('clinic_id', approvedClinicIds)
          .eq('proposal_status', 'approved'),
      client
          .from('careflow_doctor_availability')
          .select('clinic_id, doctor_id, day_of_week, start_time, end_time, slot_duration_minutes')
          .inFilter('doctor_id', doctorIds)
          .inFilter('clinic_id', approvedClinicIds)
          .order('day_of_week'),
    ]);

    final approvedFeeMap = <String, num>{};
    for (final f in List<Map<String, dynamic>>.from(feesRaw)) {
      if (f['approved_fee'] is num) {
        approvedFeeMap['${f['clinic_id']}:${f['doctor_id']}'] =
            f['approved_fee'] as num;
      }
    }

    final availDaysMap = <String, List<int>>{};
    final scheduleSlotsMap = <String, List<Map<String, dynamic>>>{};
    for (final a in List<Map<String, dynamic>>.from(availabilityRaw)) {
      final key = '${a['clinic_id']}:${a['doctor_id']}';
      final list = availDaysMap.putIfAbsent(key, () => []);
      final dow = int.tryParse(a['day_of_week']?.toString() ?? '');
      if (dow != null) {
        if (!list.contains(dow)) list.add(dow);
        scheduleSlotsMap.putIfAbsent(key, () => []).add({
          'day_of_week': dow,
          'day_name': ClinicRepository.formatDayName(dow),
          'start_time': ClinicRepository.formatScheduleTime(
            (a['start_time'] ?? '09:00').toString(),
          ),
          'end_time': ClinicRepository.formatScheduleTime(
            (a['end_time'] ?? '17:00').toString(),
          ),
          'slot_duration_minutes': a['slot_duration_minutes'] ?? 30,
        });
      }
    }

    final cityQuery = (preferredCity ?? '').trim().toLowerCase();
    final discovered = <Map<String, dynamic>>[];

    for (final entry in mergedPairs.entries) {
      final assoc = entry.value;
      final docId = assoc['doctor_id'].toString();
      final clinId = assoc['clinic_id'].toString();
      final clinic = clinicById[clinId];
      if (clinic == null) continue;

      final profile = profileById[docId] ?? <String, dynamic>{};
      final profileStatus = (profile['status'] ?? 'active').toString().toLowerCase();
      if (blockedStatuses.contains(profileStatus)) continue;

      final docDetails = doctorById[docId] ?? <String, dynamic>{};
      final approvalStatus =
          (docDetails['approval_status'] ?? 'approved').toString().toLowerCase();
      if (blockedStatuses.contains(approvalStatus)) continue;

      final feeKey = '$clinId:$docId';
      final fee = approvedFeeMap[feeKey] ??
          assoc['consultation_fee'] ??
          docDetails['consultation_fee'];

      final cLat = (clinic['latitude'] as num?)?.toDouble();
      final cLng = (clinic['longitude'] as num?)?.toDouble();
      final double? distanceKm = (patientLatitude != null &&
              patientLongitude != null &&
              cLat != null &&
              cLng != null)
          ? ClinicRepository.haversineKm(
              patientLatitude,
              patientLongitude,
              cLat,
              cLng,
            )
          : null;

      final clinicCity = (clinic['city'] ?? '').toString();
      final clinicAddress = (clinic['address'] ?? '').toString();
      final cityMatch = cityQuery.isNotEmpty &&
          (clinicCity.toLowerCase().contains(cityQuery) ||
              clinicAddress.toLowerCase().contains(cityQuery));
      final docRating = (docDetails['rating'] as num?)?.toDouble() ?? 0.0;
      final clinicRating = (clinic['rating'] as num?)?.toDouble() ?? 0.0;
      final rating = docRating > 0 ? docRating : clinicRating;
      final reviewCount = (docDetails['review_count'] as num?)?.toInt() ??
          (clinic['review_count'] as num?)?.toInt() ??
          0;
      final availDays = List<int>.from(availDaysMap[feeKey] ?? [])..sort();
      final scheduleSlots = scheduleSlotsMap[feeKey] ?? const <Map<String, dynamic>>[];

      discovered.add({
        'id': docId,
        'doctor_id': docId,
        'clinic_id': clinId,
        'clinic_name': clinic['name'] ?? 'CareFlow Clinic',
        'clinic_city': clinicCity,
        'clinic_address': clinicAddress,
        'clinic_phone': clinic['phone'] ?? '',
        'clinic_type': clinic['clinic_type'] ?? '',
        'clinic_latitude': cLat,
        'clinic_longitude': cLng,
        'distance_km': distanceKm,
        'city_match': cityMatch,
        'rating': rating,
        'review_count': reviewCount,
        'available_days': availDays,
        'schedule_slots': scheduleSlots,
        'full_name': profile['full_name'] ?? 'Doctor',
        'role': profile['role'] ?? 'doctor',
        'phone': profile['phone'] ?? '',
        'gender': profile['gender'] ?? '',
        'age': profile['age'],
        'email': profile['email'] ?? '',
        'specialization': docDetails['specialization'] ?? 'General Physician',
        'qualification':
            docDetails['qualification'] ?? profile['qualification'] ?? '',
        'experience': docDetails['experience'],
        'registration_number':
            docDetails['registration_number'] ?? profile['registration_number'] ?? '',
        'bio': docDetails['bio'] ?? '',
        'is_available': assoc['is_available'] != false &&
            (docDetails['is_available'] ?? true) != false,
        'approved_fee': fee,
        'consultation_fee': fee,
      });
    }

    return ClinicRepository.sortClinicsNearestFirst(
      discovered,
      preferredCity: preferredCity,
    );
  }

  /// Returns a single doctor by profile ID, enriched with doctor profile metadata.
  Future<Map<String, dynamic>?> getById(String doctorId) async {
    final profile = await client
        .from('profiles')
        .select('id, full_name, role, phone, gender, age, email, qualification, bio, registration_number')
        .eq('id', doctorId)
        .eq('role', 'doctor')
        .maybeSingle();

    if (profile == null) return null;

    try {
      final doc = await client
          .from('doctors')
          .select('specialization, qualification, experience, consultation_fee, is_available, bio, registration_number')
          .eq('id', doctorId)
          .maybeSingle();
      if (doc != null) {
        return {
          ...doc,
          ...profile,
          'id': doctorId,
        };
      }
    } catch (_) {}

    return Map<String, dynamic>.from(profile);
  }

  /// Returns all doctors associated with [clinicId], including status and clinic-specific fees.
  Future<List<Map<String, dynamic>>> getByClinic(String clinicId) async {
    try {
      final rpcRes = await client.rpc(
        'careflow_get_clinic_doctors',
        params: {'p_clinic_id': clinicId},
      );
      if (rpcRes is List) {
        return rpcRes.map((row) {
          final map = Map<String, dynamic>.from(row as Map);
          map['id'] = map['doctor_id'] ?? map['id'];
          return map;
        }).toList();
      }
    } catch (_) {}

    final assocRaw = await client
        .from('clinic_doctors')
        .select()
        .eq('clinic_id', clinicId)
        .neq('status', 'removed');
    final assocs = List<Map<String, dynamic>>.from(assocRaw);
    if (assocs.isEmpty) return [];

    final docIds = assocs.map((a) => a['doctor_id'].toString()).toList();
    final [profilesRaw, doctorsRaw, feesRaw] = await Future.wait([
      client.from('profiles').select().inFilter('id', docIds),
      client.from('doctors').select().inFilter('id', docIds),
      client
          .from('careflow_doctor_clinic_fees')
          .select()
          .eq('clinic_id', clinicId)
          .inFilter('doctor_id', docIds),
    ]);

    final profileById = {
      for (final p in List<Map<String, dynamic>>.from(profilesRaw))
        p['id'].toString(): p,
    };
    final doctorById = {
      for (final d in List<Map<String, dynamic>>.from(doctorsRaw))
        d['id'].toString(): d,
    };
    final feeByDocId = {
      for (final f in List<Map<String, dynamic>>.from(feesRaw))
        f['doctor_id'].toString(): f,
    };

    return assocs.map((a) {
      final docId = a['doctor_id'].toString();
      final p = profileById[docId] ?? {};
      final d = doctorById[docId] ?? {};
      final f = feeByDocId[docId] ?? {};
      return {
        'id': docId,
        'doctor_id': docId,
        'clinic_id': clinicId,
        'full_name': p['full_name'] ?? 'Doctor',
        'email': p['email'] ?? '',
        'phone': p['phone'] ?? '',
        'specialization': d['specialization'] ?? 'General Physician',
        'qualification': d['qualification'] ?? p['qualification'] ?? '',
        'experience': d['experience'],
        'registration_number':
            d['registration_number'] ?? p['registration_number'] ?? '',
        'bio': d['bio'] ?? p['bio'] ?? '',
        'is_available': a['is_available'] ?? d['is_available'] ?? true,
        'active': a['active'] ?? true,
        'status': a['status'] ?? 'active',
        'approved_fee': f['approved_fee'] ?? a['consultation_fee'] ?? d['consultation_fee'],
        'proposed_fee': f['proposed_fee'],
        'proposal_status': f['proposal_status'] ?? 'none',
        'proposed_at': f['proposed_at'],
        'invited_at': a['invited_at'],
        'activated_at': a['activated_at'],
      };
    }).toList();
  }

  /// Loads clinics and clinic-specific fee states for a logged-in doctor.
  Future<List<Map<String, dynamic>>> getDoctorClinicAssociations(
    String doctorId,
  ) async {
    final assocsRaw = await client
        .from('clinic_doctors')
        .select('clinic_id, doctor_id, active, status, is_available, consultation_fee')
        .eq('doctor_id', doctorId)
        .neq('status', 'removed');
    final assocs = List<Map<String, dynamic>>.from(assocsRaw);
    if (assocs.isEmpty) return [];

    final clinicIds = assocs.map((a) => a['clinic_id'].toString()).toList();
    final [clinicsRaw, feesRaw] = await Future.wait([
      client.from('clinics').select('id, name, city, status').inFilter('id', clinicIds),
      client
          .from('careflow_doctor_clinic_fees')
          .select()
          .eq('doctor_id', doctorId)
          .inFilter('clinic_id', clinicIds),
    ]);

    final clinicById = {
      for (final c in List<Map<String, dynamic>>.from(clinicsRaw))
        c['id'].toString(): c,
    };
    final feeByClinicId = {
      for (final f in List<Map<String, dynamic>>.from(feesRaw))
        f['clinic_id'].toString(): f,
    };

    return assocs.map((a) {
      final cid = a['clinic_id'].toString();
      final c = clinicById[cid] ?? {};
      final f = feeByClinicId[cid] ?? {};
      return {
        'clinic_id': cid,
        'clinic_name': c['name'] ?? 'CareFlow Clinic',
        'clinic_city': c['city'] ?? '',
        'clinic_status': c['status'] ?? 'approved',
        'association_status': a['status'] ?? 'active',
        'active': a['active'] ?? true,
        'approved_fee': f['approved_fee'] ?? a['consultation_fee'],
        'proposed_fee': f['proposed_fee'],
        'proposal_status': f['proposal_status'] ?? 'none',
        'rejection_reason': f['rejection_reason'],
        'proposed_at': f['proposed_at'],
        'reviewed_at': f['reviewed_at'],
      };
    }).toList();
  }

  Future<void> setAvailability(
    String doctorId,
    bool isAvailable, {
    String? clinicId,
  }) async {
    var q = client
        .from('clinic_doctors')
        .update({'is_available': isAvailable})
        .eq('doctor_id', doctorId);
    if (clinicId != null && clinicId.isNotEmpty) {
      q = q.eq('clinic_id', clinicId);
    }
    await q;
    try {
      await client
          .from('doctors')
          .update({'is_available': isAvailable})
          .eq('id', doctorId);
    } catch (_) {}
  }

  Future<Map<String, dynamic>> resendInvitation(
    String email, {
    String? doctorId,
  }) async {
    await client.auth.resetPasswordForEmail(email.trim().toLowerCase());
    return {
      'success': true,
      'message': 'Activation link resent to $email.',
    };
  }

  Future<Map<String, dynamic>> proposeConsultationFee(
    String doctorId,
    String clinicId,
    double proposedFee,
  ) async {
    final res = await client.rpc(
      'careflow_propose_consultation_fee',
      params: {
        'p_clinic_id': clinicId,
        'p_proposed_fee': proposedFee,
      },
    );
    if (res is Map) return Map<String, dynamic>.from(res);
    return {'success': true, 'proposal_status': 'pending'};
  }

  Future<Map<String, dynamic>> approveConsultationFee(
    String doctorId,
    String clinicId, {
    double? approvedFee,
  }) async {
    final res = await client.rpc(
      'careflow_approve_consultation_fee',
      params: {
        'p_doctor_id': doctorId,
        'p_clinic_id': clinicId,
      },
    );
    if (res is Map) return Map<String, dynamic>.from(res);
    return {'success': true, 'proposal_status': 'approved'};
  }

  Future<Map<String, dynamic>> rejectConsultationFee(
    String doctorId,
    String clinicId, {
    String? reason,
  }) async {
    final res = await client.rpc(
      'careflow_reject_consultation_fee',
      params: {
        'p_doctor_id': doctorId,
        'p_clinic_id': clinicId,
        'p_reason': reason ?? 'Declined by clinic administration.',
      },
    );
    if (res is Map) return Map<String, dynamic>.from(res);
    return {'success': true, 'proposal_status': 'rejected'};
  }

  Future<Map<String, dynamic>> deactivateDoctor(
    String doctorId,
    String clinicId, {
    bool cancelUpcoming = false,
  }) async {
    final res = await client.rpc(
      'careflow_deactivate_clinic_doctor',
      params: {
        'p_doctor_id': doctorId,
        'p_clinic_id': clinicId,
        'p_cancel_upcoming': cancelUpcoming,
      },
    );
    if (res is Map) return Map<String, dynamic>.from(res);
    return {'success': true, 'status': 'inactive'};
  }

  Future<Map<String, dynamic>> reactivateDoctor(
    String doctorId,
    String clinicId,
  ) async {
    final res = await client.rpc(
      'careflow_reactivate_clinic_doctor',
      params: {
        'p_doctor_id': doctorId,
        'p_clinic_id': clinicId,
      },
    );
    if (res is Map) return Map<String, dynamic>.from(res);
    return {'success': true, 'status': 'active'};
  }

  Future<Map<String, dynamic>> removeDoctor(
    String doctorId,
    String clinicId,
  ) async {
    final res = await client.rpc(
      'careflow_remove_clinic_doctor',
      params: {
        'p_doctor_id': doctorId,
        'p_clinic_id': clinicId,
      },
    );
    if (res is Map) return Map<String, dynamic>.from(res);
    return {'success': true, 'status': 'removed'};
  }

  /// Loads weekly consultation schedule rows from `careflow_doctor_availability`.
  Future<List<Map<String, dynamic>>> getConsultationSchedule(
    String doctorId, {
    String? clinicId,
  }) async {
    var q = client
        .from('careflow_doctor_availability')
        .select()
        .eq('doctor_id', doctorId);
    if (clinicId != null && clinicId.isNotEmpty) {
      q = q.eq('clinic_id', clinicId);
    }
    final data = await q.order('day_of_week', ascending: true);
    return List<Map<String, dynamic>>.from(data);
  }

  /// Persists the doctor's weekly consultation days & slot hours into
  /// `careflow_doctor_availability` and updates availability status so
  /// patients immediately see accurate booking days and slots.
  Future<void> saveConsultationSchedule({
    required String doctorId,
    List<String> clinicIds = const [],
    required Set<int> enabledDays,
    required String startTime24,
    required String endTime24,
    int slotDurationMinutes = 30,
  }) async {
    final normalizedStart =
        startTime24.length == 5 ? '$startTime24:00' : startTime24;
    final normalizedEnd = endTime24.length == 5 ? '$endTime24:00' : endTime24;
    final targetClinicIds = clinicIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();

    if (targetClinicIds.isEmpty) {
      await client
          .from('careflow_doctor_availability')
          .delete()
          .eq('doctor_id', doctorId);
      for (final day in enabledDays.toList()..sort()) {
        await client.from('careflow_doctor_availability').insert({
          'doctor_id': doctorId,
          'day_of_week': day,
          'start_time': normalizedStart,
          'end_time': normalizedEnd,
          'slot_duration_minutes': slotDurationMinutes,
        });
      }
    } else {
      for (final cid in targetClinicIds) {
        for (int day = 1; day <= 7; day++) {
          if (enabledDays.contains(day)) {
            await client.from('careflow_doctor_availability').upsert({
              'doctor_id': doctorId,
              'clinic_id': cid,
              'day_of_week': day,
              'start_time': normalizedStart,
              'end_time': normalizedEnd,
              'slot_duration_minutes': slotDurationMinutes,
            }, onConflict: 'doctor_id, clinic_id, day_of_week');
          } else {
            await client
                .from('careflow_doctor_availability')
                .delete()
                .eq('doctor_id', doctorId)
                .eq('clinic_id', cid)
                .eq('day_of_week', day);
          }
        }
      }
    }

    try {
      await setAvailability(doctorId, enabledDays.isNotEmpty);
    } catch (_) {}
  }
}
