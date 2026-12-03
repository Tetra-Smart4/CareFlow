import 'package:flutter/material.dart';
import 'package:careflow/services/queue_service.dart';

class ClinicQueueScreen extends StatefulWidget {
  const ClinicQueueScreen({super.key});

  @override
  State<ClinicQueueScreen> createState() => _ClinicQueueScreenState();
}

class _ClinicQueueScreenState extends State<ClinicQueueScreen> {
  final QueueService _service = QueueService();
  bool _loading = true;
  List<Map<String, dynamic>> _queue = [];

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    setState(() => _loading = true);
    final data = await _service.load();
    if (mounted) {
      setState(() {
        _queue = data;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _queue.where((e) => e['status'] == 'IN_CONSULTATION' || e['status'] == 'CALLED').toList();
    final waiting = _queue.where((e) => e['status'] == 'WAITING').toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Live Clinic Queue'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _fetch),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _queue.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: const [
                        Icon(Icons.queue_outlined, size: 56, color: Colors.grey),
                        SizedBox(height: 16),
                        Text(
                          'Clinic Queue is Empty',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                        SizedBox(height: 8),
                        Text(
                          'No patients are currently queued in the clinic.',
                          style: TextStyle(color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (active.isNotEmpty) ...[
                      const Text(
                        'Currently In Consultation',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                      const SizedBox(height: 8),
                      ...active.map((x) => Card(
                            color: Colors.green.shade50,
                            child: ListTile(
                              leading: CircleAvatar(
                                child: Text('#${x['token_no'] ?? '--'}'),
                              ),
                              title: Text(
                                x['patient_name'] ?? 'Patient #${x['token_no']}',
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                              subtitle: Text(
                                'Doctor: ${x['doctor_name'] ?? 'General'} • Status: ${x['status']}',
                              ),
                              trailing: const Chip(label: Text('ACTIVE')),
                            ),
                          )),
                      const SizedBox(height: 16),
                    ],
                    const Text(
                      'Waiting Queue',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                    const SizedBox(height: 8),
                    if (waiting.isEmpty)
                      const Card(
                        child: Padding(
                          padding: EdgeInsets.all(16),
                          child: Center(child: Text('No patients waiting.')),
                        ),
                      )
                    else
                      ...waiting.map((x) => Card(
                            child: ListTile(
                              leading: CircleAvatar(
                                child: Text('#${x['token_no'] ?? '--'}'),
                              ),
                              title: Text(
                                x['patient_name'] ?? 'Patient #${x['token_no']}',
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                              subtitle: Text(
                                'Doctor: ${x['doctor_name'] ?? 'General'}',
                              ),
                              trailing: Chip(
                                label: Text(
                                  (x['status'] ?? 'WAITING').toString().toUpperCase(),
                                  style: const TextStyle(fontSize: 10),
                                ),
                              ),
                            ),
                          )),
                  ],
                ),
    );
  }
}
