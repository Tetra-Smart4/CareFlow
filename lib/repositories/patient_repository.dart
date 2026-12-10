import 'package:supabase_flutter/supabase_flutter.dart';

class PatientRepository {
  SupabaseClient get client => Supabase.instance.client;

  static const List<String> activeAppointmentStatuses = [
    'pending',
    'confirmed',
    'booked',
    'checked_in',
    'called',
    'scheduled',
    'waiting',
    'in_progress',
    'in_consultation',
  ];

  static const Set<String> _activeAppointmentStatusSet = {
    'pending',
    'confirmed',
    'booked',
    'checked_in',
    'called',
    'scheduled',
    'waiting',
    'in_progress',
    'in_consultation',
  };

  static const Set<String> _activeQueueStatusSet = {
    'WAITING',
    'CALLED',
    'IN_CONSULTATION',
    'CHECKED_IN',
    'IN_PROGRESS',
  };

  static bool isActiveAppointmentStatus(dynamic status) {
    final normalized = (status ?? '').toString().trim().toLowerCase();
    return _activeAppointmentStatusSet.contains(normalized);
  }

  static bool isActiveQueueStatus(dynamic status) {
    final normalized = (status ?? '').toString().trim().toUpperCase();
    return _activeQueueStatusSet.contains(normalized);
  }

  /// Returns the patient record belonging to the
  /// currently authenticated Supabase user.
  ///
  /// In CareFlow:
  /// patients.id -> profiles.id
  Future<Map<String, dynamic>?> getCurrentPatient() async {
    final user = client.auth.currentUser;

    if (user == null) {
      return null;
    }

    final result = await client
        .from('patients')
        .select()
        .eq('id', user.id)
        .maybeSingle();

    return result;
  }

  /// Returns all registered patient profile records for admin governance.
  Future<List<Map<String, dynamic>>> list({String? orderBy}) async {
    final query = client
        .from('profiles')
        .select('id, full_name, email, phone, gender, city, status, date_of_birth, created_at')
        .eq('role', 'patient');

    final result = orderBy == null
        ? await query.order('created_at', ascending: false)
        : await query.order(orderBy);

    return List<Map<String, dynamic>>.from(result);
  }

  /// Returns ONLY patients who currently have an active/booked appointment
  /// or active queue/consultation with [doctorId].
  /// Completed, cancelled, and unrelated patients are strictly excluded.
  Future<List<Map<String, dynamic>>> listForDoctor(String doctorId) async {
    List<Map<String, dynamic>> appts = [];
    List<Map<String, dynamic>> queue = [];

    await Future.wait([
      client
          .from('careflow_appointments')
          .select()
          .eq('doctor_id', doctorId)
          .inFilter('status', activeAppointmentStatuses)
          .order('appointment_date', ascending: false)
          .order('appointment_time', ascending: false)
          .then((v) => appts = List<Map<String, dynamic>>.from(v))
          .catchError((_) => <Map<String, dynamic>>[]),
      client
          .from('careflow_queue')
          .select()
          .eq('doctor_id', doctorId)
          .order('created_at', ascending: false)
          .then((v) => queue = List<Map<String, dynamic>>.from(v))
          .catchError((_) => <Map<String, dynamic>>[]),
    ]);

    appts = appts.where((a) => isActiveAppointmentStatus(a['status'])).toList();
    queue = queue.where((q) => isActiveQueueStatus(q['status'])).toList();

    final patientIds = <String>{
      for (final a in appts) (a['patient_id'] ?? '').toString(),
      for (final q in queue) (q['patient_id'] ?? '').toString(),
    }..removeWhere((id) => id.isEmpty);

    if (patientIds.isEmpty) return [];

    final clinicIds = <String>{
      for (final a in appts) (a['clinic_id'] ?? '').toString(),
      for (final q in queue) (q['clinic_id'] ?? '').toString(),
    }..removeWhere((id) => id.isEmpty);

    final profileById = <String, Map<String, dynamic>>{};
    try {
      final profRaw = await client
          .from('profiles')
          .select('id, full_name, email, phone, gender, date_of_birth, city')
          .inFilter('id', patientIds.toList());
      for (final p in List<Map<String, dynamic>>.from(profRaw)) {
        profileById[p['id'].toString()] = p;
      }
    } catch (_) {}

    final clinicById = <String, String>{};
    if (clinicIds.isNotEmpty) {
      try {
        final clinRaw = await client
            .from('clinics')
            .select('id, name')
            .inFilter('id', clinicIds.toList());
        for (final c in List<Map<String, dynamic>>.from(clinRaw)) {
          clinicById[c['id'].toString()] = (c['name'] ?? 'Clinic').toString();
        }
      } catch (_) {}
    }

    final grouped = <String, Map<String, dynamic>>{};
    for (final pid in patientIds) {
      final prof = profileById[pid] ?? {};
      final pidAppts =
          appts.where((a) => a['patient_id']?.toString() == pid).toList();
      final pidQueue =
          queue.where((q) => q['patient_id']?.toString() == pid).toList();

      final latestAppt = pidAppts.isNotEmpty ? pidAppts.first : null;
      final latestQueue = pidQueue.isNotEmpty ? pidQueue.first : null;

      final clinicId = latestAppt?['clinic_id']?.toString() ??
          latestQueue?['clinic_id']?.toString() ??
          '';
      final reason = (latestAppt?['reason'] ??
              latestAppt?['chief_complaint'] ??
              '')
          .toString()
          .trim();

      int? computedAge;
      final dob = prof['date_of_birth']?.toString();
      if (dob != null && dob.isNotEmpty) {
        final parsed = DateTime.tryParse(dob);
        if (parsed != null) {
          computedAge = DateTime.now().difference(parsed).inDays ~/ 365;
        }
      }

      final queuePatientName = latestQueue?['patient_name']?.toString().trim();
      final fullName = (prof['full_name']?.toString().trim().isNotEmpty == true)
          ? prof['full_name'].toString().trim()
          : ((queuePatientName != null && queuePatientName.isNotEmpty)
              ? queuePatientName
              : 'Patient');

      grouped[pid] = {
        'id': pid,
        'patient_id': pid,
        'full_name': fullName,
        'phone': (prof['phone'] ?? '').toString(),
        'email': (prof['email'] ?? '').toString(),
        'gender': (prof['gender'] ?? '').toString(),
        'age': ?computedAge,
        if (clinicId.isNotEmpty) 'clinic_id': clinicId,
        if (clinicId.isNotEmpty)
          'clinic_name': clinicById[clinicId] ?? 'CareFlow Clinic',
        if (latestAppt?['id'] != null)
          'latest_appointment_id': latestAppt!['id'].toString(),
        if (latestQueue?['id'] != null)
          'latest_queue_id': latestQueue!['id'].toString(),
        if (latestQueue?['token_no'] != null)
          'token_no': latestQueue!['token_no'],
        if (latestAppt?['appointment_date'] != null)
          'latest_appointment_date':
              latestAppt!['appointment_date'].toString(),
        if (latestAppt?['appointment_time'] != null)
          'latest_appointment_time':
              latestAppt!['appointment_time'].toString(),
        if (reason.isNotEmpty) 'latest_reason': reason,
        'latest_status': (latestQueue?['status'] ??
                latestAppt?['status'] ??
                'confirmed')
            .toString(),
        'appointment_count': pidAppts.length,
        'has_active_access': true,
      };
    }

    final result = grouped.values.toList();
    result.sort((a, b) {
      final dB = (b['latest_appointment_date'] ?? '').toString();
      final dA = (a['latest_appointment_date'] ?? '').toString();
      final cmp = dB.compareTo(dA);
      if (cmp != 0) return cmp;
      return (a['full_name'] ?? '')
          .toString()
          .toLowerCase()
          .compareTo((b['full_name'] ?? '').toString().toLowerCase());
    });
    return result;
  }

  /// Checks whether the currently signed-in doctor has active appointment/consultation
  /// access to [patientId].
  Future<bool> hasActiveDoctorAccess({
    required String patientId,
    String? doctorId,
  }) async {
    final resolvedDoctorId = doctorId ?? client.auth.currentUser?.id;
    if (resolvedDoctorId == null || resolvedDoctorId.isEmpty || patientId.isEmpty) {
      return false;
    }

    try {
      final res = await client.rpc(
        'careflow_has_active_access',
        params: {
          'p_patient_id': patientId,
          'p_doctor_id': resolvedDoctorId,
        },
      );
      if (res is bool) return res;
    } catch (_) {}

    try {
      final appts = await client
          .from('careflow_appointments')
          .select('id, status')
          .eq('patient_id', patientId)
          .eq('doctor_id', resolvedDoctorId)
          .inFilter('status', activeAppointmentStatuses)
          .limit(1);
      if ((appts as List).isNotEmpty) return true;
    } catch (_) {}

    try {
      final q = await client
          .from('careflow_queue')
          .select('id, status')
          .eq('patient_id', patientId)
          .eq('doctor_id', resolvedDoctorId)
          .limit(5);
      for (final row in List<Map<String, dynamic>>.from(q)) {
        if (isActiveQueueStatus(row['status'])) return true;
      }
    } catch (_) {}

    return false;
  }

  /// Loads patient's chronic conditions, CareFlow AI health memory, allergies,
  /// and uploaded lab reports strictly while the doctor has active consultation access.
  Future<Map<String, dynamic>> loadActivePatientClinicalContext(
    String patientId,
  ) async {
    final doctorId = client.auth.currentUser?.id;
    final hasAccess = await hasActiveDoctorAccess(
      patientId: patientId,
      doctorId: doctorId,
    );
    if (!hasAccess) {
      return const {
        'has_access': false,
        'conditions': <Map<String, dynamic>>[],
        'allergies': <Map<String, dynamic>>[],
        'reports': <Map<String, dynamic>>[],
        'health_memory': <Map<String, dynamic>>[],
      };
    }

    List<Map<String, dynamic>> healthMemory = [];
    List<Map<String, dynamic>> aiMemory = [];
    List<Map<String, dynamic>> conditions = [];
    List<Map<String, dynamic>> allergies = [];
    List<Map<String, dynamic>> reports = [];
    List<Map<String, dynamic>> extractions = [];
    Map<String, dynamic>? patientRow;

    await Future.wait([
      client
          .from('patients')
          .select()
          .eq('id', patientId)
          .maybeSingle()
          .then((v) => patientRow = v)
          .catchError((_) => null),
      client
          .from('careflow_patient_health_memory')
          .select('category, condition_key, condition_label, severity, notes, is_active, last_updated_at')
          .eq('patient_id', patientId)
          .eq('is_active', true)
          .order('last_updated_at', ascending: false)
          .then((v) => healthMemory = List<Map<String, dynamic>>.from(v))
          .catchError((_) => <Map<String, dynamic>>[]),
      client
          .from('careflow_ai_memory')
          .select('category, fact_key, fact_value, updated_at')
          .eq('patient_id', patientId)
          .order('updated_at', ascending: false)
          .then((v) => aiMemory = List<Map<String, dynamic>>.from(v))
          .catchError((_) => <Map<String, dynamic>>[]),
      client
          .from('careflow_patient_conditions')
          .select()
          .eq('patient_id', patientId)
          .then((v) => conditions = List<Map<String, dynamic>>.from(v))
          .catchError((_) => <Map<String, dynamic>>[]),
      client
          .from('careflow_patient_allergies')
          .select()
          .eq('patient_id', patientId)
          .then((v) => allergies = List<Map<String, dynamic>>.from(v))
          .catchError((_) => <Map<String, dynamic>>[]),
      client
          .from('careflow_reports')
          .select()
          .eq('patient_id', patientId)
          .order('created_at', ascending: false)
          .limit(15)
          .then((v) => reports = List<Map<String, dynamic>>.from(v))
          .catchError((_) => <Map<String, dynamic>>[]),
      client
          .from('careflow_report_extractions')
          .select()
          .eq('patient_id', patientId)
          .order('created_at', ascending: false)
          .limit(15)
          .then((v) => extractions = List<Map<String, dynamic>>.from(v))
          .catchError((_) => <Map<String, dynamic>>[]),
    ]);

    return {
      'has_access': true,
      'patient_profile': ?patientRow,
      'health_memory': healthMemory,
      'ai_memory': aiMemory,
      'conditions': conditions,
      'allergies': allergies,
      'reports': reports,
      'report_extractions': extractions,
    };
  }
}
