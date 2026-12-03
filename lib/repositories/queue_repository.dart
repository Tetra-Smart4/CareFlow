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

  /// Patient joins live queue.
  Future<Map<String, dynamic>> checkIn(Map<String, dynamic> values) async {
    final payload = Map<String, dynamic>.from(values);
    if (!payload.containsKey('status')) {
      payload['status'] = 'WAITING';
    }
    final data = await client
        .from('careflow_queue')
        .insert(payload)
        .select()
        .single();
    return Map<String, dynamic>.from(data);
  }

  /// Update queue status: WAITING -> CALLED -> IN_CONSULTATION -> COMPLETED
  Future<void> updateStatus(String id, String status) async {
    final upper = status.toUpperCase();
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

    await client.from('careflow_queue').update(updates).eq('id', id);
  }

  /// Doctor's "Call Next Patient" workflow:
  /// Completes any in-progress patient and calls the earliest WAITING patient.
  Future<Map<String, dynamic>?> callNextPatient(String doctorId) async {
    try {
      final active = await client
          .from('careflow_queue')
          .select('id, appointment_id')
          .eq('doctor_id', doctorId)
          .inFilter('status', ['CALLED', 'IN_CONSULTATION']);
      for (final row in active) {
        await updateStatus(row['id'].toString(), 'COMPLETED');
        if (row['appointment_id'] != null) {
          await client
              .from('careflow_appointments')
              .update({'status': 'completed'})
              .eq('id', row['appointment_id']);
        }
      }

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
