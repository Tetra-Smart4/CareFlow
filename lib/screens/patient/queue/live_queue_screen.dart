import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:careflow/services/notification_service.dart';
import 'package:careflow/services/queue_service.dart';
import 'package:careflow/services/realtime_service.dart';

class LiveQueueScreen extends StatefulWidget {
  const LiveQueueScreen({super.key});

  @override
  State<LiveQueueScreen> createState() => _LiveQueueScreenState();
}

class _LiveQueueScreenState extends State<LiveQueueScreen> {
  final QueueService _queueService = QueueService();
  final RealtimeService _realtimeService = RealtimeService();
  StreamSubscription? _queueSub;
  StreamSubscription<Map<String, dynamic>>? _fcmQueueSub;

  bool _loading = true;
  Map<String, dynamic>? _myQueueEntry;
  int _patientsAhead = 0;
  List<Map<String, dynamic>> _queueList = [];

  @override
  void initState() {
    super.initState();
    _fetchQueue();
    _fcmQueueSub = NotificationService.instance.onQueueRefresh.listen((_) {
      if (mounted) _fetchQueue();
    });
  }

  Future<void> _fetchQueue() async {
    setState(() => _loading = true);
    final user = Supabase.instance.client.auth.currentUser;
    if (user != null) {
      try {
        final allEntries = await _queueService.load();
        final myEntry = allEntries.cast<Map<String, dynamic>?>().firstWhere(
              (e) =>
                  e?['patient_id'] == user.id &&
                  e?['status'] != 'COMPLETED' &&
                  e?['status'] != 'CANCELLED',
              orElse: () => null,
            );

        if (myEntry != null) {
          final myToken = int.tryParse(myEntry['token_no']?.toString() ?? '0') ?? 0;
          final ahead = allEntries.where((e) {
            final t = int.tryParse(e['token_no']?.toString() ?? '0') ?? 0;
            return e['status'] == 'WAITING' && t < myToken;
          }).length;

          if (mounted) {
            setState(() {
              _myQueueEntry = myEntry;
              _patientsAhead = ahead;
              _queueList = allEntries;
            });
          }

          final doctorId = myEntry['doctor_id']?.toString();
          if (doctorId != null && _queueSub == null) {
            _queueSub = _realtimeService.watchQueue(doctorId).listen((rows) {
              if (mounted) {
                final updatedMy = rows.cast<Map<String, dynamic>?>().firstWhere(
                      (e) =>
                          e?['patient_id'] == user.id &&
                          e?['status'] != 'COMPLETED' &&
                          e?['status'] != 'CANCELLED',
                      orElse: () => null,
                    );
                if (updatedMy != null) {
                  final t = int.tryParse(updatedMy['token_no']?.toString() ?? '0') ?? 0;
                  final a = rows.where((e) {
                    final ot = int.tryParse(e['token_no']?.toString() ?? '0') ?? 0;
                    return e['status'] == 'WAITING' && ot < t;
                  }).length;
                  setState(() {
                    _myQueueEntry = updatedMy;
                    _patientsAhead = a;
                    _queueList = rows;
                  });
                }
              }
            });
          }
        } else {
          if (mounted) {
            setState(() {
              _myQueueEntry = null;
              _queueList = [];
            });
          }
        }
      } catch (_) {}
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  void dispose() {
    _queueSub?.cancel();
    _fcmQueueSub?.cancel();
    _realtimeService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Live Queue Status'),
        actions: [
          IconButton(
            onPressed: _fetchQueue,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _myQueueEntry == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          Icons.queue_outlined,
                          size: 64,
                          color: Colors.grey,
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Not in Live Queue',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'You are not currently checked in to a clinic queue. Check in to your appointment to view your live token position.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.grey),
                        ),
                        const SizedBox(height: 20),
                        ElevatedButton.icon(
                          onPressed: () => Navigator.pushNamed(
                            context,
                            '/patient/queue/checkin',
                          ),
                          icon: const Icon(Icons.how_to_reg),
                          label: const Text('Go to Check-in'),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Card(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          children: [
                            Text(
                              _myQueueEntry!['doctor_name'] ?? 'Doctor Consultation',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Chip(
                              label: Text(
                                (_myQueueEntry!['status'] ?? 'WAITING')
                                    .toString()
                                    .toUpperCase(),
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                            ),
                            const SizedBox(height: 16),
                            const Text(
                              'Your Token Number',
                              style: TextStyle(color: Colors.grey),
                            ),
                            Text(
                              '#${_myQueueEntry!['token_no'] ?? '--'}',
                              style: const TextStyle(
                                fontSize: 48,
                                fontWeight: FontWeight.w900,
                                color: Colors.blue,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _patientsAhead == 0
                                  ? (_myQueueEntry!['status'] == 'CALLED'
                                      ? 'You are being called! Proceed to consultation room.'
                                      : 'You are next in line!')
                                  : '$_patientsAhead patient${_patientsAhead > 1 ? 's' : ''} ahead of you',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: _patientsAhead == 0 ? Colors.green : Colors.black87,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      'Live Clinic Queue',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 10),
                    if (_queueList.isEmpty)
                      const Card(
                        child: Padding(
                          padding: EdgeInsets.all(16),
                          child: Center(child: Text('No other patients waiting.')),
                        ),
                      )
                    else
                      ..._queueList.map((entry) {
                        final isMe = entry['id'] == _myQueueEntry!['id'];
                        final token = entry['token_no'] ?? '--';
                        final status = entry['status'] ?? 'WAITING';
                        return Card(
                          color: isMe ? Colors.blue.shade50 : null,
                          child: ListTile(
                            leading: CircleAvatar(
                              backgroundColor: isMe ? Colors.blue : Colors.grey.shade200,
                              child: Text(
                                '#$token',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: isMe ? Colors.white : Colors.black87,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            title: Text(
                              isMe ? 'You (#$token)' : 'Patient #$token',
                              style: TextStyle(
                                fontWeight: isMe ? FontWeight.bold : FontWeight.normal,
                              ),
                            ),
                            trailing: Chip(
                              label: Text(
                                status.toString().toUpperCase(),
                                style: const TextStyle(fontSize: 10),
                              ),
                            ),
                          ),
                        );
                      }),
                  ],
                ),
    );
  }
}
