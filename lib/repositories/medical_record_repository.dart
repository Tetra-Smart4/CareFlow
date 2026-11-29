import 'package:supabase_flutter/supabase_flutter.dart';

class MedicalRecordRepository {
  SupabaseClient get client => Supabase.instance.client;

  /// Loads full medical history from `careflow_patient_medical_history`
  Future<List<Map<String, dynamic>>> list({
    String? patientId,
    String? orderBy,
  }) async {
    try {
      var query = client.from('careflow_patient_medical_history').select();
      if (patientId != null && patientId.isNotEmpty) {
        query = query.eq('patient_id', patientId);
      }
      final result = orderBy == null
          ? await query.order('created_at', ascending: false)
          : await query.order(orderBy);
      return List<Map<String, dynamic>>.from(result);
    } catch (_) {
      return [];
    }
  }

  /// Patient Conditions from `careflow_patient_conditions`
  Future<List<Map<String, dynamic>>> loadConditions(String patientId) async {
    try {
      final res = await client
          .from('careflow_patient_conditions')
          .select()
          .eq('patient_id', patientId);
      return List<Map<String, dynamic>>.from(res);
    } catch (_) {
      return [];
    }
  }

  /// Patient Allergies from `careflow_patient_allergies`
  Future<List<Map<String, dynamic>>> loadAllergies(String patientId) async {
    try {
      final res = await client
          .from('careflow_patient_allergies')
          .select()
          .eq('patient_id', patientId);
      return List<Map<String, dynamic>>.from(res);
    } catch (_) {
      return [];
    }
  }

  /// Patient Active Medications from `careflow_patient_medications`
  Future<List<Map<String, dynamic>>> loadPatientMedications(String patientId) async {
    try {
      final res = await client
          .from('careflow_patient_medications')
          .select()
          .eq('patient_id', patientId);
      return List<Map<String, dynamic>>.from(res);
    } catch (_) {
      return [];
    }
  }

  /// Patient Documents from `careflow_patient_documents`
  Future<List<Map<String, dynamic>>> loadDocuments(String patientId) async {
    try {
      final res = await client
          .from('careflow_patient_documents')
          .select()
          .eq('patient_id', patientId);
      return List<Map<String, dynamic>>.from(res);
    } catch (_) {
      return [];
    }
  }

  /// Lab Reports from `careflow_lab_reports`
  Future<List<Map<String, dynamic>>> loadLabReports(String patientId) async {
    try {
      final res = await client
          .from('careflow_lab_reports')
          .select()
          .eq('patient_id', patientId);
      return List<Map<String, dynamic>>.from(res);
    } catch (_) {
      return [];
    }
  }

  /// Record Access Grants (Consent) from `careflow_record_access_grants`
  Future<List<Map<String, dynamic>>> loadAccessGrants(String patientId) async {
    try {
      final res = await client
          .from('careflow_record_access_grants')
          .select()
          .eq('patient_id', patientId);
      return List<Map<String, dynamic>>.from(res);
    } catch (_) {
      return [];
    }
  }

  /// Grant Doctor Access with expiration
  Future<void> grantAccess({
    required String patientId,
    required String doctorId,
    Duration duration = const Duration(hours: 24),
  }) async {
    await client.from('careflow_record_access_grants').insert({
      'patient_id': patientId,
      'doctor_id': doctorId,
      'granted_at': DateTime.now().toIso8601String(),
      'expires_at': DateTime.now().add(duration).toIso8601String(),
      'status': 'ACTIVE',
    });
  }
}
