import 'package:flutter/material.dart';
import 'package:careflow/repositories/medication_adherence_repository.dart';
import 'package:careflow/repositories/medication_repository.dart';

class DoctorMedicationAdherenceScreen extends StatefulWidget {
  const DoctorMedicationAdherenceScreen({super.key});

  @override
  State<DoctorMedicationAdherenceScreen> createState() =>
      _DoctorMedicationAdherenceScreenState();
}

class _DoctorMedicationAdherenceScreenState
    extends State<DoctorMedicationAdherenceScreen> {
  final MedicationRepository _repo = MedicationRepository();
  final MedicationAdherenceRepository _adherenceRepo =
      MedicationAdherenceRepository();
  bool _loading = true;
  int _taken = 0;
  int _missed = 0;
  int _total = 0;
  String _patientName = 'Patient';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _fetch();
  }

  Future<void> _fetch() async {
    final args = ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
    final patientId = args?['patient_id']?.toString() ?? args?['id']?.toString();
    _patientName = args?['patient_name'] ?? args?['full_name'] ?? 'Patient';

    if (patientId != null) {
      final adherenceHistory =
          await _adherenceRepo.getDoseHistory(patientId, limit: 200);
      final scheduledList =
          await _repo.listScheduledDoses(patientId: patientId);

      int t = 0;
      int m = 0;
      final seenIds = <String>{};

      for (final d in adherenceHistory) {
        if (d.id.isNotEmpty) seenIds.add(d.id);
        final s = d.status.name.toLowerCase();
        if (s == 'taken') {
          t++;
        } else if (s == 'missed' ||
            s == 'nottaken' ||
            s == 'not_taken' ||
            s == 'unconfirmed') {
          m++;
        }
      }

      for (final d in scheduledList) {
        final id = d['id']?.toString() ?? '';
        if (id.isNotEmpty && seenIds.contains(id)) continue;
        final s = d['status']?.toString().toLowerCase() ?? '';
        if (s == 'taken') {
          t++;
        } else if (s == 'missed' ||
            s == 'not_taken' ||
            s == 'skipped' ||
            s == 'unconfirmed') {
          m++;
        }
      }

      if (mounted) {
        setState(() {
          _taken = t;
          _missed = m;
          _total = t + m;
        });
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final rate = _total > 0 ? (_taken / _total) : 1.0;
    final pct = (_total > 0 ? (rate * 100).round() : 100);

    return Scaffold(
      appBar: AppBar(title: const Text('Medication Adherence')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 170,
                      height: 170,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          CircularProgressIndicator(
                            value: rate,
                            strokeWidth: 14,
                            backgroundColor: Colors.grey.shade200,
                            color: rate >= 0.8 ? Colors.green : Colors.orange,
                          ),
                          Text(
                            '$pct%',
                            style: const TextStyle(
                              fontSize: 32,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      '$_patientName • Adherence Record',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _total == 0
                          ? 'No scheduled doses recorded for patient.'
                          : 'Taken $_taken • Missed $_missed • Total $_total',
                      style: const TextStyle(color: Colors.grey),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
