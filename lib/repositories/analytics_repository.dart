import 'package:supabase_flutter/supabase_flutter.dart';

class AnalyticsRepository {
  SupabaseClient get client => Supabase.instance.client;

  /// Platform Admin aggregated platform statistics from PostgreSQL.
  Future<Map<String, int>> getAdminPlatformStats() async {
    int totalPatients = 0;
    int totalClinics = 0;
    int approvedClinics = 0;
    int pendingClinics = 0;
    int totalDoctors = 0;
    int approvedDoctors = 0;
    int pendingDoctors = 0;

    try {
      final patientsRes = await client
          .from('profiles')
          .select('id')
          .eq('role', 'patient');
      totalPatients = patientsRes.length;
    } catch (_) {}

    try {
      final clinicsRes =
          await client.from('clinics').select('id, status, is_approved');
      final countedIds = <String>{};
      final pendingIds = <String>{};
      for (final c in clinicsRes) {
        final id = (c['id'] ?? '').toString();
        if (id.isNotEmpty) countedIds.add(id);
        final s = (c['status'] ?? 'pending').toString().trim().toLowerCase();
        final isApp = c['is_approved'] == true;
        if (s == 'approved' || isApp) {
          approvedClinics++;
        } else if (s == 'pending' || (s != 'rejected' && s != 'suspended')) {
          if (id.isNotEmpty) pendingIds.add(id);
        }
      }
      try {
        final pendingProfiles = await client
            .from('profiles')
            .select('id')
            .eq('role', 'clinic')
            .eq('status', 'pending');
        for (final p in pendingProfiles) {
          final id = (p['id'] ?? '').toString();
          if (id.isNotEmpty && !countedIds.contains(id)) {
            countedIds.add(id);
            pendingIds.add(id);
          }
        }
      } catch (_) {}
      totalClinics = countedIds.length;
      pendingClinics = pendingIds.length;
    } catch (_) {}

    try {
      final docsRes = await client
          .from('doctors')
          .select('id, approval_status');
      totalDoctors = docsRes.length;
      for (final d in docsRes) {
        final s = (d['approval_status'] ?? 'pending_admin').toString().toLowerCase();
        if (s == 'approved' || s == 'active') approvedDoctors++;
        if (s == 'pending' || s == 'pending_admin' || s == 'invited') {
          pendingDoctors++;
        }
      }
    } catch (_) {
      try {
        final doctorsRes = await client
            .from('profiles')
            .select('id, status')
            .eq('role', 'doctor');
        totalDoctors = doctorsRes.length;
        for (final d in doctorsRes) {
          final s = (d['status'] ?? 'active').toString().toLowerCase();
          if (s == 'active' || s == 'approved') approvedDoctors++;
          if (s == 'pending' || s == 'pending_admin') pendingDoctors++;
        }
      } catch (_) {}
    }

    return {
      'totalPatients': totalPatients,
      'totalClinics': totalClinics,
      'approvedClinics': approvedClinics,
      'pendingClinics': pendingClinics,
      'totalDoctors': totalDoctors,
      'approvedDoctors': approvedDoctors,
      'pendingDoctors': pendingDoctors,
      'pendingApprovals': pendingClinics + pendingDoctors,
    };
  }

  /// Clinic operations aggregated statistics from PostgreSQL.
  Future<Map<String, int>> getClinicStats(String clinicId) async {
    int todayAppointments = 0;
    int todayPending = 0;
    int todayCompleted = 0;
    int activeDoctors = 0;
    int waitingPatients = 0;
    int completedConsultations = 0;
    int pendingRequests = 0;
    final distinctPatients = <String>{};

    final now = DateTime.now();
    final todayStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    try {
      final appts = await client
          .from('careflow_appointments')
          .select('id, patient_id, status, appointment_date')
          .eq('clinic_id', clinicId);

      for (final a in appts) {
        final pid = a['patient_id']?.toString() ?? '';
        if (pid.isNotEmpty) distinctPatients.add(pid);

        final status = (a['status'] ?? '').toString().toLowerCase();
        final date = (a['appointment_date'] ?? '').toString();

        if (date.startsWith(todayStr) && status != 'cancelled') {
          todayAppointments++;
          if (status == 'completed') {
            todayCompleted++;
          } else if (status != 'no_show' && status != 'rejected') {
            todayPending++;
          }
        }
        if (status == 'checked_in' || status == 'waiting') {
          waitingPatients++;
        } else if (status == 'completed') {
          completedConsultations++;
        } else if (status == 'pending') {
          pendingRequests++;
        }
      }
    } catch (_) {}

    try {
      final consults = await client
          .from('careflow_consultations')
          .select('patient_id')
          .eq('clinic_id', clinicId);
      for (final c in consults) {
        final pid = c['patient_id']?.toString() ?? '';
        if (pid.isNotEmpty) distinctPatients.add(pid);
      }
    } catch (_) {}

    try {
      final reports = await client
          .from('careflow_reports')
          .select('patient_id')
          .eq('clinic_id', clinicId);
      for (final r in reports) {
        final pid = r['patient_id']?.toString() ?? '';
        if (pid.isNotEmpty) distinctPatients.add(pid);
      }
    } catch (_) {}

    try {
      final docs = await client
          .from('clinic_doctors')
          .select('doctor_id')
          .eq('clinic_id', clinicId)
          .eq('active', true);
      activeDoctors = docs.length;
    } catch (_) {}

    return {
      'todayAppointments': todayAppointments,
      'todayScheduled': todayAppointments,
      'todayPending': todayPending,
      'todayCompleted': todayCompleted,
      'activeDoctors': activeDoctors,
      'totalPatients': distinctPatients.length,
      'waitingPatients': waitingPatients,
      'completedConsultations': completedConsultations,
      'pendingRequests': pendingRequests,
    };
  }

  /// Doctor operational statistics from PostgreSQL.
  Future<Map<String, int>> getDoctorStats(String doctorId) async {
    int todayAppointments = 0;
    int waitingPatients = 0;
    int completedConsultations = 0;
    int followUps = 0;

    final now = DateTime.now();
    final todayStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    try {
      final appts = await client
          .from('careflow_appointments')
          .select('id, status, appointment_date')
          .eq('doctor_id', doctorId);

      for (final a in appts) {
        final status = (a['status'] ?? '').toString().toLowerCase();
        final date = (a['appointment_date'] ?? '').toString();

        if (date.startsWith(todayStr)) {
          todayAppointments++;
        }
        if (status == 'checked_in' || status == 'waiting') {
          waitingPatients++;
        } else if (status == 'completed') {
          completedConsultations++;
        }
      }
    } catch (_) {}

    try {
      final fUps = await client
          .from('careflow_followups')
          .select('id')
          .eq('doctor_id', doctorId);
      followUps = fUps.length;
    } catch (_) {}

    return {
      'todayAppointments': todayAppointments,
      'waitingPatients': waitingPatients,
      'completedConsultations': completedConsultations,
      'followUps': followUps,
    };
  }

  Future<List<Map<String, dynamic>>> list() async => [];
}
