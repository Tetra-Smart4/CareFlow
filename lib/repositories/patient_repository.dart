import 'package:supabase_flutter/supabase_flutter.dart';

class PatientRepository {
  SupabaseClient get client => Supabase.instance.client;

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

  /// Returns all patients who have booked appointments, queue entries,
  /// consultations, or follow-ups with [doctorId], enriched with their latest
  /// appointment details, booked symptoms/reason, and profile info.
  Future<List<Map<String, dynamic>>> listForDoctor(String doctorId) async {
    List<Map<String, dynamic>> appts = [];
    List<Map<String, dynamic>> queue = [];
    List<Map<String, dynamic>> consults = [];
    List<Map<String, dynamic>> followups = [];

    await Future.wait([
      client
          .from('careflow_appointments')
          .select()
          .eq('doctor_id', doctorId)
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
      client
          .from('careflow_consultations')
          .select()
          .eq('doctor_id', doctorId)
          .order('created_at', ascending: false)
          .then((v) => consults = List<Map<String, dynamic>>.from(v))
          .catchError((_) => <Map<String, dynamic>>[]),
      client
          .from('careflow_followups')
          .select()
          .eq('doctor_id', doctorId)
          .order('created_at', ascending: false)
          .then((v) => followups = List<Map<String, dynamic>>.from(v))
          .catchError((_) => <Map<String, dynamic>>[]),
    ]);

    final patientIds = <String>{
      for (final a in appts) (a['patient_id'] ?? '').toString(),
      for (final q in queue) (q['patient_id'] ?? '').toString(),
      for (final c in consults) (c['patient_id'] ?? '').toString(),
      for (final f in followups) (f['patient_id'] ?? '').toString(),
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
      final pidConsults =
          consults.where((c) => c['patient_id']?.toString() == pid).toList();

      final latestAppt = pidAppts.isNotEmpty ? pidAppts.first : null;
      final latestQueue = pidQueue.isNotEmpty ? pidQueue.first : null;
      final latestConsult = pidConsults.isNotEmpty ? pidConsults.first : null;

      final clinicId = latestAppt?['clinic_id']?.toString() ??
          latestQueue?['clinic_id']?.toString() ??
          '';
      final reason = (latestAppt?['reason'] ??
              latestAppt?['chief_complaint'] ??
              latestConsult?['chief_complaint'] ??
              latestConsult?['symptoms'] ??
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
                (latestConsult != null ? 'completed' : 'confirmed'))
            .toString(),
        'appointment_count': pidAppts.length,
        'consultation_count': pidConsults.length,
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
}
