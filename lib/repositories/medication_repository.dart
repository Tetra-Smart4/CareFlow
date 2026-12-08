import 'package:supabase_flutter/supabase_flutter.dart';

class MedicationRepository {
  SupabaseClient get client => Supabase.instance.client;

  /// Loads scheduled doses from `careflow_scheduled_doses`
  Future<List<Map<String, dynamic>>> listScheduledDoses({
    String? patientId,
    String? status,
  }) async {
    try {
      var query = client.from('careflow_scheduled_doses').select();
      if (patientId != null && patientId.isNotEmpty) {
        query = query.eq('patient_id', patientId);
      }
      if (status != null && status.isNotEmpty) {
        query = query.eq('status', status.toLowerCase());
      }
      final result = await query.order('scheduled_time', ascending: true);
      return List<Map<String, dynamic>>.from(result);
    } catch (_) {
      return [];
    }
  }

  /// Mark dose Taken, Skipped, or Missed
  Future<void> updateDoseStatus(String doseId, String status) async {
    final updateData = <String, dynamic>{
      'status': status.toLowerCase(),
    };
    if (status.toLowerCase() == 'taken') {
      updateData['taken_at'] = DateTime.now().toIso8601String();
    }
    await client
        .from('careflow_scheduled_doses')
        .update(updateData)
        .eq('id', doseId);
  }

  /// Record adherence log into `careflow_medication_adherence`
  Future<void> recordAdherence({
    required String patientId,
    required String medicineName,
    required String status,
    String? doseId,
    String? dosage,
  }) async {
    final today = DateTime.now().toIso8601String().split('T').first;
    try {
      final payload = <String, dynamic>{
        'patient_id': patientId,
        'medicine_name': medicineName,
        'status': status.toLowerCase(),
        'date': today,
        'created_at': DateTime.now().toIso8601String(),
      };
      if (doseId != null) payload['dose_id'] = doseId;
      if (dosage != null) payload['dosage'] = dosage;
      await client.from('careflow_medication_adherence').insert(payload);
    } catch (_) {
      try {
        await client.from('careflow_medication_adherence').insert({
          'patient_id': patientId,
          'status': status.toLowerCase(),
          'date': today,
        });
      } catch (_) {}
    }
  }

  /// Log missed dose escalation to `careflow_medication_alert_events` and in-app `notifications`
  Future<Map<String, dynamic>?> logMissedDoseEscalation({
    required String patientId,
    required String medicineName,
    String? doseId,
    String? scheduledTime,
  }) async {
    // 1. Fetch primary emergency contact
    Map<String, dynamic>? emergencyContact;
    try {
      final contacts = await client
          .from('emergency_contacts')
          .select()
          .eq('patient_id', patientId)
          .order('created_at', ascending: false)
          .limit(1);
      if (contacts.isNotEmpty) {
        emergencyContact = Map<String, dynamic>.from(contacts.first);
      }
    } catch (_) {
      try {
        final fallback = await client
            .from('careflow_emergency_contacts')
            .select()
            .eq('patient_id', patientId)
            .order('created_at', ascending: false)
            .limit(1);
        if (fallback.isNotEmpty) {
          emergencyContact = Map<String, dynamic>.from(fallback.first);
        }
      } catch (_) {}
    }

    final contactName = emergencyContact?['name']?.toString() ?? 'Emergency Contact';
    final contactPhone = emergencyContact?['phone']?.toString() ?? '';
    final hasContact = emergencyContact != null && contactPhone.isNotEmpty;

    // 2. Insert into `careflow_medication_alert_events`
    try {
      final alertPayload = <String, dynamic>{
        'patient_id': patientId,
        'medicine_name': medicineName,
        'alert_type': 'MISSED_DOSE_ESCALATION',
        'emergency_contact_name': contactName,
        'emergency_contact_phone': contactPhone,
        'message': hasContact
            ? 'Missed dose of $medicineName. Escalated to $contactName ($contactPhone).'
            : 'Missed dose of $medicineName. No emergency contact registered.',
        'created_at': DateTime.now().toIso8601String(),
      };
      if (doseId != null) alertPayload['dose_id'] = doseId;
      await client.from('careflow_medication_alert_events').insert(alertPayload);
    } catch (_) {
      try {
        await client.from('careflow_medication_alert_events').insert({
          'patient_id': patientId,
          'medicine_name': medicineName,
          'message': 'Missed dose of $medicineName.',
        });
      } catch (_) {}
    }

    // 3. Log in-app notification in `notifications` (or `careflow_notifications`)
    try {
      await client.from('notifications').insert({
        'user_id': patientId,
        'title': '🚨 Missed Dose Escalation: $medicineName',
        'message': hasContact
            ? 'A scheduled dose of $medicineName was missed. Automated alert flagged for $contactName ($contactPhone).'
            : 'A scheduled dose of $medicineName was missed. Please add an emergency contact to enable automatic escalation alerts.',
        'type': 'medication_alert',
        'is_read': false,
        'created_at': DateTime.now().toIso8601String(),
      });
    } catch (_) {
      try {
        await client.from('careflow_notifications').insert({
          'user_id': patientId,
          'title': '🚨 Missed Dose Escalation: $medicineName',
          'message': 'A scheduled dose of $medicineName was missed.',
          'type': 'medication_alert',
          'is_read': false,
        });
      } catch (_) {}
    }

    return emergencyContact;
  }

  /// Load adherence history from `careflow_medication_adherence`
  Future<List<Map<String, dynamic>>> loadAdherence(String patientId) async {
    try {
      final res = await client
          .from('careflow_medication_adherence')
          .select()
          .eq('patient_id', patientId)
          .order('date', ascending: false);
      return List<Map<String, dynamic>>.from(res);
    } catch (_) {
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> list({String? orderBy}) async {
    return listScheduledDoses();
  }
}
