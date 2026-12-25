import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/local/careflow_local_db.dart';
import '../../../models/medication_reminder.dart';
import '../../../repositories/medication_adherence_repository.dart';
import '../../../repositories/medication_repository.dart';
import '../../../services/offline_sync_service.dart';

class MedicationHistoryScreen extends StatefulWidget {
  final bool? initialLoadingForTesting;
  final List<Map<String, dynamic>>? initialHistoryForTesting;

  const MedicationHistoryScreen({
    super.key,
    this.initialLoadingForTesting,
    this.initialHistoryForTesting,
  });

  /// Filters raw dose history rows to taken-only entries sorted newest-first
  /// (excludes future `pending`, `scheduled`, and `cancelled` rows).
  static List<Map<String, dynamic>> filterTakenHistory(
    List<Map<String, dynamic>> raw,
  ) {
    final filtered = raw.where((item) {
      final status = (item['status'] ?? '').toString().trim().toLowerCase();
      return status == 'taken';
    }).toList();

    filtered.sort((a, b) {
      final rawB = (b['taken_at'] ??
              b['scheduled_at'] ??
              b['scheduled_time'] ??
              b['date'] ??
              b['created_at'] ??
              '')
          .toString();
      final rawA = (a['taken_at'] ??
              a['scheduled_at'] ??
              a['scheduled_time'] ??
              a['date'] ??
              a['created_at'] ??
              '')
          .toString();
      return rawB.compareTo(rawA);
    });
    return filtered;
  }

  /// Formats a UTC/ISO timestamp into IST date (`22 Dec 2026`) and 12h time (`07:30 PM`).
  static ({String dateLabel, String timeLabel}) formatIstDateAndTime(
    String? raw,
  ) {
    final text = (raw ?? '').trim();
    if (text.isEmpty) return (dateLabel: '—', timeLabel: '—');
    final parsed = DateTime.tryParse(text);
    if (parsed == null) return (dateLabel: text, timeLabel: '—');
    return (
      dateLabel: MedicationReminder.formatIstDate(parsed),
      timeLabel: MedicationReminder.formatIstTime12h(parsed, padHour: true),
    );
  }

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
      _history = MedicationHistoryScreen.filterTakenHistory(
        List<Map<String, dynamic>>.from(widget.initialHistoryForTesting!),
      );
    }
    if (widget.initialLoadingForTesting == null &&
        widget.initialHistoryForTesting == null) {
      _fetch();
    }
  }

  Future<void> _fetch() async {
    User? user;
    try {
      user = Supabase.instance.client.auth.currentUser;
    } catch (_) {
      user = null;
    }
    if (user == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    // 1. Stale-while-revalidate: render cached Drift dose logs immediately.
    try {
      final db = await CareFlowLocalDb.getInstance();
      final cached = await db.getDoseLogs(user.id, limit: 200);
      if (cached.isNotEmpty && mounted) {
        setState(() {
          _history = MedicationHistoryScreen.filterTakenHistory(cached);
          _loading = false;
        });
      }
    } catch (_) {}

    if (_history.isEmpty && mounted) {
      setState(() => _loading = true);
    }

    // 2. Pull-after-push background refresh when online.
    if (OfflineSyncService.instance.isOnline.value) {
      try {
        await OfflineSyncService.instance.drainOutbox(
          userId: user.id,
          entityType: 'medication_dose_logs',
        );
        final results = await Future.wait<List<Map<String, dynamic>>>([
          _adherenceRepo
              .getDoseLogs(user.id)
              .timeout(OfflineSyncService.networkTimeout),
          _repo
              .loadAdherence(user.id)
              .timeout(OfflineSyncService.networkTimeout),
        ]);
        final doseLogs = results[0];
        final adherence = results[1];
        final fallbackDoses = adherence.isEmpty && doseLogs.isEmpty
            ? await _repo
                .listScheduledDoses(patientId: user.id)
                .timeout(OfflineSyncService.networkTimeout)
            : const <Map<String, dynamic>>[];

        final seenKeys = <String>{};
        final merged = <Map<String, dynamic>>[];

        void addUnique(Map<String, dynamic> item) {
          final keyId =
              (item['adherence_id'] ?? item['dose_id'] ?? item['id'] ?? '')
                  .toString();
          final med = (item['medicine_name'] ?? item['name'] ?? '').toString();
          final time = (item['scheduled_at'] ??
                  item['scheduled_time'] ??
                  item['date'] ??
                  item['created_at'] ??
                  '')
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

        if (merged.isNotEmpty) {
          try {
            final db = await CareFlowLocalDb.getInstance();
            await db.upsertDoseLogs(user.id, merged);
          } catch (_) {}
          if (mounted) {
            setState(
              () => _history = MedicationHistoryScreen.filterTakenHistory(merged),
            );
          }
        }
      } catch (_) {}
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        leading: IconButton(
          key: const Key('med_history_back_btn'),
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
          onPressed: () => Navigator.maybePop(context),
        ),
        title: const Text('Past Medicine History'),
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
                          'No Taken Doses Logged Yet',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Only doses you mark as Taken appear here with their scheduled and actual IST times.',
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
                    final medName = (item['medicine_name'] ??
                            item['name'] ??
                            'Prescribed Medicine')
                        .toString();
                    final dosage = (item['dosage'] ?? '').toString().trim();
                    final foodTiming = (item['meal_instruction'] ??
                            item['notes'] ??
                            item['instructions'] ??
                            '')
                        .toString()
                        .trim();

                    final schedRaw = (item['scheduled_at'] ??
                            item['scheduled_time'] ??
                            item['date'] ??
                            item['created_at'])
                        ?.toString();
                    final takenRaw =
                        (item['taken_at'] ?? item['reported_at'])?.toString();
                    final schedFmt =
                        MedicationHistoryScreen.formatIstDateAndTime(schedRaw);
                    final takenFmt =
                        MedicationHistoryScreen.formatIstDateAndTime(takenRaw);
                    final displayDate = takenFmt.dateLabel != '—'
                        ? takenFmt.dateLabel
                        : schedFmt.dateLabel;
                    String? prevDate;
                    if (index > 0) {
                      final prev = _history[index - 1];
                      final pSched = MedicationHistoryScreen.formatIstDateAndTime(
                        (prev['scheduled_at'] ??
                                prev['scheduled_time'] ??
                                prev['date'] ??
                                prev['created_at'])
                            ?.toString(),
                      );
                      final pTaken = MedicationHistoryScreen.formatIstDateAndTime(
                        (prev['taken_at'] ?? prev['reported_at'])?.toString(),
                      );
                      prevDate = pTaken.dateLabel != '—'
                          ? pTaken.dateLabel
                          : pSched.dateLabel;
                    }
                    final showDateHeader = index == 0 || prevDate != displayDate;

                    final card = Container(
                      key: Key('history_card_${item['id'] ?? index}'),
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: const Color(0xFFF0FDF4),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.check_circle_outline,
                              color: AppColors.primaryGreen,
                              size: 22,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        dosage.isNotEmpty
                                            ? '$medName • $dosage'
                                            : medName,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 14.5,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFDCFCE7),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: const Text(
                                        'TAKEN',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF166534),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  displayDate,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 4,
                                  children: [
                                    Text(
                                      'Scheduled: ${schedFmt.timeLabel}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF1E3A8A),
                                      ),
                                    ),
                                    Text(
                                      'Taken at: ${takenFmt.timeLabel != '—' ? takenFmt.timeLabel : 'Logged'}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF166534),
                                      ),
                                    ),
                                  ],
                                ),
                                if (foodTiming.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppColors.lightGreen,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      foodTiming,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.primaryGreen,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                    if (!showDateHeader) return card;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            2,
                            index == 0 ? 0 : 8,
                            2,
                            8,
                          ),
                          child: Text(
                            displayDate,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF334155),
                            ),
                          ),
                        ),
                        card,
                      ],
                    );
                  },
                ),
    );
  }
}
