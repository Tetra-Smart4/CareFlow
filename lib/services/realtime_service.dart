import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/config/supabase_config.dart';

class RealtimeService {
  RealtimeChannel? _queueChannel;
  RealtimeChannel? _clinicCounterChannel;
  RealtimeChannel? _appointmentsChannel;

  /// Subscribes to live updates from `careflow_queue` and `careflow_appointments`
  Stream<List<Map<String, dynamic>>> watchQueue(String doctorId) async* {
    if (!SupabaseConfig.isConfigured) {
      yield const [];
      return;
    }
    final controller = StreamController<List<Map<String, dynamic>>>();
    final channel = Supabase.instance.client.channel('queue:$doctorId');
    _queueChannel = channel;

    Future<void> fetchAndPush() async {
      try {
        final rows = await Supabase.instance.client
            .from('careflow_queue')
            .select()
            .eq('doctor_id', doctorId)
            .order('token_no', ascending: true);
        if (!controller.isClosed) {
          controller.add(List<Map<String, dynamic>>.from(rows));
        }
      } catch (_) {}
    }

    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'careflow_queue',
          callback: (payload) => fetchAndPush(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'careflow_appointments',
          callback: (payload) => fetchAndPush(),
        )
        .subscribe();

    await fetchAndPush();
    yield* controller.stream;
  }

  /// Subscribes to live queue counter updates for a clinic (`careflow_queue_counters`).
  Stream<Map<String, dynamic>> watchLiveQueue({required String clinicId}) async* {
    if (!SupabaseConfig.isConfigured) {
      yield const {'now_serving': 0, 'current_token': 0};
      return;
    }
    final controller = StreamController<Map<String, dynamic>>();
    final channel = Supabase.instance.client.channel('clinic_counter:$clinicId');
    _clinicCounterChannel = channel;

    Future<void> fetchCounter() async {
      try {
        final row = await Supabase.instance.client
            .from('careflow_queue_counters')
            .select()
            .eq('clinic_id', clinicId)
            .maybeSingle();
        if (!controller.isClosed) {
          controller.add(
            row != null
                ? Map<String, dynamic>.from(row)
                : <String, dynamic>{
                    'clinic_id': clinicId,
                    'now_serving': 0,
                    'current_token': 0,
                  },
          );
        }
      } catch (_) {}
    }

    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'careflow_queue_counters',
          callback: (_) => fetchCounter(),
        )
        .subscribe();

    await fetchCounter();
    yield* controller.stream;
  }

  /// Subscribes to live appointment updates for a clinic (`careflow_appointments`).
  Stream<List<Map<String, dynamic>>> watchAppointments({
    required String clinicId,
  }) async* {
    if (!SupabaseConfig.isConfigured) {
      yield const [];
      return;
    }
    final controller = StreamController<List<Map<String, dynamic>>>();
    final channel = Supabase.instance.client.channel('clinic_appts:$clinicId');
    _appointmentsChannel = channel;

    Future<void> fetchAppointments() async {
      try {
        final rows = await Supabase.instance.client
            .from('careflow_appointments')
            .select()
            .eq('clinic_id', clinicId)
            .order('appointment_date', ascending: true)
            .order('appointment_time', ascending: true);
        if (!controller.isClosed) {
          controller.add(List<Map<String, dynamic>>.from(rows));
        }
      } catch (_) {}
    }

    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'careflow_appointments',
          callback: (_) => fetchAppointments(),
        )
        .subscribe();

    await fetchAppointments();
    yield* controller.stream;
  }

  /// Subscribes to live appointment updates for a doctor (`careflow_appointments`).
  Stream<List<Map<String, dynamic>>> watchDoctorAppointments(
    String doctorId,
  ) async* {
    if (!SupabaseConfig.isConfigured) {
      yield const [];
      return;
    }
    final controller = StreamController<List<Map<String, dynamic>>>();
    final channel = Supabase.instance.client.channel('doctor_appts:$doctorId');
    _appointmentsChannel = channel;

    Future<void> fetchAppointments() async {
      try {
        final rows = await Supabase.instance.client
            .from('careflow_appointments')
            .select()
            .eq('doctor_id', doctorId)
            .order('appointment_date', ascending: true)
            .order('appointment_time', ascending: true);
        if (!controller.isClosed) {
          controller.add(List<Map<String, dynamic>>.from(rows));
        }
      } catch (_) {}
    }

    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'careflow_appointments',
          callback: (_) => fetchAppointments(),
        )
        .subscribe();

    await fetchAppointments();
    yield* controller.stream;
  }

  Future<void> dispose() async {
    if (_queueChannel != null) {
      await Supabase.instance.client.removeChannel(_queueChannel!);
    }
    if (_clinicCounterChannel != null) {
      await Supabase.instance.client.removeChannel(_clinicCounterChannel!);
    }
    if (_appointmentsChannel != null) {
      await Supabase.instance.client.removeChannel(_appointmentsChannel!);
    }
  }
}
