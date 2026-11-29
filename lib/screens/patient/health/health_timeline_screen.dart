import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../repositories/encounter_repository.dart';

class HealthTimelineScreen extends StatefulWidget {
  const HealthTimelineScreen({super.key});

  @override
  State<HealthTimelineScreen> createState() => _HealthTimelineScreenState();
}

class _HealthTimelineScreenState extends State<HealthTimelineScreen> {
  final EncounterRepository _repo = EncounterRepository();
  bool _loading = true;
  List<Map<String, dynamic>> _events = [];

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    setState(() => _loading = true);
    final user = Supabase.instance.client.auth.currentUser;
    if (user != null) {
      final data = await _repo.list(patientId: user.id);
      if (mounted) {
        setState(() {
          _events = data;
          _loading = false;
        });
      }
    } else {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Health Timeline'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _fetch,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _events.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: const [
                        Icon(Icons.timeline_outlined,
                            size: 56, color: Colors.grey),
                        SizedBox(height: 16),
                        Text(
                          'No Timeline Events',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        SizedBox(height: 8),
                        Text(
                          'Your health journey events, doctor consultations, and prescriptions will appear here.',
                          style: TextStyle(color: Colors.grey),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _events.length,
                  itemBuilder: (context, i) {
                    final e = _events[i];
                    final date = e['consultation_date'] ?? e['created_at'] ?? '';
                    final complaint = e['chief_complaint'] ?? 'Consultation';
                    final diagnosis = e['diagnosis'] ?? '';

                    return Card(
                      child: ListTile(
                        leading: const Icon(Icons.timeline),
                        title: Text(complaint),
                        subtitle: Text('$date ${diagnosis.isNotEmpty ? "• $diagnosis" : ""}'),
                      ),
                    );
                  },
                ),
    );
  }
}
