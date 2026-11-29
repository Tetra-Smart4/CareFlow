import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/config/supabase_config.dart';

class RealtimeService {
  RealtimeChannel? _queueChannel;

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

  Future<void> dispose() async {
    if (_queueChannel != null) {
      await Supabase.instance.client.removeChannel(_queueChannel!);
    }
  }
}
