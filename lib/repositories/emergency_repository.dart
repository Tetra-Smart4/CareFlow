import 'package:supabase_flutter/supabase_flutter.dart';

class EmergencyRepository {
  SupabaseClient get client => Supabase.instance.client;

  /// Loads emergency contacts from `emergency_contacts` (with fallback to `careflow_emergency_contacts`).
  Future<List<Map<String, dynamic>>> list({
    String? patientId,
    String? orderBy,
  }) async {
    try {
      var query = client.from('emergency_contacts').select();
      if (patientId != null && patientId.isNotEmpty) {
        query = query.eq('patient_id', patientId);
      }
      final result = orderBy == null
          ? await query.order('created_at', ascending: false)
          : await query.order(orderBy);
      return List<Map<String, dynamic>>.from(result);
    } catch (_) {
      try {
        var query = client.from('careflow_emergency_contacts').select();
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
  }

  Future<Map<String, dynamic>> create(Map<String, dynamic> values) async {
    try {
      final res = await client
          .from('emergency_contacts')
          .insert(values)
          .select()
          .single();
      return Map<String, dynamic>.from(res);
    } catch (_) {
      // Handle remote schema where newer columns may not yet be migrated on emergency_contacts
      final strippedNew = Map<String, dynamic>.from(values)
        ..remove('phone_normalized')
        ..remove('linked_caretaker_user_id')
        ..remove('patient_relation_label');
      try {
        final res = await client
            .from('emergency_contacts')
            .insert(strippedNew)
            .select()
            .single();
        return Map<String, dynamic>.from(res);
      } catch (_) {
        final stripped = Map<String, dynamic>.from(strippedNew)
          ..remove('notify_on_missed_dose');
        try {
          final res = await client
              .from('emergency_contacts')
              .insert(stripped)
              .select()
              .single();
          return Map<String, dynamic>.from(res);
        } catch (_) {
          final res = await client
              .from('careflow_emergency_contacts')
              .insert(strippedNew)
              .select()
              .single();
          return Map<String, dynamic>.from(res);
        }
      }
    }
  }

  Future<void> update(String id, Map<String, dynamic> updates) async {
    try {
      await client.from('emergency_contacts').update(updates).eq('id', id);
    } catch (_) {
      final stripped = Map<String, dynamic>.from(updates)
        ..remove('notify_on_missed_dose')
        ..remove('caretaker_email')
        ..remove('phone_normalized')
        ..remove('linked_caretaker_user_id')
        ..remove('patient_relation_label');
      if (stripped.isNotEmpty) {
        try {
          await client.from('emergency_contacts').update(stripped).eq('id', id);
        } catch (_) {
          await client
              .from('careflow_emergency_contacts')
              .update(updates)
              .eq('id', id);
        }
      }
    }
  }

  Future<void> delete(String id) async {
    try {
      await client.from('emergency_contacts').delete().eq('id', id);
    } catch (_) {
      await client.from('careflow_emergency_contacts').delete().eq('id', id);
    }
  }
}
