import 'package:flutter/material.dart';
import '../../../repositories/encounter_repository.dart';

class DoctorMedicalHistoryScreen extends StatefulWidget {
  const DoctorMedicalHistoryScreen({super.key});

  @override
  State<DoctorMedicalHistoryScreen> createState() =>
      _DoctorMedicalHistoryScreenState();
}

class _DoctorMedicalHistoryScreenState
    extends State<DoctorMedicalHistoryScreen> {
  final EncounterRepository _repo = EncounterRepository();
  bool _loading = true;
  List<Map<String, dynamic>> _history = [];

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    setState(() => _loading = true);
    final data = await _repo.list();
    if (mounted) {
      setState(() {
        _history = data;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Patient Medical History'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _fetch,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _history.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: const [
                        Icon(Icons.folder_open_outlined,
                            size: 56, color: Colors.grey),
                        SizedBox(height: 16),
                        Text(
                          'No Medical History Recorded',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        SizedBox(height: 8),
                        Text(
                          'Past consultations, vitals, and diagnostic histories will appear here.',
                          style: TextStyle(color: Colors.grey),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _history.length,
                  itemBuilder: (context, i) {
                    final h = _history[i];
                    final date = h['consultation_date'] ?? h['created_at'] ?? '';
                    final complaint = h['chief_complaint'] ?? 'Consultation';
                    final diagnosis = h['diagnosis'] ?? '';

                    return Card(
                      child: ListTile(
                        leading: const Icon(Icons.description),
                        title: Text(complaint),
                        subtitle: Text('$date ${diagnosis.isNotEmpty ? "• $diagnosis" : ""}'),
                      ),
                    );
                  },
                ),
    );
  }
}
