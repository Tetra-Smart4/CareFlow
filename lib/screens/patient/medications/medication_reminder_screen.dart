import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/app_colors.dart';
import '../../../repositories/emergency_repository.dart';
import '../../../repositories/medication_adherence_repository.dart';
import '../../../repositories/medication_repository.dart';
import '../../../services/medication_reminder_service.dart';

class MedicationReminderScreen extends StatefulWidget {
  final bool? initialLoadingForTesting;
  final List<Map<String, dynamic>>? initialDosesForTesting;
  final List<Map<String, dynamic>>? initialPrescriptionsForTesting;
  final Map<String, dynamic>? initialEmergencyContactForTesting;
  final RecoveryProgressSummary? initialRecoverySummaryForTesting;
  final Duration undoGraceDuration;
  final Future<Map<String, dynamic>> Function(
    Map<String, dynamic> dose,
    String status,
  )? onCommitDoseForTesting;

  const MedicationReminderScreen({
    super.key,
    this.initialLoadingForTesting,
    this.initialDosesForTesting,
    this.initialPrescriptionsForTesting,
    this.initialEmergencyContactForTesting,
    this.initialRecoverySummaryForTesting,
    this.undoGraceDuration = const Duration(seconds: 5),
    this.onCommitDoseForTesting,
  });

  @override
  State<MedicationReminderScreen> createState() =>
      _MedicationReminderScreenState();
}

class _MedicationReminderScreenState extends State<MedicationReminderScreen> {
  final MedicationRepository _repo = MedicationRepository();
  final MedicationAdherenceRepository _adherenceRepo =
      MedicationAdherenceRepository();
  final MedicationReminderService _reminderService = MedicationReminderService();
  final EmergencyRepository _emergencyRepo = EmergencyRepository();

  bool _loading = true;
  List<Map<String, dynamic>> _doses = [];
  List<Map<String, dynamic>> _prescriptions = [];
  Map<String, dynamic>? _emergencyContact;
  RecoveryProgressSummary? _recoverySummary;
  String _patientName = 'Patient';

  // In-app alert banner state
  String? _bannerMessage;
  String? _bannerType; // 'success' | 'escalation' | 'warning'

  // 5-second Undo Safeguard state
  Timer? _undoTimer;
  Timer? _countdownTicker;
  String? _pendingDoseId;
  String? _pendingActionStatus; // 'taken' | 'missed'
  Map<String, dynamic>? _pendingDoseMap;
  int _pendingSecondsLeft = 0;

  final Set<String> _autoEscalatedOverdueIds = {};

  @override
  void initState() {
    super.initState();
    if (widget.initialDosesForTesting != null) {
      _doses = List<Map<String, dynamic>>.from(widget.initialDosesForTesting!);
    }
    if (widget.initialPrescriptionsForTesting != null) {
      _prescriptions = List<Map<String, dynamic>>.from(
        widget.initialPrescriptionsForTesting!,
      );
    }
    if (widget.initialEmergencyContactForTesting != null) {
      _emergencyContact = Map<String, dynamic>.from(
        widget.initialEmergencyContactForTesting!,
      );
    }
    _recoverySummary = widget.initialRecoverySummaryForTesting ??
        (_doses.isNotEmpty || _prescriptions.isNotEmpty
            ? MedicationAdherenceRepository.computeRecoverySummary(
                doses: _doses,
                prescriptions: _prescriptions,
              )
            : null);

    if (widget.initialLoadingForTesting == false) {
      _loading = false;
    } else {
      _fetchDoses();
    }
  }

  @override
  void dispose() {
    _undoTimer?.cancel();
    _countdownTicker?.cancel();
    super.dispose();
  }

  Future<void> _fetchDoses() async {
    setState(() => _loading = true);
    User? user;
    try {
      user = Supabase.instance.client.auth.currentUser;
    } catch (_) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    if (user == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    try {
      final client = Supabase.instance.client;
      try {
        final prof = await client
            .from('profiles')
            .select('full_name')
            .eq('id', user.id)
            .maybeSingle();
        final full = (prof?['full_name'] ?? '').toString().trim();
        if (full.isNotEmpty) _patientName = full;
      } catch (_) {}

      final adherenceModels = await _adherenceRepo.getTodayDoses(user.id);
      final adherenceHistory = adherenceModels.isNotEmpty
          ? adherenceModels
          : await _adherenceRepo.getDoseHistory(user.id, limit: 30);
      final scheduled = await _repo.listScheduledDoses(patientId: user.id);
      final doseLogs = await _adherenceRepo.getDoseLogs(user.id, limit: 50);

      List<Map<String, dynamic>> prescriptions = [];
      try {
        final rawRx = await client
            .from('careflow_prescriptions')
            .select()
            .eq('patient_id', user.id)
            .order('created_at', ascending: false);
        prescriptions = List<Map<String, dynamic>>.from(rawRx);
      } catch (_) {}

      final contacts = await _emergencyRepo.list(patientId: user.id);
      final primaryContact = contacts.isNotEmpty ? contacts.first : null;

      final logByAdhId = <String, Map<String, dynamic>>{};
      for (final log in doseLogs) {
        final aid = log['adherence_id']?.toString() ?? '';
        if (aid.isNotEmpty) logByAdhId[aid] = log;
      }

      final merged = <Map<String, dynamic>>[];
      final seenIds = <String>{};

      for (final a in adherenceHistory) {
        if (a.id.isNotEmpty) seenIds.add(a.id);
        final linkedLog = logByAdhId[a.id];
        final resolvedStatus = linkedLog?['status']?.toString() ??
            (a.status.name == 'notTaken' ? 'not_taken' : a.status.name);
        merged.add({
          'id': a.id,
          'patient_id': a.patientId,
          'prescription_id': a.prescriptionId,
          'medicine_name': a.medicineName,
          'dosage': a.dosage ?? 'As prescribed',
          'instructions': a.instructions ?? 'Take with water after meals.',
          'scheduled_time': a.scheduledTime.toIso8601String(),
          'status': resolvedStatus,
          '_source': 'adherence',
        });
      }

      for (final s in scheduled) {
        final sid = s['id']?.toString() ?? '';
        if (sid.isNotEmpty && seenIds.contains(sid)) continue;
        merged.add({
          ...s,
          '_source': 'scheduled',
        });
      }

      final summary = await _adherenceRepo.analyzeRecoveryProgress(
        user.id,
        doses: merged,
        prescriptions: prescriptions,
      );

      if (mounted) {
        setState(() {
          _doses = merged;
          _prescriptions = prescriptions;
          _emergencyContact = primaryContact;
          _recoverySummary = summary;
          _loading = false;
        });
      }

      // Auto-escalate overdue pending doses past a 30-minute grace window
      await _checkAndEscalateOverdueDoses(user.id, merged);
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _checkAndEscalateOverdueDoses(
    String patientId,
    List<Map<String, dynamic>> doses,
  ) async {
    final graceCutoff = DateTime.now().subtract(const Duration(minutes: 30));
    for (final d in doses) {
      final id = d['id']?.toString() ?? '';
      if (id.isEmpty || _autoEscalatedOverdueIds.contains(id)) continue;
      final status = (d['status'] ?? '').toString().toLowerCase();
      if (status != 'pending' && status != 'scheduled') continue;
      final sTime = DateTime.tryParse(d['scheduled_time']?.toString() ?? '');
      if (sTime != null && sTime.isBefore(graceCutoff)) {
        _autoEscalatedOverdueIds.add(id);
        final res = await _reminderService.markNotTaken(
          doseId: id,
          patientId: patientId,
          medicineName:
              (d['medicine_name'] ?? d['name'] ?? 'Medicine').toString(),
          prescriptionId: d['prescription_id']?.toString(),
          dosage: d['dosage']?.toString(),
          scheduledTime: _formatTimeLabel(d['scheduled_time']?.toString()),
          reason: 'Overdue beyond 30-minute grace window',
          source: d['_source']?.toString() ?? 'adherence',
        );
        if (mounted && res['caretaker_notified'] == true) {
          final cName =
              (res['caretaker_name'] ?? _emergencyContact?['name'] ?? 'Caretaker')
                  .toString();
          setState(() {
            _bannerType = 'escalation';
            _bannerMessage =
                'Overdue Dose Alert: $cName has been notified about missed ${d['medicine_name'] ?? 'medicine'}.';
          });
        }
      }
    }
  }

  /// Initiates the 5-second undo/confirmation safeguard before permanently
  /// saving the dose status or triggering a caretaker emergency alert.
  void _queueDoseAction(Map<String, dynamic> dose, String actionStatus) {
    // Commit any previous pending action immediately before starting a new one.
    if (_pendingDoseId != null && _pendingDoseMap != null) {
      _undoTimer?.cancel();
      _countdownTicker?.cancel();
      _commitDoseAction(_pendingDoseMap!, _pendingActionStatus!);
    }

    final doseId = (dose['id'] ?? '').toString();
    final medName = (dose['medicine_name'] ?? dose['name'] ?? 'Medicine').toString();
    final seconds = widget.undoGraceDuration.inSeconds.clamp(1, 10);

    setState(() {
      _pendingDoseId = doseId;
      _pendingActionStatus = actionStatus;
      _pendingDoseMap = dose;
      _pendingSecondsLeft = seconds;
    });

    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: widget.undoGraceDuration,
        backgroundColor: actionStatus == 'taken'
            ? const Color(0xFF15803D)
            : const Color(0xFF991B1B),
        content: Text(
          actionStatus == 'taken'
              ? 'Marked $medName as TAKEN. Saving in ${seconds}s...'
              : 'Marked $medName as NOT TAKEN. Alerting caretaker in ${seconds}s...',
        ),
        action: SnackBarAction(
          key: const Key('snackbar_undo_btn'),
          label: 'UNDO',
          textColor: Colors.white,
          onPressed: _cancelPendingDoseAction,
        ),
      ),
    );

    _countdownTicker = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_pendingSecondsLeft <= 1) {
        t.cancel();
      } else {
        setState(() => _pendingSecondsLeft--);
      }
    });

    _undoTimer = Timer(widget.undoGraceDuration, () {
      if (!mounted) return;
      _commitDoseAction(dose, actionStatus);
    });
  }

  void _cancelPendingDoseAction() {
    _undoTimer?.cancel();
    _countdownTicker?.cancel();
    if (mounted) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      setState(() {
        _pendingDoseId = null;
        _pendingActionStatus = null;
        _pendingDoseMap = null;
        _pendingSecondsLeft = 0;
      });
    }
  }

  Future<void> _commitDoseAction(
    Map<String, dynamic> dose,
    String actionStatus,
  ) async {
    _undoTimer?.cancel();
    _countdownTicker?.cancel();

    final doseId = (dose['id'] ?? '').toString();
    final medName =
        (dose['medicine_name'] ?? dose['name'] ?? 'Prescribed Medicine').toString();
    final dosage = dose['dosage']?.toString();
    final schedTimeRaw = dose['scheduled_time']?.toString();
    final schedTimeFormatted = _formatTimeLabel(schedTimeRaw);
    final prescriptionId = dose['prescription_id']?.toString();
    final source = dose['_source']?.toString() ?? 'adherence';

    if (mounted) {
      setState(() {
        _pendingDoseId = null;
        _pendingActionStatus = null;
        _pendingDoseMap = null;
        _pendingSecondsLeft = 0;
      });
    }

    try {
      Map<String, dynamic> result;

      if (widget.onCommitDoseForTesting != null) {
        result = await widget.onCommitDoseForTesting!(dose, actionStatus);
      } else {
        final user = Supabase.instance.client.auth.currentUser;
        if (user == null) return;
        if (actionStatus == 'taken') {
          result = await _reminderService.markTaken(
            doseId: doseId,
            patientId: user.id,
            medicineName: medName,
            prescriptionId: prescriptionId,
            dosage: dosage,
            scheduledTime: schedTimeRaw,
            source: source,
          );
        } else {
          result = await _reminderService.markNotTaken(
            doseId: doseId,
            patientId: user.id,
            medicineName: medName,
            prescriptionId: prescriptionId,
            dosage: dosage,
            scheduledTime: schedTimeFormatted,
            source: source,
          );
        }
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();

      // Update local list immediately so UI & recovery analyzer reflect permanent change
      final updatedDoses = _doses.map((d) {
        if ((d['id'] ?? '').toString() == doseId) {
          return {
            ...d,
            'status': actionStatus == 'taken' ? 'taken' : 'missed',
            if (actionStatus == 'taken')
              'taken_at': DateTime.now().toIso8601String(),
          };
        }
        return d;
      }).toList();

      final newSummary = MedicationAdherenceRepository.computeRecoverySummary(
        doses: updatedDoses,
        prescriptions: _prescriptions,
      );

      if (actionStatus == 'taken') {
        setState(() {
          _doses = updatedDoses;
          _recoverySummary = newSummary;
          _bannerType = 'success';
          _bannerMessage =
              'Saved permanently: You took $medName${dosage != null && dosage.isNotEmpty ? ' ($dosage)' : ''}. Great work!';
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF15803D),
            content: Text('Confirmed: $medName logged as TAKEN.'),
          ),
        );
      } else {
        final caretakerName = (result['caretaker_name'] ??
                _emergencyContact?['name'] ??
                '')
            .toString()
            .trim();
        final caretakerPhone = (result['caretaker_phone'] ??
                _emergencyContact?['phone'] ??
                '')
            .toString()
            .trim();
        final notified =
            result['caretaker_notified'] == true || caretakerName.isNotEmpty;
        final alertText = (result['alert_message'] ??
                MedicationRepository.formatMissedMedicineAlert(
                  patientName: _patientName,
                  medicineName: medName,
                  dosage: dosage,
                  scheduledTimeLabel: schedTimeFormatted,
                ))
            .toString();

        setState(() {
          _doses = updatedDoses;
          _recoverySummary = newSummary;
          if (notified) {
            _bannerType = 'escalation';
            final who = caretakerPhone.isNotEmpty
                ? '$caretakerName ($caretakerPhone)'
                : (caretakerName.isNotEmpty ? caretakerName : 'Emergency Caretaker');
            _bannerMessage =
                'Caretaker Notified ($who): "$alertText"';
          } else {
            _bannerType = 'warning';
            _bannerMessage =
                'Dose Logged Missed ($medName). Add an emergency caretaker so they receive urgent alerts automatically.';
          }
        });
      }

      if (widget.onCommitDoseForTesting == null) {
        await _fetchDoses();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error saving dose log: $e')),
        );
      }
    }
  }

  Future<void> _showAddMedicineSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetCtx) => _AddMedicineBottomSheet(
        initialContactName: (_emergencyContact?['name'] ?? '').toString(),
        initialContactPhone: (_emergencyContact?['phone'] ?? '').toString(),
        adherenceRepo: _adherenceRepo,
        onSavedRemote: () async {
          await _fetchDoses();
        },
        onSavedLocal: ({
          required String medicineName,
          required String dosage,
          required String duration,
          required String frequency,
          required String timingLabel,
          required String contactName,
          required String contactPhone,
        }) {
          if (!mounted) return;
          final now = DateTime.now();
          final newDose = <String, dynamic>{
            'id': 'local-${now.millisecondsSinceEpoch}',
            'medicine_name': medicineName,
            'dosage': dosage,
            'instructions':
                '$timingLabel • Self-added ($frequency, $duration)',
            'scheduled_time': now.toIso8601String(),
            'status': 'scheduled',
            '_source': 'adherence',
          };
          final newRx = <String, dynamic>{
            'medicine_name': medicineName,
            'dosage': dosage,
            'duration': duration,
            'instructions': '$timingLabel ($frequency)',
            'start_date': now.toIso8601String().split('T').first,
            'status': 'active',
          };
          setState(() {
            _doses = [newDose, ..._doses];
            _prescriptions = [newRx, ..._prescriptions];
            if (contactName.isNotEmpty) {
              _emergencyContact = {
                'name': contactName,
                'phone': contactPhone,
              };
            }
            _recoverySummary =
                MedicationAdherenceRepository.computeRecoverySummary(
              doses: _doses,
              prescriptions: _prescriptions,
            );
          });
        },
      ),
    );
  }

  String _formatTimeLabel(String? isoOrTime) {
    final raw = (isoOrTime ?? '').trim();
    if (raw.isEmpty) return '08:00 AM';
    final dt = DateTime.tryParse(raw)?.toLocal();
    if (dt != null) {
      final h12 = dt.hour == 0 ? 12 : (dt.hour > 12 ? dt.hour - 12 : dt.hour);
      final period = dt.hour >= 12 ? 'PM' : 'AM';
      return '${h12.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')} $period';
    }
    if (raw.contains('T')) {
      final t = raw.split('T').last;
      return t.length >= 5 ? t.substring(0, 5) : t;
    }
    return raw;
  }

  Widget _buildBanner() {
    if (_bannerMessage == null) return const SizedBox.shrink();

    Color bgColor;
    Color borderColor;
    Color textColor;
    Color iconColor;
    IconData icon;

    if (_bannerType == 'success') {
      bgColor = const Color(0xFFF0FDF4);
      borderColor = const Color(0xFF86EFAC);
      textColor = const Color(0xFF14532D);
      iconColor = const Color(0xFF15803D);
      icon = Icons.check_circle_rounded;
    } else if (_bannerType == 'escalation') {
      bgColor = const Color(0xFFFEF2F2);
      borderColor = const Color(0xFFFCA5A5);
      textColor = const Color(0xFF7F1D1D);
      iconColor = const Color(0xFFDC2626);
      icon = Icons.notification_important_rounded;
    } else {
      bgColor = const Color(0xFFFFFBEB);
      borderColor = const Color(0xFFFCD34D);
      textColor = const Color(0xFF78350F);
      iconColor = Colors.amber.shade800;
      icon = Icons.info_rounded;
    }

    return Container(
      key: const Key('caretaker_alert_banner'),
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor, width: 1.5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: iconColor, size: 24),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _bannerMessage!,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: textColor,
                    height: 1.35,
                  ),
                ),
                if (_bannerType == 'warning') ...[
                  const SizedBox(height: 6),
                  InkWell(
                    onTap: () => Navigator.pushNamed(context, '/patient/emergency'),
                    child: const Text(
                      'Tap to add Emergency Contact →',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: AppColors.primaryBlue,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 18),
            color: textColor,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            onPressed: () => setState(() => _bannerMessage = null),
          ),
        ],
      ),
    );
  }

  Widget _buildRecoveryProgressCard() {
    final summary = _recoverySummary;
    if (summary == null) return const SizedBox.shrink();

    final progress = (summary.adherencePercent / 100).clamp(0.0, 1.0);
    final goodStreak = summary.missedCount == 0;

    return Card(
      key: const Key('ai_recovery_progress_card'),
      margin: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: goodStreak
              ? const Color(0xFF86EFAC)
              : const Color(0xFFFCD34D),
          width: 1.5,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: goodStreak
                        ? const Color(0xFFDCFCE7)
                        : const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.auto_awesome_rounded,
                    color: goodStreak
                        ? const Color(0xFF15803D)
                        : const Color(0xFFB45309),
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'AI Recovery & Course Progress',
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: goodStreak
                        ? const Color(0xFF15803D)
                        : const Color(0xFFB45309),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '${summary.adherencePercent}%',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 8,
                backgroundColor: const Color(0xFFE2E8F0),
                valueColor: AlwaysStoppedAnimation(
                  goodStreak
                      ? const Color(0xFF16A34A)
                      : const Color(0xFFD97706),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              summary.guidanceMessage,
              style: const TextStyle(
                fontSize: 13.5,
                height: 1.4,
                fontWeight: FontWeight.w600,
                color: Color(0xFF1E293B),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _MetricPill(
                  label: 'Taken: ${summary.takenCount}',
                  bg: const Color(0xFFDCFCE7),
                  fg: const Color(0xFF166534),
                ),
                _MetricPill(
                  label: 'Missed: ${summary.missedCount}',
                  bg: summary.missedCount > 0
                      ? const Color(0xFFFEE2E2)
                      : const Color(0xFFF1F5F9),
                  fg: summary.missedCount > 0
                      ? const Color(0xFF991B1B)
                      : const Color(0xFF475569),
                ),
                _MetricPill(
                  label: 'Streak: ${summary.streakCount}',
                  bg: const Color(0xFFEFF6FF),
                  fg: const Color(0xFF1D4ED8),
                ),
                _MetricPill(
                  label: 'Days Left: ${summary.remainingDays}',
                  bg: const Color(0xFFF8FAFC),
                  fg: const Color(0xFF0F172A),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTwoBoxDoseCard(Map<String, dynamic> dose) {
    final doseId = (dose['id'] ?? '').toString();
    final medName =
        (dose['medicine_name'] ?? dose['name'] ?? 'Prescribed Medicine').toString();
    final dosage = (dose['dosage'] ?? '1 Tablet').toString();
    final instructions =
        (dose['instructions'] ?? 'Take with water after meals.').toString();
    final timeStr = _formatTimeLabel(dose['scheduled_time']?.toString());
    final status = (dose['status'] ?? 'pending').toString().toLowerCase();

    final isTaken = status == 'taken';
    final isMissed = status == 'missed' ||
        status == 'skipped' ||
        status == 'not_taken' ||
        status == 'unconfirmed';
    final isCompleted = isTaken || isMissed;
    final isPendingUndo = _pendingDoseId == doseId;

    return Card(
      key: Key('dose_card_$doseId'),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      elevation: 1,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: isTaken
              ? const Color(0xFF86EFAC)
              : isMissed
                  ? const Color(0xFFFCA5A5)
                  : const Color(0xFFCBD5E1),
          width: 1.5,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.access_time_filled_rounded,
                        size: 16,
                        color: Color(0xFF1D4ED8),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        timeStr,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF1E3A8A),
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                _buildStatusBadge(status),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              medName,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w900,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Dosage: $dosage',
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: Color(0xFF334155),
              ),
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Text(
                instructions,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF334155),
                ),
              ),
            ),
            const SizedBox(height: 14),

            if (isPendingUndo)
              Container(
                key: Key('dose_undo_card_$doseId'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _pendingActionStatus == 'taken'
                      ? const Color(0xFFF0FDF4)
                      : const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _pendingActionStatus == 'taken'
                        ? const Color(0xFF16A34A)
                        : const Color(0xFFDC2626),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _pendingActionStatus == 'taken'
                          ? 'Saving TAKEN in $_pendingSecondsLeft s...'
                          : 'Logging MISSED & alerting caretaker in $_pendingSecondsLeft s...',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13.5,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            key: Key('dose_card_undo_btn_$doseId'),
                            onPressed: _cancelPendingDoseAction,
                            icon: const Icon(Icons.undo_rounded, size: 18),
                            label: const Text(
                              'UNDO',
                              style: TextStyle(fontWeight: FontWeight.w900),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ElevatedButton(
                            key: Key('dose_card_confirm_btn_$doseId'),
                            onPressed: () =>
                                _commitDoseAction(dose, _pendingActionStatus!),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _pendingActionStatus == 'taken'
                                  ? const Color(0xFF15803D)
                                  : const Color(0xFFDC2626),
                              foregroundColor: Colors.white,
                            ),
                            child: const Text(
                              'CONFIRM NOW',
                              style: TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              )
            else if (isCompleted)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 14),
                decoration: BoxDecoration(
                  color: isTaken
                      ? const Color(0xFFDCFCE7)
                      : const Color(0xFFFEE2E2),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      isTaken
                          ? Icons.check_circle_rounded
                          : Icons.warning_amber_rounded,
                      size: 20,
                      color: isTaken
                          ? const Color(0xFF166534)
                          : const Color(0xFF991B1B),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        isTaken
                            ? 'TAKEN • Logged Permanently'
                            : 'NOT TAKEN • Caretaker Alerted',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 13.5,
                          color: isTaken
                              ? const Color(0xFF166534)
                              : const Color(0xFF991B1B),
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              // TWO LARGE HIGH-CONTRAST SIDE-BY-SIDE BOXES
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 56,
                      child: OutlinedButton.icon(
                        key: Key('dose_not_taken_btn_$doseId'),
                        onPressed: () => _queueDoseAction(dose, 'missed'),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: const Color(0xFFFEF2F2),
                          foregroundColor: const Color(0xFFB91C1C),
                          side: const BorderSide(
                            color: Color(0xFFDC2626),
                            width: 1.8,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        icon: const Icon(Icons.close_rounded, size: 22),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'NOT TAKEN',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      height: 56,
                      child: ElevatedButton.icon(
                        key: Key('dose_taken_btn_$doseId'),
                        onPressed: () => _queueDoseAction(dose, 'taken'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF15803D),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        icon: const Icon(Icons.check_rounded, size: 22),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'TAKEN',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusBadge(String status) {
    Color bg;
    Color fg;
    String text;

    switch (status) {
      case 'taken':
        bg = const Color(0xFFDCFCE7);
        fg = const Color(0xFF166534);
        text = 'TAKEN';
        break;
      case 'skipped':
      case 'missed':
      case 'not_taken':
      case 'unconfirmed':
        bg = const Color(0xFFFEE2E2);
        fg = const Color(0xFF991B1B);
        text = 'MISSED';
        break;
      default:
        bg = const Color(0xFFFEF3C7);
        fg = const Color(0xFF92400E);
        text = 'DUE NOW';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: fg,
          fontSize: 11,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('My Medicines'),
        actions: [
          IconButton(
            key: const Key('add_medicine_appbar_btn'),
            tooltip: 'Add Medicine',
            icon: const Icon(Icons.add_circle_outline_rounded),
            onPressed: _showAddMedicineSheet,
          ),
          IconButton(
            tooltip: 'Emergency Contacts',
            icon: const Icon(Icons.emergency_outlined, color: AppColors.error),
            onPressed: () => Navigator.pushNamed(context, '/patient/emergency'),
          ),
          IconButton(
            tooltip: 'History',
            icon: const Icon(Icons.history_rounded),
            onPressed: () =>
                Navigator.pushNamed(context, '/patient/medications/history'),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('add_medicine_fab'),
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        onPressed: _showAddMedicineSheet,
        icon: const Icon(Icons.add_rounded),
        label: const Text(
          'Add Medicine',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : Column(
                    children: [
                      _buildBanner(),
                      Expanded(
                        child: RefreshIndicator(
                          onRefresh: _fetchDoses,
                          child: ListView(
                            padding: const EdgeInsets.only(bottom: 92),
                            children: [
                              _buildRecoveryProgressCard(),
                              if (_doses.isEmpty)
                                _buildEmptyState()
                              else ...[
                                const Padding(
                                  padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                                  child: Text(
                                    'Scheduled Doses',
                                    style: TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w900,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                ),
                                ..._doses.map(_buildTwoBoxDoseCard),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
      child: Column(
        children: [
          Container(
            width: 68,
            height: 68,
            decoration: const BoxDecoration(
              color: Color(0xFFDCFCE7),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.medication_outlined,
              size: 36,
              color: Color(0xFF15803D),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'No Scheduled Medicines Yet',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          const Text(
            'Prescriptions from your doctor or medicines you add yourself will appear here with TAKEN / NOT TAKEN buttons.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 20),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                key: const Key('empty_add_medicine_btn'),
                onPressed: _showAddMedicineSheet,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add Medicine'),
              ),
              OutlinedButton.icon(
                onPressed: () =>
                    Navigator.pushNamed(context, '/patient/health/adherence'),
                icon: const Icon(Icons.analytics_outlined, size: 18),
                label: const Text('Adherence Rate'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AddMedicineBottomSheet extends StatefulWidget {
  final String initialContactName;
  final String initialContactPhone;
  final MedicationAdherenceRepository adherenceRepo;
  final Future<void> Function() onSavedRemote;
  final void Function({
    required String medicineName,
    required String dosage,
    required String duration,
    required String frequency,
    required String timingLabel,
    required String contactName,
    required String contactPhone,
  }) onSavedLocal;

  const _AddMedicineBottomSheet({
    required this.initialContactName,
    required this.initialContactPhone,
    required this.adherenceRepo,
    required this.onSavedRemote,
    required this.onSavedLocal,
  });

  @override
  State<_AddMedicineBottomSheet> createState() =>
      _AddMedicineBottomSheetState();
}

class _AddMedicineBottomSheetState extends State<_AddMedicineBottomSheet> {
  late final TextEditingController _medCtrl;
  late final TextEditingController _dosageCtrl;
  late final TextEditingController _durationCtrl;
  late final TextEditingController _contactNameCtrl;
  late final TextEditingController _contactPhoneCtrl;
  String _freq = '1-0-1';
  String _timing = 'After Food';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _medCtrl = TextEditingController();
    _dosageCtrl = TextEditingController(text: '1 Tablet');
    _durationCtrl = TextEditingController(text: '5 Days');
    _contactNameCtrl = TextEditingController(text: widget.initialContactName);
    _contactPhoneCtrl = TextEditingController(text: widget.initialContactPhone);
  }

  @override
  void dispose() {
    _medCtrl.dispose();
    _dosageCtrl.dispose();
    _durationCtrl.dispose();
    _contactNameCtrl.dispose();
    _contactPhoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final medName = _medCtrl.text.trim();
    if (medName.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Medicine name is required.')),
      );
      return;
    }
    setState(() => _saving = true);

    final adminTimes = _freq == '1-1-1'
        ? const ['08:00', '14:00', '20:00']
        : _freq == '0-0-1'
            ? const ['21:00']
            : _freq == '1-0-0'
                ? const ['08:00']
                : const ['08:00', '20:00'];

    var savedRemote = false;
    try {
      final user = Supabase.instance.client.auth.currentUser;
      if (user != null) {
        await widget.adherenceRepo.addSelfManagedMedicine(
          patientId: user.id,
          medicineName: medName,
          dosage: _dosageCtrl.text.trim(),
          frequency: _freq,
          timingLabel: _timing,
          duration: _durationCtrl.text.trim(),
          administrationTimes: adminTimes,
          emergencyContactName: _contactNameCtrl.text.trim(),
          emergencyContactPhone: _contactPhoneCtrl.text.trim(),
        );
        savedRemote = true;
      }
    } catch (_) {}

    if (!savedRemote) {
      widget.onSavedLocal(
        medicineName: medName,
        dosage: _dosageCtrl.text.trim(),
        duration: _durationCtrl.text.trim(),
        frequency: _freq,
        timingLabel: _timing,
        contactName: _contactNameCtrl.text.trim(),
        contactPhone: _contactPhoneCtrl.text.trim(),
      );
    }

    if (mounted) Navigator.pop(context);
    if (savedRemote) await widget.onSavedRemote();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          14,
          20,
          20 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Add Medicine (Permanent)',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 4),
            const Text(
              'Safety rule: Medicines added here are recorded permanently and cannot be deleted.',
              style: TextStyle(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              key: const Key('patient_add_med_name_field'),
              controller: _medCtrl,
              decoration: const InputDecoration(
                labelText: 'Medicine Name *',
                hintText: 'e.g. Paracetamol 650mg',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('patient_add_med_dosage_field'),
                    controller: _dosageCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Dosage',
                      hintText: '1 Tablet / 500 mg',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const Key('patient_add_med_duration_field'),
                    controller: _durationCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Duration',
                      hintText: '5 Days',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text(
              'Daily Frequency',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: ['1-0-1', '1-0-0', '0-0-1', '1-1-1'].map((f) {
                return ChoiceChip(
                  label: Text(f),
                  selected: _freq == f,
                  onSelected: (_) => setState(() => _freq = f),
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
            const Text(
              'Meal Timing & Course Length',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ...['After Food', 'Before Food'].map((t) {
                  return ChoiceChip(
                    label: Text(t),
                    selected: _timing == t,
                    onSelected: (_) => setState(() => _timing = t),
                  );
                }),
                ...['3 Days', '5 Days', '7 Days'].map((d) {
                  return ChoiceChip(
                    label: Text(d),
                    selected: _durationCtrl.text == d,
                    onSelected: (_) => setState(() => _durationCtrl.text = d),
                  );
                }),
              ],
            ),
            const SizedBox(height: 12),
            const Text(
              'Emergency Caretaker Contact (for missed-dose alerts)',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('patient_add_med_caretaker_name'),
                    controller: _contactNameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Caretaker Name',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const Key('patient_add_med_caretaker_phone'),
                    controller: _contactPhoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Caretaker Phone',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              key: const Key('patient_save_added_medicine_btn'),
              onPressed: _saving ? null : _submit,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF15803D),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              icon: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.add_circle_outline_rounded),
              label: const Text(
                'Add Medicine Permanently',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricPill extends StatelessWidget {
  final String label;
  final Color bg;
  final Color fg;

  const _MetricPill({
    required this.label,
    required this.bg,
    required this.fg,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          color: fg,
        ),
      ),
    );
  }
}
