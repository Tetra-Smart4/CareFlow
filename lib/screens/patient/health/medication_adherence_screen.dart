import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:careflow/repositories/medication_adherence_repository.dart';
import 'package:careflow/repositories/medication_repository.dart';

class MedicationAdherenceScreen extends StatefulWidget {
  final bool? initialLoadingForTesting;
  final RecoveryProgressSummary? initialSummaryForTesting;

  const MedicationAdherenceScreen({
    super.key,
    this.initialLoadingForTesting,
    this.initialSummaryForTesting,
  });

  @override
  State<MedicationAdherenceScreen> createState() =>
      _MedicationAdherenceScreenState();
}

class _MedicationAdherenceScreenState extends State<MedicationAdherenceScreen> {
  final MedicationRepository _repo = MedicationRepository();
  final MedicationAdherenceRepository _adherenceRepo =
      MedicationAdherenceRepository();

  bool _loading = true;
  RecoveryProgressSummary? _summary;

  @override
  void initState() {
    super.initState();
    if (widget.initialSummaryForTesting != null) {
      _summary = widget.initialSummaryForTesting;
    }
    if (widget.initialLoadingForTesting == false) {
      _loading = false;
    } else {
      _fetch();
    }
  }

  Future<void> _fetch() async {
    setState(() => _loading = true);
    User? user;
    try {
      user = Supabase.instance.client.auth.currentUser;
    } catch (_) {}

    if (user != null) {
      try {
        final adherenceHistory =
            await _adherenceRepo.getDoseHistory(user.id, limit: 200);
        final scheduledList = await _repo.listScheduledDoses(patientId: user.id);

        final combined = <Map<String, dynamic>>[
          for (final a in adherenceHistory)
            {
              'id': a.id,
              'medicine_name': a.medicineName,
              'instructions': a.instructions,
              'status': a.status.toDbString(),
              'scheduled_time': a.scheduledTime.toIso8601String(),
            },
          ...scheduledList,
        ];

        final summary = await _adherenceRepo.analyzeRecoveryProgress(
          user.id,
          doses: combined,
        );
        if (mounted) {
          setState(() => _summary = summary);
        }
      } catch (_) {}
    }

    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = _summary ??
        const RecoveryProgressSummary(
          takenCount: 0,
          missedCount: 0,
          pendingCount: 0,
          streakCount: 0,
          adherencePercent: 100,
          remainingDays: 0,
          activeMedicinesCount: 0,
          guidanceMessage: 'No doses recorded yet.',
        );
    final total = s.takenCount + s.missedCount;
    final rate = (s.adherencePercent / 100).clamp(0.0, 1.0);

    return Scaffold(
      appBar: AppBar(title: const Text('Medication Adherence')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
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
                              strokeWidth: 15,
                              backgroundColor: Colors.grey.shade200,
                              color: rate >= 0.8 ? Colors.green : Colors.orange,
                            ),
                            Text(
                              '${s.adherencePercent}%',
                              style: const TextStyle(
                                fontSize: 34,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'AI Recovery & Adherence Progress',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        s.guidanceMessage,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 13.5,
                          color: Colors.black87,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        total == 0
                            ? 'No doses recorded yet'
                            : 'Taken ${s.takenCount}   •   Missed ${s.missedCount}   •   Total $total',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}
