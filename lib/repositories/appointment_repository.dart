import 'package:supabase_flutter/supabase_flutter.dart';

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

    return List<Map<String, dynamic>>.from(data);
  }

  /// Creates a new appointment in the real CareFlow appointment table.
  /// Generates a unique `qr_token` if not already provided.
  Future<Map<String, dynamic>> create(Map<String, dynamic> values) async {
    final payload = Map<String, dynamic>.from(values);
    if (!payload.containsKey('qr_token') || payload['qr_token'] == null) {
      payload['qr_token'] =
          'CF-QR-${DateTime.now().millisecondsSinceEpoch}-${(values['patient_id'] ?? 'user').toString().padRight(4).substring(0, 4)}';
    }
    final data = await client
        .from('careflow_appointments')
        .insert(payload)
        .select()
        .single();

    return Map<String, dynamic>.from(data);
  }

  /// Cancels an existing appointment.
  Future<void> cancel(String id) async {
    await client
        .from('careflow_appointments')
        .update({'status': 'cancelled'})
        .eq('id', id);
  }

  /// Clinic QR check-in via `careflow_check_in_by_qr` RPC
  Future<Map<String, dynamic>> checkInByQr(String qrToken) async {
    try {
      final res = await client.rpc(
        'careflow_check_in_by_qr',
        params: {'p_qr_token': qrToken},
      );
      if (res is Map<String, dynamic>) return res;
      return {'success': true, 'data': res};
    } catch (_) {
      // Fallback: update status in careflow_appointments
      final updated = await client
          .from('careflow_appointments')
          .update({'status': 'checked_in'})
          .eq('qr_token', qrToken)
          .select()
          .maybeSingle();
      return updated ?? {'success': true};
    }
  }
}
