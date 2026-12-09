import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/app_colors.dart';
import '../../../repositories/medication_adherence_repository.dart';
import '../../../repositories/medication_repository.dart';

class MedicationHistoryScreen extends StatefulWidget {
  final bool? initialLoadingForTesting;
  final List<Map<String, dynamic>>? initialHistoryForTesting;

  const MedicationHistoryScreen({
    super.key,
    this.initialLoadingForTesting,
    this.initialHistoryForTesting,
  });

  @override
  State<MedicationHistoryScreen> createState() =>
      _MedicationHistoryScreenState();
}

class _MedicationHistoryScreenState extends State<MedicationHistoryScreen> {
  final MedicationRepository _repo = MedicationRepository();
  final MedicationAdherenceRepository _adherenceRepo =
      MedicationAdherenceRepository();
  bool _loading = true;
  List<Map<String, dynamic>> _history = [];

  @override
  void initState() {
    super.initState();
    if (widget.initialLoadingForTesting != null) {
      _loading = widget.initialLoadingForTesting!;
    }
    if (widget.initialHistoryForTesting != null) {
      _history = List<Map<String, dynamic>>.from(
        widget.initialHistoryForTesting!,
      );
    }
    if (widget.initialLoadingForTesting == null &&
        widget.initialHistoryForTesting == null) {
      _fetch();
    }
  }

  Future<void> _fetch() async {
    if (mounted) setState(() => _loading = true);
    User? user;
    try {
      user = Supabase.instance.client.auth.currentUser;
    } catch (_) {
      user = null;
    }

    if (user != null) {
      final results = await Future.wait<List<Map<String, dynamic>>>([
        _adherenceRepo.getDoseLogs(user.id),
        _repo.loadAdherence(user.id),
      ]);
      final doseLogs = results[0];
      final adherence = results[1];
      final fallbackDoses = adherence.isEmpty && doseLogs.isEmpty
          ? await _repo.listScheduledDoses(patientId: user.id)
          : const <Map<String, dynamic>>[];

      final seenKeys = <String>{};
      final merged = <Map<String, dynamic>>[];

      void addUnique(Map<String, dynamic> item) {
        final keyId =
            (item['adherence_id'] ?? item['dose_id'] ?? item['id'] ?? '')
                .toString();
        final med = (item['medicine_name'] ?? item['name'] ?? '').toString();
        final time =
            (item['scheduled_time'] ?? item['date'] ?? item['created_at'] ?? '')
                .toString();
        final compositeKey = keyId.isNotEmpty
            ? 'id:$keyId'
            : 'med:${med.toLowerCase()}|$time';
        if (seenKeys.add(compositeKey)) {
          merged.add(item);
        }
      }

      for (final log in doseLogs) {
        addUnique(log);
      }
      for (final a in adherence) {
        addUnique(a);
      }
      for (final d in fallbackDoses) {
        addUnique(d);
      }

      merged.sort((a, b) {
        final tB = (b['scheduled_time'] ?? b['date'] ?? b['created_at'] ?? '')
            .toString();
        final tA = (a['scheduled_time'] ?? a['date'] ?? a['created_at'] ?? '')
            .toString();
        return tB.compareTo(tA);
      });

      if (mounted) setState(() => _history = merged);
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Medication History'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _fetch,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _history.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 60,
                          height: 60,
                          decoration: const BoxDecoration(
                            color: AppColors.lightBlue,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.medication_outlined,
                            size: 30,
                            color: AppColors.primaryBlue,
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'No Medication History Yet',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Recorded doses and adherence logs will appear here as you take or log your medicines.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _history.length,
                  itemBuilder: (context, index) {
                    final item = _history[index];
                    final medName = item['medicine_name'] ?? item['name'] ?? 'Prescribed Medicine';
                    final date = item['date'] ?? item['scheduled_time'] ?? item['created_at'] ?? '';
                    final status = (item['status'] ?? 'taken').toString().toLowerCase();
                    final isTaken = status == 'taken';
                    final isMissed = status == 'missed' ||
                        status == 'skipped' ||
                        status == 'not_taken' ||
                        status == 'unconfirmed';

                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: ListTile(
                        leading: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: isTaken
                                ? const Color(0xFFF0FDF4)
                                : isMissed
                                    ? const Color(0xFFFEF2F2)
                                    : AppColors.lightBlue,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            isTaken
                                ? Icons.check_circle_outline
                                : isMissed
                                    ? Icons.cancel_outlined
                                    : Icons.access_time_rounded,
                            color: isTaken
                                ? AppColors.primaryGreen
                                : isMissed
                                    ? AppColors.error
                                    : AppColors.primaryBlue,
                            size: 22,
                          ),
                        ),
                        title: Text(
                          medName,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                          ),
                        ),
                        subtitle: Text(
                          date.toString().replaceAll('T', ' ').substring(0, date.toString().length >= 16 ? 16 : null),
                          style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                        ),
                        trailing: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: isTaken
                                ? const Color(0xFFDCFCE7)
                                : isMissed
                                    ? const Color(0xFFFEE2E2)
                                    : const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            status.toUpperCase(),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: isTaken
                                  ? const Color(0xFF166534)
                                  : isMissed
                                      ? const Color(0xFF991B1B)
                                      : const Color(0xFF92400E),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
