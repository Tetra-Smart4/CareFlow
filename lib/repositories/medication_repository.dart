import 'package:supabase_flutter/supabase_flutter.dart';

class MedicationRepository {
  SupabaseClient get client => Supabase.instance.client;

  /// Privacy-safe missed-dose alert text (omits medicine name, dosage & diagnosis).
  static String formatPrivacySafeMissedAlert({
    required String patientName,
    required String scheduledTimeLabel,
  }) {
    final trimmed = patientName.trim();
    final firstName =
        trimmed.isEmpty ? 'Your family member' : trimmed.split(RegExp(r'\s+')).first;
    final cleanTime = scheduledTimeLabel.trim().isEmpty
        ? 'scheduled'
        : scheduledTimeLabel.trim();
    return '$firstName missed their scheduled $cleanTime medicine reminder.';
  }

  /// Pure formatter for legacy callers/tests. New escalation paths use
  /// [formatPrivacySafeMissedAlert] so medicine names never leak on lock screens.
  static String formatMissedMedicineAlert({
    required String patientName,
    required String medicineName,
    String? dosage,
    required String scheduledTimeLabel,
  }) {
    final pName = patientName.trim().isEmpty ? 'Your Patient' : patientName.trim();
    final mName =
        medicineName.trim().isEmpty ? 'Prescribed Medicine' : medicineName.trim();
    final cleanDosage = dosage?.trim() ?? '';
    final medWithDose = cleanDosage.isNotEmpty ? '$mName ($cleanDosage)' : mName;
    final cleanTime =
        scheduledTimeLabel.trim().isEmpty ? 'Scheduled Time' : scheduledTimeLabel.trim();
    return 'Missed Medicine Alert: $pName has not taken $medWithDose scheduled for $cleanTime. Please check in with them.';
  }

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
    final normalized = status.toLowerCase();
    final updateData = <String, dynamic>{'status': normalized};
    if (normalized == 'taken') {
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

  /// Log missed dose escalation & dispatch caretaker notifications when needed
  Future<Map<String, dynamic>?> logMissedDoseEscalation({
    required String patientId,
    required String medicineName,
    String? dosage,
    String? doseId,
    String? scheduledTime,
  }) async {
    String patientName = 'Patient';
    try {
      final prof = await client
          .from('profiles')
          .select('full_name')
          .eq('id', patientId)
          .maybeSingle();
      final raw = (prof?['full_name'] ?? '').toString().trim();
      if (raw.isNotEmpty) patientName = raw;
    } catch (_) {}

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

    final contactName =
        emergencyContact?['name']?.toString() ?? 'Emergency Contact';
    final contactPhone = emergencyContact?['phone']?.toString() ?? '';
    final alertMsg = formatPrivacySafeMissedAlert(
      patientName: patientName,
      scheduledTimeLabel: scheduledTime ?? 'today',
    );

    if (doseId != null && doseId.isNotEmpty) {
      try {
        final alertPayload = <String, dynamic>{
          'dose_id': doseId,
          'event_type': 'caregiver_escalation',
          'recipient_type': 'emergency_contact',
          'recipient_id':
              (emergencyContact?['id'] ?? contactPhone).toString().isNotEmpty
                  ? (emergencyContact?['id'] ?? contactPhone).toString()
                  : patientId,
          'delivery_channel': 'in_app',
          'payload': {
            'title': 'CareFlow Alert',
            'body': alertMsg,
            'contact_name': contactName,
            'contact_phone': contactPhone,
            'patient_id': patientId,
          },
          'status': 'delivered',
          'dispatched_at': DateTime.now().toUtc().toIso8601String(),
        };
        await client
            .from('careflow_medication_alert_events')
            .insert(alertPayload);
      } catch (_) {}
    }

    try {
      final caretakerUserId = emergencyContact?['caretaker_user_id']?.toString();
      if (caretakerUserId != null && caretakerUserId.isNotEmpty) {
        await client.from('careflow_notifications').insert({
          'user_id': caretakerUserId,
          'title': 'CareFlow Alert',
          'body': alertMsg,
          'message': alertMsg,
          'type': 'caregiver_alert',
          if (doseId != null && doseId.isNotEmpty) 'dose_id': doseId,
          'action_type': 'missed_dose_alert',
          'is_read': false,
        });
      }
    } catch (_) {}

    // Best-effort Edge Function push dispatch if available
    try {
      await client.functions.invoke('medication-scheduler').timeout(
            const Duration(seconds: 2),
          );
    } catch (_) {}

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
