import 'package:supabase_flutter/supabase_flutter.dart';

class DoctorConsentRepository {
  SupabaseClient get client => Supabase.instance.client;

  /// Loads doctors associated with the patient through appointments,
  /// plus all clinic doctors, along with their current access grant status.
  Future<List<Map<String, dynamic>>> listDoctorsWithGrants({
    required String patientId,
  }) async {
    try {
      // 1. Fetch patient's appointments to get their doctors
      final appointments = await client
          .from('careflow_appointments')
          .select('doctor_id, doctor_name')
          .eq('patient_id', patientId);

      // 2. Fetch all registered doctor profiles as options
      final doctorProfiles = await client
          .from('profiles')
          .select('id, full_name, email, role')
          .eq('role', 'doctor');

      // 3. Fetch current grants from careflow_doctor_access_grants
      final grants = await client
          .from('careflow_doctor_access_grants')
          .select()
          .eq('patient_id', patientId);

      // Build unique doctor map
      final Map<String, Map<String, dynamic>> doctorMap = {};

      for (final doc in doctorProfiles) {
        final id = doc['id'].toString();
        final name = doc['full_name']?.toString() ?? 'Doctor';
        doctorMap[id] = {
          'doctor_id': id,
          'doctor_name': name.toLowerCase().startsWith('dr.') ? name : 'Dr. $name',
          'specialization': 'Consulting Physician',
          'is_granted': false,
        };
      }

      for (final appt in appointments) {
        final id = appt['doctor_id']?.toString();
        if (id != null && id.isNotEmpty) {
          final name = appt['doctor_name']?.toString() ?? 'Doctor';
          if (!doctorMap.containsKey(id)) {
            doctorMap[id] = {
              'doctor_id': id,
              'doctor_name': name.toLowerCase().startsWith('dr.') ? name : 'Dr. $name',
              'specialization': 'Appointed Doctor',
              'is_granted': false,
            };
          }
        }
      }

      // If no doctors exist in database yet (e.g. demo), add fallback demo doctor
      if (doctorMap.isEmpty) {
        doctorMap['demo-doctor-id'] = {
          'doctor_id': 'demo-doctor-id',
          'doctor_name': 'Dr. Priya Sharma',
          'specialization': 'General Physician',
          'is_granted': false,
        };
      }

      // Apply grant statuses
      for (final grant in grants) {
        final docId = grant['doctor_id']?.toString();
        if (docId != null && doctorMap.containsKey(docId)) {
          final isRevoked = grant['is_revoked'] == true ||
              grant['status'] == 'revoked' ||
              grant['is_active'] == false;
          doctorMap[docId]!['is_granted'] = !isRevoked;
          doctorMap[docId]!['grant_id'] = grant['id'];
          doctorMap[docId]!['updated_at'] = grant['updated_at'] ?? grant['granted_at'];
        }
      }

      return doctorMap.values.toList();
    } catch (_) {
      return [];
    }
  }

  /// Toggles doctor access grant ON (is_revoked: false) or OFF (is_revoked: true).
  Future<void> setConsent({
    required String patientId,
    required String doctorId,
    required bool granted,
  }) async {
    final now = DateTime.now().toIso8601String();

    try {
      if (granted) {
        // Check if row already exists
        final existing = await client
            .from('careflow_doctor_access_grants')
            .select('id')
            .eq('patient_id', patientId)
            .eq('doctor_id', doctorId)
            .maybeSingle();

        if (existing != null) {
          await client.from('careflow_doctor_access_grants').update({
            'status': 'active',
            'is_active': true,
            'is_revoked': false,
            'revoked_at': null,
            'granted_at': now,
            'updated_at': now,
          }).eq('id', existing['id']);
        } else {
          await client.from('careflow_doctor_access_grants').insert({
            'patient_id': patientId,
            'doctor_id': doctorId,
            'status': 'active',
            'is_active': true,
            'is_revoked': false,
            'granted_at': now,
            'updated_at': now,
          });
        }
      } else {
        await client.from('careflow_doctor_access_grants').update({
          'status': 'revoked',
          'is_active': false,
          'is_revoked': true,
          'revoked_at': now,
          'updated_at': now,
        }).eq('patient_id', patientId).eq('doctor_id', doctorId);
      }
    } catch (_) {
      // Fallback: also try updating careflow_record_access_grants for compatibility
      try {
        if (granted) {
          await client.from('careflow_record_access_grants').upsert({
            'patient_id': patientId,
            'doctor_id': doctorId,
            'status': 'active',
            'is_active': true,
            'is_revoked': false,
            'granted_at': now,
          });
        } else {
          await client.from('careflow_record_access_grants').update({
            'status': 'revoked',
            'is_active': false,
            'is_revoked': true,
            'revoked_at': now,
          }).eq('patient_id', patientId).eq('doctor_id', doctorId);
        }
      } catch (_) {}
    }
  }
}
