import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:careflow/repositories/medication_repository.dart';

class MedicationReminderScreen extends StatefulWidget {
  const MedicationReminderScreen({super.key});

  @override
  State<MedicationReminderScreen> createState() =>
      _MedicationReminderScreenState();
}

class _MedicationReminderScreenState extends State<MedicationReminderScreen> {
  final MedicationRepository _repo = MedicationRepository();
  bool _loading = true;
  Map<String, dynamic>? _dose;
  bool _actionDone = false;

  @override
  void initState() {
    super.initState();
    _fetchDose();
  }

  Future<void> _fetchDose() async {
    setState(() => _loading = true);
    final user = Supabase.instance.client.auth.currentUser;
    if (user != null) {
      final doses = await _repo.listScheduledDoses(
        patientId: user.id,
        status: 'pending',
      );
      if (doses.isNotEmpty && mounted) {
        setState(() => _dose = doses.first);
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _markStatus(String status) async {
    if (_dose == null) return;
    final id = _dose!['id'].toString();
    await _repo.updateDoseStatus(id, status);
    if (!mounted) return;
    setState(() => _actionDone = true);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Medication marked as ${status.toUpperCase()}.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Medication Reminder')),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF0C5AA6), Color(0xFF1A80D8)],
          ),
        ),
        child: Center(
          child: _loading
              ? const CircularProgressIndicator(color: Colors.white)
              : Card(
                  margin: const EdgeInsets.all(24),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(22),
                    child: _dose == null
                        ? Column(
                            mainAxisSize: MainAxisSize.min,
                            children: const [
                              Icon(
                                Icons.check_circle_outline,
                                size: 56,
                                color: Colors.green,
                              ),
                              SizedBox(height: 16),
                              Text(
                                'All Doses Confirmed',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              SizedBox(height: 8),
                              Text(
                                'You have no pending scheduled medication reminders at this time.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Colors.grey),
                              ),
                            ],
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _dose!['scheduled_time']?.toString().split('T').last.substring(0, 5) ?? '08:00',
                                style: const TextStyle(
                                  fontSize: 48,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              Text(
                                _dose!['scheduled_time']?.toString().split('T').first ?? 'Scheduled Dose',
                                style: const TextStyle(color: Colors.grey),
                              ),
                              const SizedBox(height: 20),
                              ListTile(
                                leading: const CircleAvatar(
                                  child: Icon(Icons.medication),
                                ),
                                title: Text(
                                  _dose!['medicine_name'] ?? 'Prescribed Medicine',
                                  style: const TextStyle(fontWeight: FontWeight.w800),
                                ),
                                subtitle: Text(
                                  'Dosage: ${_dose!['dosage'] ?? 'As prescribed'}\n${_dose!['instructions'] ?? 'Take with water after meals.'}',
                                ),
                              ),
                              const SizedBox(height: 16),
                              if (_actionDone)
                                const Text(
                                  'Recorded successfully!',
                                  style: TextStyle(
                                    color: Colors.green,
                                    fontWeight: FontWeight.bold,
                                  ),
                                )
                              else
                                Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton(
                                        onPressed: () => _markStatus('missed'),
                                        child: const Text('Skip'),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: ElevatedButton(
                                        onPressed: () => _markStatus('taken'),
                                        child: const Text('Taken'),
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                  ),
                ),
        ),
      ),
    );
  }
}
