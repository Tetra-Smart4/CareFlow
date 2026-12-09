import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:careflow/services/queue_service.dart';
import 'package:careflow/services/realtime_service.dart';

class DoctorQueueScreen extends StatefulWidget {
  const DoctorQueueScreen({super.key});

  @override
  State<DoctorQueueScreen> createState() => _DoctorQueueScreenState();
}

class _DoctorQueueScreenState extends State<DoctorQueueScreen> {
  final QueueService _queueService = QueueService();
  final RealtimeService _realtimeService = RealtimeService();
  StreamSubscription? _queueSub;

  bool _loading = true;
  bool _actionLoading = false;
  Map<String, dynamic>? _currentPatient;
  List<Map<String, dynamic>> _waitingQueue = [];
  String? _doctorId;

  @override
  void initState() {
    super.initState();
    _fetchDoctorQueue();
  }

  Future<void> _fetchDoctorQueue() async {
    setState(() => _loading = true);
    User? user;
    try {
      user = Supabase.instance.client.auth.currentUser;
    } catch (_) {}
    if (user != null) {
      _doctorId = user.id;
      await _loadData(user.id);

      try {
        _queueSub ??= _realtimeService.watchQueue(user.id).listen((_) {
          if (mounted) _loadData(user!.id);
        });
      } catch (_) {}
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadData(String doctorId) async {
    try {
      final all = await _queueService.load(doctorId: doctorId);
      final active = all.cast<Map<String, dynamic>?>().firstWhere(
            (e) =>
                e?['status'] == 'CALLED' || e?['status'] == 'IN_CONSULTATION',
            orElse: () => null,
          );
      final waiting = all.where((e) => e['status'] == 'WAITING').toList();

      if (mounted) {
        setState(() {
          _currentPatient = active;
          _waitingQueue = waiting;
        });
      }
    } catch (_) {}
  }

  Future<void> _callNext() async {
    if (_doctorId == null) return;
    setState(() => _actionLoading = true);
    try {
      final next = await _queueService.callNextPatient(_doctorId!);
      if (!mounted) return;
      if (next == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No waiting patients in queue.')),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Called patient #${next['token_no'] ?? ''}')),
        );
      }
      await _loadData(_doctorId!);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error calling next patient: $e')),
      );
    } finally {
      if (mounted) setState(() => _actionLoading = false);
    }
  }

  Future<void> _updateStatus(String queueId, String status) async {
    setState(() => _actionLoading = true);
    try {
      await _queueService.updateStatus(queueId, status);
      if (_doctorId != null) await _loadData(_doctorId!);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e')),
      );
    } finally {
      if (mounted) setState(() => _actionLoading = false);
    }
  }

  @override
  void dispose() {
    _queueSub?.cancel();
    _realtimeService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Patient Queue'),
        actions: [
          IconButton(
            onPressed: () {
              if (_doctorId != null) _loadData(_doctorId!);
            },
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // Active Consultation Header
                if (_currentPatient != null)
                  Card(
                    color: Colors.green.shade50,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(color: Colors.green.shade200),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                _currentPatient!['status'] == 'IN_CONSULTATION'
                                    ? 'NOW CONSULTING'
                                    : 'PATIENT CALLED',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Colors.green,
                                  fontSize: 12,
                                ),
                              ),
                              Chip(
                                label: Text(
                                  'Token #${_currentPatient!['token_no'] ?? '--'}',
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _currentPatient!['patient_name'] ?? 'Patient Consultation',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              if (_currentPatient!['status'] == 'CALLED')
                                Expanded(
                                  child: ElevatedButton(
                                    onPressed: _actionLoading
                                        ? null
                                        : () => _updateStatus(
                                              _currentPatient!['id'].toString(),
                                              'IN_CONSULTATION',
                                            ),
                                    child: const Text('Start Consultation'),
                                  ),
                                ),
                              if (_currentPatient!['status'] == 'IN_CONSULTATION') ...[
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: () => Navigator.pushNamed(
                                      context,
                                      '/doctor/consultation',
                                      arguments: _currentPatient,
                                    ),
                                    child: const Text('Open Consult Flow'),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: FilledButton(
                                    onPressed: _actionLoading
                                        ? null
                                        : () => _updateStatus(
                                              _currentPatient!['id'].toString(),
                                              'COMPLETED',
                                            ),
                                    child: const Text('Complete'),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  Card(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        children: [
                          const Icon(Icons.meeting_room_outlined, size: 48, color: Colors.grey),
                          const SizedBox(height: 8),
                          const Text(
                            'No Patient Currently In Room',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Call the next patient to begin consultation.',
                            style: TextStyle(color: Colors.grey, fontSize: 12),
                          ),
                          const SizedBox(height: 16),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed: _actionLoading ? null : _callNext,
                              icon: const Icon(Icons.campaign),
                              label: Text(_actionLoading ? 'Calling...' : 'Call Next Patient'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Waiting Queue',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    Chip(
                      label: Text(
                        '${_waitingQueue.length} Waiting',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                if (_waitingQueue.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(
                        child: Text(
                          'Queue is currently clear. No patients waiting.',
                          style: TextStyle(color: Colors.grey),
                        ),
                      ),
                    ),
                  )
                else
                  ..._waitingQueue.map((item) {
                    final token = item['token_no'] ?? '--';
                    final name = item['patient_name'] ?? 'Patient #$token';
                    final time = item['appointment_time'] ?? item['created_at'] ?? '';
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        onTap: () => Navigator.pushNamed(
                          context,
                          '/doctor/patients/detail',
                          arguments: item,
                        ),
                        leading: CircleAvatar(
                          child: Text(
                            '#$token',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                          ),
                        ),
                        title: Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: Text('Status: WAITING${time.isNotEmpty ? ' • $time' : ''}'),
                        trailing: OutlinedButton(
                          onPressed: _actionLoading
                              ? null
                              : () => _updateStatus(item['id'].toString(), 'CALLED'),
                          child: const Text('Call'),
                        ),
                      ),
                    );
                  }),
              ],
            ),
      bottomNavigationBar: Padding(
        padding: const EdgeInsets.all(16),
        child: ElevatedButton.icon(
          onPressed: _actionLoading ? null : _callNext,
          icon: const Icon(Icons.campaign),
          label: const Text('Call Next Patient'),
          style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        ),
      ),
    );
  }
}
