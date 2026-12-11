import 'dart:math' as math;
import 'package:supabase_flutter/supabase_flutter.dart';

class ClinicRepository {
  SupabaseClient get client => Supabase.instance.client;

  static const Set<String> _approvedDoctorStatuses = {'active', 'approved'};

  static bool isApprovedClinicMap(Map<String, dynamic> clinic) {
    final status = (clinic['status'] ?? '').toString().trim().toLowerCase();
    final isApproved = clinic['is_approved'] == true;
    if (status == 'rejected' || status == 'suspended') return false;
    return isApproved || status == 'approved';
  }

  /// Strict doctor approval gate: requires non-inactive/approved association
  /// (`clinic_doctors.active != false`, `status` in `active/approved`) and
  /// non-pending/non-rejected `doctors.approval_status` and `profiles.status`.
  static bool isApprovedDoctorEntry({
    required Map<String, dynamic> profile,
    required Map<String, dynamic> doctor,
    required Map<String, dynamic> assoc,
  }) {
    if (assoc['active'] == false) return false;
    final linkStatus = (assoc['status'] ?? 'active').toString().trim().toLowerCase();
    if (!_approvedDoctorStatuses.contains(linkStatus)) return false;

    final docApproval = (doctor['approval_status'] ?? 'approved')
        .toString()
        .trim()
        .toLowerCase();
    if (!_approvedDoctorStatuses.contains(docApproval)) return false;

    final profileStatus = (profile['status'] ?? 'active')
        .toString()
        .trim()
        .toLowerCase();
    if (!_approvedDoctorStatuses.contains(profileStatus)) return false;

    return true;
  }

  /// Safely extracts a fee amount from a fee or doctor row regardless of
  /// whether the table uses `consultation_fee`, `fee`, `amount`, or `approved_fee`.
  /// Prefers positive configured fees so zero backfills do not mask real fees.
  static num? extractFeeValue(Map<String, dynamic> row) {
    final proposalStatus =
        row['proposal_status']?.toString().trim().toLowerCase();
    if (proposalStatus != null &&
        proposalStatus.isNotEmpty &&
        proposalStatus != 'approved') {
      final rawApproved = row['approved_fee'];
      final parsedApproved = rawApproved is num
          ? rawApproved
          : num.tryParse(rawApproved?.toString() ?? '');
      if (parsedApproved != null && parsedApproved > 0) return parsedApproved;
      final rawCd = row['consultation_fee'];
      final parsedCd =
          rawCd is num ? rawCd : num.tryParse(rawCd?.toString() ?? '');
      if (parsedCd != null && parsedCd > 0) return parsedCd;
      return parsedApproved;
    }

    num? firstZeroOrNeg;
    for (final key in const [
      'approved_fee',
      'consultation_fee',
      'fee',
      'amount',
      'proposed_fee',
    ]) {
      final value = row[key];
      final parsed =
          value is num ? value : num.tryParse(value?.toString() ?? '');
      if (parsed != null) {
        if (parsed > 0) return parsed;
        firstZeroOrNeg ??= parsed;
      }
    }
    return firstZeroOrNeg;
  }

  /// Picks the first positive fee from [candidates], falling back to the
  /// first non-null value or [fallback] when none are positive.
  static num pickPreferredFee(Iterable<num?> candidates, {num fallback = 0}) {
    num? firstNonNull;
    for (final c in candidates) {
      if (c == null) continue;
      firstNonNull ??= c;
      if (c > 0) return c;
    }
    return firstNonNull ?? fallback;
  }

  /// Safely queries `careflow_doctor_clinic_fees` for one clinic without assuming
  /// optional columns (`approved_fee`, `proposal_status`), returning `{doctorId: fee}`.
  static Future<Map<String, num>> safeLoadClinicDoctorFees({
    required SupabaseClient client,
    required String clinicId,
    List<String>? doctorIds,
  }) async {
    final fees = <String, num>{};
    try {
      var query = client
          .from('careflow_doctor_clinic_fees')
          .select()
          .eq('clinic_id', clinicId);
      if (doctorIds != null && doctorIds.isNotEmpty) {
        query = query.inFilter('doctor_id', doctorIds);
      }
      final raw = await query;
      for (final row in List<Map<String, dynamic>>.from(raw)) {
        final did = row['doctor_id']?.toString() ?? '';
        final amount = extractFeeValue(row);
        if (did.isNotEmpty && amount != null) {
          fees[did] = amount;
        }
      }
    } catch (_) {}
    return fees;
  }

  /// Safely queries `careflow_doctor_clinic_fees` across multiple clinics,
  /// returning `{'$clinicId:$doctorId': fee}`.
  static Future<Map<String, num>> safeLoadFeesForClinics({
    required SupabaseClient client,
    required List<String> clinicIds,
    List<String>? doctorIds,
  }) async {
    final fees = <String, num>{};
    if (clinicIds.isEmpty) return fees;
    try {
      var query = client
          .from('careflow_doctor_clinic_fees')
          .select()
          .inFilter('clinic_id', clinicIds);
      if (doctorIds != null && doctorIds.isNotEmpty) {
        query = query.inFilter('doctor_id', doctorIds);
      }
      final raw = await query;
      for (final row in List<Map<String, dynamic>>.from(raw)) {
        final cid = row['clinic_id']?.toString() ?? '';
        final did = row['doctor_id']?.toString() ?? '';
        final amount = extractFeeValue(row);
        if (cid.isNotEmpty && did.isNotEmpty && amount != null) {
          fees['$cid:$did'] = amount;
        }
      }
    } catch (_) {}
    return fees;
  }

  static double haversineKm(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const earthRadiusKm = 6371.0;
    final dLat = (lat2 - lat1) * math.pi / 180.0;
    final dLon = (lon2 - lon1) * math.pi / 180.0;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180.0) *
            math.cos(lat2 * math.pi / 180.0) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    final km = earthRadiusKm * c;
    return (km * 10).round() / 10.0;
  }

  /// Builds a clean Google Maps URI for viewing or navigating to a clinic/doctor location.
  static Uri buildGoogleMapsUri({
    double? latitude,
    double? longitude,
    String? name,
    String? address,
    String? city,
  }) {
    if (latitude != null && longitude != null) {
      return Uri.parse(
        'https://www.google.com/maps/search/?api=1&query=${latitude.toStringAsFixed(6)},${longitude.toStringAsFixed(6)}',
      );
    }
    final parts = [
      if (name != null && name.trim().isNotEmpty) name.trim(),
      if (address != null && address.trim().isNotEmpty) address.trim(),
      if (city != null && city.trim().isNotEmpty) city.trim(),
    ];
    final query = parts.isEmpty ? 'hospital clinic near me' : parts.join(', ');
    return Uri.https('www.google.com', '/maps/search/', {
      'api': '1',
      'query': query,
    });
  }

  static List<Map<String, dynamic>> sortClinicsNearestFirst(
    List<Map<String, dynamic>> clinics, {
    String? preferredCity,
  }) {
    final cityQuery = (preferredCity ?? '').trim().toLowerCase();
    final copy = clinics.map((c) => Map<String, dynamic>.from(c)).toList();
    if (cityQuery.isNotEmpty) {
      for (final c in copy) {
        final cCity = (c['city'] ?? c['clinic_city'] ?? '').toString().toLowerCase();
        final cAddr = (c['address'] ?? c['clinic_address'] ?? '').toString().toLowerCase();
        c['city_match'] = cCity.contains(cityQuery) || cAddr.contains(cityQuery);
      }
    }
    copy.sort((a, b) {
      final dA = (a['distance_km'] as num?)?.toDouble() ?? 999999.0;
      final dB = (b['distance_km'] as num?)?.toDouble() ?? 999999.0;
      if (dA != dB) return dA.compareTo(dB);
      final cmA = a['city_match'] == true;
      final cmB = b['city_match'] == true;
      if (cmA != cmB) return cmA ? -1 : 1;
      final rA = (a['rating'] as num?)?.toDouble() ?? 0.0;
      final rB = (b['rating'] as num?)?.toDouble() ?? 0.0;
      if (rA != rB) return rB.compareTo(rA);
      final nA = (a['name'] ?? a['clinic_name'] ?? '').toString().toLowerCase();
      final nB = (b['name'] ?? b['clinic_name'] ?? '').toString().toLowerCase();
      return nA.compareTo(nB);
    });
    return copy;
  }

  static String formatDayName(int dayOfWeek) {
    const names = {
      1: 'Mon',
      2: 'Tue',
      3: 'Wed',
      4: 'Thu',
      5: 'Fri',
      6: 'Sat',
      7: 'Sun',
    };
    return names[dayOfWeek] ?? 'Day $dayOfWeek';
  }

  static String formatScheduleTime(String raw) {
    final parts = raw.trim().split(':');
    if (parts.length < 2) return raw;
    final h = int.tryParse(parts[0]) ?? 0;
    final m = int.tryParse(parts[1]) ?? 0;
    final period = h >= 12 ? 'PM' : 'AM';
    final h12 = h == 0 ? 12 : (h > 12 ? h - 12 : h);
    return '$h12:${m.toString().padLeft(2, '0')} $period';
  }

  Future<List<Map<String, dynamic>>> list({String? orderBy}) async {
    final query = client.from('clinics').select();
    final result = orderBy == null ? await query : await query.order(orderBy);
    return List<Map<String, dynamic>>.from(result);
  }

  /// Discovers ALL approved clinics (`is_approved = true` or `status = 'approved'`)
  /// along with their doctor count, GPS distance in km, and optional city match sorting.
  Future<List<Map<String, dynamic>>> discoverApprovedClinics({
    double? patientLatitude,
    double? patientLongitude,
    String? preferredCity,
  }) async {
    List<Map<String, dynamic>> rawClinics;
    try {
      final result = await client
          .from('clinics')
          .select()
          .or('status.eq.approved,is_approved.eq.true')
          .order('name');
      rawClinics = List<Map<String, dynamic>>.from(result);
    } catch (_) {
      final all = await list(orderBy: 'name');
      rawClinics = all.where(isApprovedClinicMap).toList();
    }

    final approved = rawClinics.where(isApprovedClinicMap).toList();
    if (approved.isEmpty) return [];

    final clinicIds = approved.map((c) => c['id'].toString()).toList();
    final doctorCountByClinic = <String, Set<String>>{};
    try {
      final links = await client
          .from('clinic_doctors')
          .select('clinic_id, doctor_id, active, status')
          .inFilter('clinic_id', clinicIds);
      for (final row in List<Map<String, dynamic>>.from(links)) {
        if (row['active'] == false) continue;
        final st = (row['status'] ?? 'active').toString().toLowerCase();
        if (!_approvedDoctorStatuses.contains(st)) continue;
        final cid = row['clinic_id']?.toString() ?? '';
        final did = row['doctor_id']?.toString() ?? '';
        if (cid.isNotEmpty && did.isNotEmpty) {
          doctorCountByClinic.putIfAbsent(cid, () => <String>{}).add(did);
        }
      }
    } catch (_) {}

    final cityQuery = (preferredCity ?? '').trim().toLowerCase();
    final enriched = approved.map((c) {
      final cid = c['id'].toString();
      final cLat = (c['latitude'] as num?)?.toDouble();
      final cLng = (c['longitude'] as num?)?.toDouble();
      final double? distKm = (patientLatitude != null &&
              patientLongitude != null &&
              cLat != null &&
              cLng != null)
          ? haversineKm(patientLatitude, patientLongitude, cLat, cLng)
          : null;
      final city = (c['city'] ?? '').toString();
      final address = (c['address'] ?? '').toString();
      final cityMatch = cityQuery.isNotEmpty &&
          (city.toLowerCase().contains(cityQuery) ||
              address.toLowerCase().contains(cityQuery));

      return {
        ...c,
        'clinic_id': cid,
        'clinic_name': c['name'] ?? 'CareFlow Clinic',
        'doctor_count': doctorCountByClinic[cid]?.length ?? 0,
        'distance_km': distKm,
        'city_match': cityMatch,
      };
    }).toList();

    return sortClinicsNearestFirst(enriched, preferredCity: preferredCity);
  }

  /// Loads an approved clinic together with all doctors working at that clinic,
  /// their specializations, consultation days/time slots, fees, and distance.
  Future<Map<String, dynamic>?> getApprovedClinicDetails(
    String clinicId, {
    double? patientLatitude,
    double? patientLongitude,
  }) async {
    final clinic = await getById(clinicId);
    if (clinic == null || !isApprovedClinicMap(clinic)) return null;

    final cLat = (clinic['latitude'] as num?)?.toDouble();
    final cLng = (clinic['longitude'] as num?)?.toDouble();
    final double? distKm = (patientLatitude != null &&
            patientLongitude != null &&
            cLat != null &&
            cLng != null)
        ? haversineKm(patientLatitude, patientLongitude, cLat, cLng)
        : null;

    final associationsRaw = await client
        .from('clinic_doctors')
        .select('clinic_id, doctor_id, active, status, is_available, consultation_fee')
        .eq('clinic_id', clinicId);
    final associations = List<Map<String, dynamic>>.from(associationsRaw)
        .where((a) {
          if (a['active'] == false) return false;
          final st = (a['status'] ?? 'active').toString().trim().toLowerCase();
          return _approvedDoctorStatuses.contains(st);
        })
        .toList();

    final assocByDocId = <String, Map<String, dynamic>>{
      for (final a in associations)
        if (a['doctor_id'] != null) a['doctor_id'].toString(): a,
    };

    // Safely include doctors directly associated via doctors.clinic_id if present in DB
    try {
      final directDoctorsRaw = await client.from('doctors').select();
      for (final d in List<Map<String, dynamic>>.from(directDoctorsRaw)) {
        if (d['clinic_id']?.toString() == clinicId && d['id'] != null) {
          final did = d['id'].toString();
          final approval =
              (d['approval_status'] ?? 'approved').toString().trim().toLowerCase();
          if (_approvedDoctorStatuses.contains(approval) &&
              !assocByDocId.containsKey(did)) {
            assocByDocId[did] = {
              'clinic_id': clinicId,
              'doctor_id': did,
              'active': true,
              'status': 'active',
              'is_available': d['is_available'] != false,
              'consultation_fee': d['consultation_fee'],
            };
          }
        }
      }
    } catch (_) {}

    final doctorIds = assocByDocId.keys.toList();
    if (doctorIds.isEmpty) {
      return {
        ...clinic,
        'distance_km': distKm,
        'doctors': const <Map<String, dynamic>>[],
      };
    }

    final [profilesRaw, doctorsRaw, feeByDocId, availabilityRaw] =
        await Future.wait<dynamic>(<Future<dynamic>>[
      client
          .from('profiles')
          .select('id, full_name, role, status, phone, email, qualification, registration_number')
          .inFilter('id', doctorIds),
      client
          .from('doctors')
          .select('id, doctor_id, specialization, qualification, experience, consultation_fee, is_available, approval_status, bio, rating, review_count')
          .inFilter('id', doctorIds),
      safeLoadClinicDoctorFees(
        client: client,
        clinicId: clinicId,
        doctorIds: doctorIds,
      ),
      client
          .from('careflow_doctor_availability')
          .select('doctor_id, day_of_week, start_time, end_time, slot_duration_minutes')
          .eq('clinic_id', clinicId)
          .inFilter('doctor_id', doctorIds)
          .order('day_of_week'),
    ]);

    final profileById = {
      for (final p in List<Map<String, dynamic>>.from(profilesRaw as List))
        p['id'].toString(): p,
    };
    final doctorById = {
      for (final d in List<Map<String, dynamic>>.from(doctorsRaw as List))
        d['id'].toString(): d,
    };
    final typedFeeMap = feeByDocId as Map<String, num>;
    final availDaysMap = <String, List<int>>{};
    final scheduleSlotsMap = <String, List<Map<String, dynamic>>>{};
    for (final row in List<Map<String, dynamic>>.from(availabilityRaw as List)) {
      final did = row['doctor_id']?.toString() ?? '';
      if (did.isEmpty) continue;
      final dow = int.tryParse(row['day_of_week']?.toString() ?? '');
      if (dow != null) {
        final days = availDaysMap.putIfAbsent(did, () => []);
        if (!days.contains(dow)) days.add(dow);
        scheduleSlotsMap.putIfAbsent(did, () => []).add({
          'day_of_week': dow,
          'day_name': formatDayName(dow),
          'start_time': formatScheduleTime((row['start_time'] ?? '09:00').toString()),
          'end_time': formatScheduleTime((row['end_time'] ?? '17:00').toString()),
          'slot_duration_minutes': row['slot_duration_minutes'] ?? 30,
        });
      }
    }

    final doctorList = <Map<String, dynamic>>[];
    for (final docId in doctorIds) {
      final assoc = assocByDocId[docId]!;
      final profile = profileById[docId] ?? <String, dynamic>{};
      final docDetails = doctorById[docId] ?? <String, dynamic>{};

      if (!isApprovedDoctorEntry(
        profile: profile,
        doctor: docDetails,
        assoc: assoc,
      )) {
        continue;
      }

      final days = List<int>.from(availDaysMap[docId] ?? [])..sort();
      final slots = scheduleSlotsMap[docId] ?? const <Map<String, dynamic>>[];
      final fee = pickPreferredFee([
        typedFeeMap[docId],
        extractFeeValue(assoc),
        extractFeeValue(docDetails),
      ]);

      doctorList.add({
        'id': docId,
        'doctor_id': docId,
        'clinic_id': clinicId,
        'clinic_name': clinic['name'] ?? 'CareFlow Clinic',
        'clinic_address': clinic['address'] ?? '',
        'clinic_city': clinic['city'] ?? '',
        'clinic_latitude': cLat,
        'clinic_longitude': cLng,
        'distance_km': distKm,
        'full_name': profile['full_name'] ?? 'Doctor',
        'phone': profile['phone'] ?? '',
        'email': profile['email'] ?? '',
        'specialization': docDetails['specialization'] ?? 'General Physician',
        'qualification':
            docDetails['qualification'] ?? profile['qualification'] ?? '',
        'experience': docDetails['experience'],
        'bio': docDetails['bio'] ?? '',
        'rating': (docDetails['rating'] as num?)?.toDouble() ??
            (clinic['rating'] as num?)?.toDouble() ??
            0.0,
        'review_count': (docDetails['review_count'] as num?)?.toInt() ?? 0,
        'available_days': days,
        'schedule_slots': slots,
        'approved_fee': fee,
        'consultation_fee': fee,
        'is_available': assoc['is_available'] != false,
      });
    }

    doctorList.sort(
      (a, b) => (a['full_name'] ?? '')
          .toString()
          .toLowerCase()
          .compareTo((b['full_name'] ?? '').toString().toLowerCase()),
    );

    return {
      ...clinic,
      'distance_km': distKm,
      'doctors': doctorList,
    };
  }

  Future<Map<String, dynamic>?> getById(String id) async {
    final direct = await client.from('clinics').select().eq('id', id).maybeSingle();
    if (direct != null) return direct;
    try {
      return await client
          .from('clinics')
          .select()
          .or('owner_id.eq.$id,user_id.eq.$id')
          .limit(1)
          .maybeSingle();
    } catch (_) {
      return null;
    }
  }

  /// Resolves the clinic ID associated with the currently logged-in clinic owner or staff user.
  Future<String?> getCurrentUserClinicId() async {
    final user = client.auth.currentUser;
    if (user == null) return null;

    try {
      final ownedClinic = await client
          .from('clinics')
          .select('id')
          .eq('id', user.id)
          .maybeSingle();
      if (ownedClinic != null && ownedClinic['id'] != null) {
        return ownedClinic['id'].toString();
      }
    } catch (_) {}

    try {
      final profile = await client
          .from('profiles')
          .select('role')
          .eq('id', user.id)
          .maybeSingle();
      if (profile != null) {
        final role = profile['role']?.toString().toLowerCase().trim();
        if (role == 'clinic' || role == 'admin') {
          return user.id;
        }
      }
    } catch (_) {}

    try {
      final association = await client
          .from('clinic_doctors')
          .select('clinic_id')
          .eq('doctor_id', user.id)
          .eq('active', true)
          .limit(1)
          .maybeSingle();
      if (association != null && association['clinic_id'] != null) {
        return association['clinic_id'].toString();
      }
    } catch (_) {}

    return user.id;
  }

  Future<List<Map<String, dynamic>>> listAll() async {
    try {
      final result = await client
          .from('clinics')
          .select()
          .order('created_at', ascending: false);
      return List<Map<String, dynamic>>.from(result);
    } catch (_) {
      return list(orderBy: 'name');
    }
  }

  Future<List<Map<String, dynamic>>> getPendingClinics() async {
    List<Map<String, dynamic>> clinicsRows = [];
    try {
      final result = await client
          .from('clinics')
          .select()
          .or('status.eq.pending,is_approved.eq.false')
          .order('created_at', ascending: false);
      clinicsRows = List<Map<String, dynamic>>.from(result);
    } catch (_) {
      try {
        final result = await client
            .from('clinics')
            .select()
            .eq('status', 'pending');
        clinicsRows = List<Map<String, dynamic>>.from(result);
      } catch (_) {}
    }

    // Filter out explicitly approved/rejected/suspended rows cleanly
    final pendingMap = <String, Map<String, dynamic>>{};
    for (final raw in clinicsRows) {
      final row = Map<String, dynamic>.from(raw);
      final status = (row['status'] ?? 'pending').toString().trim().toLowerCase();
      final isApproved = row['is_approved'] == true;
      if (status == 'approved' ||
          status == 'rejected' ||
          status == 'suspended' ||
          isApproved) {
        continue;
      }
      final id = (row['id'] ?? row['owner_id'] ?? row['user_id'] ?? '').toString();
      if (id.isNotEmpty) {
        pendingMap[id] = row;
      }
    }

    // Fallback: inspect `profiles` where role='clinic' and status='pending' so no registration is missed
    try {
      final profileRows = await client
          .from('profiles')
          .select()
          .eq('role', 'clinic')
          .eq('status', 'pending');
      for (final p in profileRows) {
        final id = (p['id'] ?? '').toString();
        if (id.isEmpty) continue;
        if (pendingMap.containsKey(id)) {
          final existing = pendingMap[id]!;
          if ((existing['contact_person'] ?? '').toString().trim().isEmpty &&
              (p['full_name'] ?? '').toString().trim().isNotEmpty) {
            existing['contact_person'] = p['full_name'];
          }
          if ((existing['phone'] ?? '').toString().trim().isEmpty &&
              (p['phone'] ?? '').toString().trim().isNotEmpty) {
            existing['phone'] = p['phone'];
          }
          if ((existing['city'] ?? '').toString().trim().isEmpty &&
              (p['city'] ?? '').toString().trim().isNotEmpty) {
            existing['city'] = p['city'];
          }
        } else {
          pendingMap[id] = {
            'id': id,
            'owner_id': id,
            'user_id': id,
            'name': p['clinic_name'] ?? p['full_name'] ?? 'CareFlow Clinic',
            'clinic_name': p['clinic_name'] ?? p['full_name'],
            'contact_person': p['full_name'],
            'email': p['email'] ?? '',
            'phone': p['phone'] ?? '',
            'city': p['city'] ?? '',
            'status': 'pending',
            'is_approved': false,
          };
        }
      }
    } catch (_) {}

    return pendingMap.values.toList();
  }

  Future<List<Map<String, dynamic>>> getPendingClinicNotifications() async {
    try {
      final user = client.auth.currentUser;
      var query = client
          .from('careflow_notifications')
          .select()
          .eq('type', 'clinic_registration');
      if (user != null) {
        query = query.eq('user_id', user.id);
      }
      final result = await query.order('created_at', ascending: false).limit(20);
      return List<Map<String, dynamic>>.from(result);
    } catch (_) {
      return [];
    }
  }

  Future<Map<String, dynamic>> approveClinic(String clinicId) async {
    try {
      final res = await client.rpc(
        'careflow_admin_approve_clinic',
        params: {'p_clinic_id': clinicId},
      );
      if (res is Map) return Map<String, dynamic>.from(res);
      return {'success': true, 'status': 'approved', 'is_approved': true};
    } catch (_) {
      await client.from('clinics').update({
        'status': 'approved',
        'is_approved': true,
        'approved_at': DateTime.now().toUtc().toIso8601String(),
        'rejection_reason': null,
      }).eq('id', clinicId);
      await client
          .from('profiles')
          .update({'status': 'approved'})
          .eq('id', clinicId);
      return {'success': true, 'status': 'approved', 'is_approved': true};
    }
  }

  Future<Map<String, dynamic>> rejectClinic(
    String clinicId, {
    String? reason,
  }) async {
    final finalReason = (reason != null && reason.trim().isNotEmpty)
        ? reason.trim()
        : 'Rejected by platform administrator.';
    try {
      final res = await client.rpc(
        'careflow_admin_reject_clinic',
        params: {
          'p_clinic_id': clinicId,
          'p_reason': finalReason,
        },
      );
      if (res is Map) return Map<String, dynamic>.from(res);
      return {'success': true, 'status': 'rejected', 'is_approved': false};
    } catch (_) {
      await client.from('clinics').update({
        'status': 'rejected',
        'is_approved': false,
        'rejection_reason': finalReason,
      }).eq('id', clinicId);
      await client
          .from('profiles')
          .update({'status': 'rejected'})
          .eq('id', clinicId);
      return {'success': true, 'status': 'rejected', 'is_approved': false};
    }
  }

  Future<Map<String, dynamic>> suspendClinic(
    String clinicId, {
    String? reason,
  }) async {
    final res = await client.rpc(
      'careflow_admin_suspend_clinic',
      params: {
        'p_clinic_id': clinicId,
        'p_reason': reason ?? 'Suspended by platform administrator.',
      },
    );
    if (res is Map) return Map<String, dynamic>.from(res);
    return {'success': true, 'status': 'suspended'};
  }

  Future<Map<String, dynamic>> reactivateClinic(String clinicId) async {
    final res = await client.rpc(
      'careflow_admin_reactivate_clinic',
      params: {'p_clinic_id': clinicId},
    );
    if (res is Map) return Map<String, dynamic>.from(res);
    return {'success': true, 'status': 'approved'};
  }
}
