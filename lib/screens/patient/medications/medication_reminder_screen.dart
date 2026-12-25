import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/utils/phone_utils.dart';
import '../../../data/local/careflow_local_db.dart';
import '../../../models/medication_reminder.dart';
import '../../../repositories/emergency_repository.dart';
import '../../../repositories/medication_adherence_repository.dart';
import '../../../repositories/medication_reminder_repository.dart';
import '../../../repositories/medication_repository.dart';
import '../../../services/medication_reminder_service.dart';
import '../../../services/notification_service.dart';
import '../../../services/offline_sync_service.dart';
import '../../../widgets/medication/notification_permission_card.dart';
import '../../../widgets/medication/simple_medication_pickers.dart';

class MedicationReminderScreen extends StatefulWidget {
  final bool? initialLoadingForTesting;
  final List<Map<String, dynamic>>? initialDosesForTesting;
  final List<Map<String, dynamic>>? initialPrescriptionsForTesting;
  final Map<String, dynamic>? initialEmergencyContactForTesting;
  final List<MedicationReminder>? initialPausedRemindersForTesting;
  final List<MedicationReminder>? initialCompletedRemindersForTesting;
  final List<Map<String, dynamic>>? initialContactsForTesting;
  final List<Map<String, dynamic>>? initialDoseHistoryForTesting;
  final RecoveryProgressSummary? initialRecoverySummaryForTesting;
  final bool showPermissionCardForTesting;
  final Duration undoGraceDuration;
  final Future<Map<String, dynamic>> Function(
    Map<String, dynamic> dose,
    String status,
  )? onCommitDoseForTesting;
  final Future<void> Function(MedicationReminder reminder)?
      onSoftRemoveForTesting;

  const MedicationReminderScreen({
    super.key,
    this.initialLoadingForTesting,
    this.initialDosesForTesting,
    this.initialPrescriptionsForTesting,
    this.initialEmergencyContactForTesting,
    this.initialPausedRemindersForTesting,
    this.initialCompletedRemindersForTesting,
    this.initialContactsForTesting,
    this.initialDoseHistoryForTesting,
    this.initialRecoverySummaryForTesting,
    this.showPermissionCardForTesting = false,
    this.undoGraceDuration = const Duration(seconds: 5),
    this.onCommitDoseForTesting,
    this.onSoftRemoveForTesting,
  });

  /// Returns true only when the patient entered a new or modified emergency
  /// contact compared to the pre-filled values, avoiding duplicate DB inserts.
  static bool shouldInsertEmergencyContact({
    required String name,
    required String phone,
    required String initialName,
    required String initialPhone,
  }) {
    final cleanName = name.trim();
    final cleanPhone = phone.replaceAll(RegExp(r'\D'), '');
    if (cleanName.isEmpty || phone.trim().isEmpty) return false;
    final origName = initialName.trim();
    final origPhone = initialPhone.replaceAll(RegExp(r'\D'), '');
    if (origName.isEmpty && origPhone.isEmpty) return true;
    return cleanName.toLowerCase() != origName.toLowerCase() ||
        cleanPhone != origPhone;
  }

  /// Parses integer day count from duration input (e.g., "10 Days" -> 10).
  static int? parseDurationDays(String raw) {
    final match = RegExp(r'\d+').firstMatch(raw.trim());
    if (match == null) return null;
    final value = int.tryParse(match.group(0)!);
    if (value == null || value < 1 || value > 365) return null;
    return value;
  }

  @override
  State<MedicationReminderScreen> createState() =>
      _MedicationReminderScreenState();
}

class _MedicationReminderScreenState extends State<MedicationReminderScreen> {
  final MedicationRepository _repo = MedicationRepository();
  final MedicationAdherenceRepository _adherenceRepo =
      MedicationAdherenceRepository();
  final MedicationReminderRepository _reminderRepo =
      MedicationReminderRepository();
  final MedicationReminderService _legacyReminderService =
      MedicationReminderService();
  final EmergencyRepository _emergencyRepo = EmergencyRepository();

  bool _loading = true;
  bool _showPermissionCard = false;
  bool _requestingPermission = false;
  bool _permissionDenied = false;
  bool _exactAlarmsDisabled = false;

  List<Map<String, dynamic>> _doses = [];
  List<MedicationReminder> _pausedReminders = [];
  List<MedicationReminder> _completedReminders = [];
  List<Map<String, dynamic>> _prescriptions = [];
  Map<String, dynamic>? _emergencyContact;
  List<Map<String, dynamic>> _emergencyContacts = [];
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

  @override
  void initState() {
    super.initState();
    _showPermissionCard = widget.showPermissionCardForTesting;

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
      _emergencyContacts = [_emergencyContact!];
    }
    if (widget.initialContactsForTesting != null) {
      _emergencyContacts = List<Map<String, dynamic>>.from(
        widget.initialContactsForTesting!,
      );
      _emergencyContact ??=
          _emergencyContacts.isNotEmpty ? _emergencyContacts.first : null;
    }
    if (widget.initialPausedRemindersForTesting != null) {
      _pausedReminders = List<MedicationReminder>.from(
        widget.initialPausedRemindersForTesting!,
      );
    }
    if (widget.initialCompletedRemindersForTesting != null) {
      _completedReminders = List<MedicationReminder>.from(
        widget.initialCompletedRemindersForTesting!,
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
      _checkPermissionCard();
    }
  }

  @override
  void dispose() {
    _undoTimer?.cancel();
    _countdownTicker?.cancel();
    super.dispose();
  }

  Future<void> _checkPermissionCard() async {
    try {
      final show =
          await NotificationService.instance.shouldShowPermissionCard();
      if (mounted) {
        setState(() {
          _showPermissionCard = show;
          _permissionDenied = NotificationService.instance.isPermissionDenied;
          _exactAlarmsDisabled =
              !NotificationService.instance.exactAlarmsAllowed;
        });
      }
    } catch (_) {}
  }

  Future<void> _allowReminders() async {
    setState(() => _requestingPermission = true);
    bool granted = false;
    try {
      granted = await NotificationService.instance
          .requestPermissions(userInitiated: true);
      User? user;
      try {
        user = Supabase.instance.client.auth.currentUser;
      } catch (_) {}
      if (user != null) {
        await NotificationService.instance.onUserAuthenticated(user.id);
      }
    } finally {
      if (mounted) {
        final denied = NotificationService.instance.isPermissionDenied;
        final exactOff = !NotificationService.instance.exactAlarmsAllowed;
        setState(() {
          _requestingPermission = false;
          _permissionDenied = denied;
          _exactAlarmsDisabled = exactOff;
          _showPermissionCard = !granted || exactOff;
        });
      }
    }
  }

  Future<void> _openNotificationSettings() async {
    setState(() => _requestingPermission = true);
    try {
      await NotificationService.instance.openNotificationOrAlarmSettings();
    } finally {
      if (mounted) {
        final granted = NotificationService.instance.isPermissionGranted;
        final exactOff = !NotificationService.instance.exactAlarmsAllowed;
        setState(() {
          _requestingPermission = false;
          _permissionDenied = NotificationService.instance.isPermissionDenied;
          _exactAlarmsDisabled = exactOff;
          _showPermissionCard = !granted || exactOff;
        });
      }
    }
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
      // 1. Stale-while-revalidate: render cached Drift reminders & dose logs immediately.
      try {
        final db = await CareFlowLocalDb.getInstance();
        final cachedProf = await db.getProfile(user.id);
        final cachedName = (cachedProf?['full_name'] ?? '').toString().trim();
        if (cachedName.isNotEmpty) _patientName = cachedName;
        final cachedRemMaps = await db.getReminders(user.id);
        final cachedLogs = await db.getDoseLogs(user.id, limit: 150);
        final cachedContacts = await db.getEmergencyContacts(user.id);
        if (cachedRemMaps.isNotEmpty) {
          final cachedReminders = cachedRemMaps
              .map((m) => MedicationReminder.fromJson(m))
              .toList();
          final istToday = MedicationReminder.istToday();
          final cachedDoseMaps =
              MedicationReminderRepository.buildTodayDoseMaps(
            reminders: cachedReminders,
            doseLogs: cachedLogs,
            day: istToday,
          );
          if (mounted) {
            setState(() {
              _doses = cachedDoseMaps;
              _pausedReminders =
                  MedicationReminderRepository.buildPausedReminders(
                cachedReminders,
              );
              _completedReminders =
                  MedicationReminderRepository.buildCompletedReminders(
                cachedReminders,
              );
              if (cachedContacts.isNotEmpty) {
                _emergencyContact = cachedContacts.first;
              }
              _loading = false;
            });
          }
        }
      } catch (_) {}

      if (!OfflineSyncService.instance.isOnline.value) {
        if (mounted) setState(() => _loading = false);
        return;
      }

      final client = Supabase.instance.client;
      await NotificationService.instance.flushPendingOfflineTakenLogs();
      // Pull-after-push: drain queued offline taps before overwriting from server.
      await OfflineSyncService.instance.drainOutbox(
        userId: user.id,
        entityType: 'medication_reminders',
      );
      await OfflineSyncService.instance.drainOutbox(
        userId: user.id,
        entityType: 'medication_dose_logs',
      );

      try {
        final prof = await client
            .from('profiles')
            .select('full_name')
            .eq('id', user.id)
            .maybeSingle()
            .timeout(OfflineSyncService.networkTimeout);
        final full = (prof?['full_name'] ?? '').toString().trim();
        if (full.isNotEmpty) _patientName = full;
        if (prof != null) {
          try {
            final db = await CareFlowLocalDb.getInstance();
            await db.upsertProfile(userId: user.id, profile: Map<String, dynamic>.from(prof));
          } catch (_) {}
        }
      } catch (_) {}

      // 1. Primary source: medication_reminders + medication_dose_logs
      final reminders = await _reminderRepo
          .listReminders(patientId: user.id)
          .timeout(OfflineSyncService.networkTimeout);
      await _reminderRepo
          .generateDoseLogs(daysAhead: 1)
          .timeout(OfflineSyncService.networkTimeout);
      final doseLogs = await _reminderRepo
          .listDoseLogsForDay(patientId: user.id)
          .timeout(OfflineSyncService.networkTimeout);

      try {
        final db = await CareFlowLocalDb.getInstance();
        await db.upsertReminders(
          user.id,
          reminders.map((r) => r.toJson()).toList(),
        );
        await db.upsertDoseLogs(user.id, doseLogs);
      } catch (_) {}

      // Keep device local exact-time alarms synced with Supabase
      unawaited(
        NotificationService.instance.cacheAndRescheduleReminders(reminders),
      );

      final istToday = MedicationReminder.istToday();
      final reminderDoseMaps =
          MedicationReminderRepository.buildTodayDoseMaps(
        reminders: reminders,
        doseLogs: doseLogs,
        day: istToday,
      );
      final pausedReminders =
          MedicationReminderRepository.buildPausedReminders(reminders);
      final completedReminders =
          MedicationReminderRepository.buildCompletedReminders(reminders);

      // 2. Legacy compatibility: careflow_medication_adherence / careflow_scheduled_doses
      final adherenceModels = await _adherenceRepo.getTodayDoses(user.id);
      final scheduled = await _repo.listScheduledDoses(patientId: user.id);

      List<Map<String, dynamic>> prescriptions = [];
      try {
        final rawRx = await client
            .from('careflow_prescriptions')
            .select()
            .eq('patient_id', user.id)
            .order('created_at', ascending: false)
            .timeout(OfflineSyncService.networkTimeout);
        prescriptions = List<Map<String, dynamic>>.from(rawRx);
        try {
          final db = await CareFlowLocalDb.getInstance();
          await db.upsertPrescriptions(user.id, prescriptions);
        } catch (_) {}
      } catch (_) {}

      final activeRemNames = reminders
          .where((r) =>
              r.isActive &&
              MedicationReminder.isCourseActiveOn(r.toJson()))
          .map((r) => r.medicineName.trim().toLowerCase())
          .toSet();
      final completedRxIds = <String>{};
      final completedMedNames = <String>{};
      final activePrescriptions = <Map<String, dynamic>>[];

      for (final rx in prescriptions) {
        final rxId = (rx['id'] ?? '').toString();
        final medName =
            (rx['medicine_name'] ?? rx['name'] ?? '').toString().trim().toLowerCase();
        if (MedicationReminder.isCourseCompletedOn(rx)) {
          if (rxId.isNotEmpty) completedRxIds.add(rxId);
          if (medName.isNotEmpty && !activeRemNames.contains(medName)) {
            completedMedNames.add(medName);
          }
          continue;
        }
        if (MedicationReminder.isCourseActiveOn(rx)) {
          activePrescriptions.add(rx);
        }
      }

      for (final rem in completedReminders) {
        final n = rem.medicineName.trim().toLowerCase();
        if (n.isNotEmpty && !activeRemNames.contains(n)) {
          completedMedNames.add(n);
        }
      }

      final contacts = await _emergencyRepo.list(patientId: user.id);
      _emergencyContacts = contacts;
      final primaryContact = contacts.isNotEmpty ? contacts.first : null;

      final merged = <Map<String, dynamic>>[...reminderDoseMaps];
      final seenKeys = <String>{};
      for (final m in reminderDoseMaps) {
        final nameKey = (m['medicine_name'] ?? '').toString().trim().toLowerCase();
        final hhmm = (m['time_hhmm'] ?? '').toString();
        seenKeys.add('$nameKey|$hhmm');
        final id = (m['id'] ?? '').toString();
        if (id.isNotEmpty) seenKeys.add('id:$id');
      }

      for (final a in adherenceModels) {
        if (a.prescriptionId != null &&
            completedRxIds.contains(a.prescriptionId)) {
          continue;
        }
        final aIst = MedicationReminder.toIstWallClock(a.scheduledTime);
        if (aIst.year != istToday.year ||
            aIst.month != istToday.month ||
            aIst.day != istToday.day) {
          continue;
        }
        final nameLower = a.medicineName.trim().toLowerCase();
        if (completedMedNames.contains(nameLower)) continue;
        final hhmm =
            '${aIst.hour.toString().padLeft(2, '0')}:${aIst.minute.toString().padLeft(2, '0')}';
        final key = '$nameLower|$hhmm';
        if (seenKeys.contains(key) || seenKeys.contains('id:${a.id}')) continue;
        seenKeys.add(key);
        final rawStatus = a.status.name == 'notTaken' ? 'missed' : a.status.name;
        merged.add({
          'id': a.id,
          'patient_id': a.patientId,
          'prescription_id': a.prescriptionId,
          'medicine_name': a.medicineName,
          'dosage': a.dosage ?? '1 tablet',
          'meal_instruction': a.instructions ?? 'After food',
          'instructions': a.instructions ?? 'After food',
          'time_hhmm': hhmm,
          'scheduled_time': a.scheduledTime.toIso8601String(),
          'scheduled_at': a.scheduledTime.toIso8601String(),
          'status': rawStatus == 'scheduled' ? 'pending' : rawStatus,
          'reminder_source': a.prescriptionId != null ? 'doctor' : 'patient',
          'period_group': MedicationReminder.periodGroupForHhmm(hhmm),
          '_source': 'adherence',
        });
      }

      for (final s in scheduled) {
        final sid = (s['id'] ?? '').toString();
        if (sid.isNotEmpty && seenKeys.contains('id:$sid')) continue;
        final sRxId = (s['prescription_id'] ?? '').toString();
        if (sRxId.isNotEmpty && completedRxIds.contains(sRxId)) continue;
        final parsedDt = DateTime.tryParse(
          (s['scheduled_time'] ?? '').toString(),
        );
        if (parsedDt == null) continue;
        final sIst = MedicationReminder.toIstWallClock(parsedDt);
        if (sIst.year != istToday.year ||
            sIst.month != istToday.month ||
            sIst.day != istToday.day) {
          continue;
        }
        final nameLower =
            (s['medicine_name'] ?? '').toString().trim().toLowerCase();
        if (completedMedNames.contains(nameLower)) continue;
        final hhmm =
            '${sIst.hour.toString().padLeft(2, '0')}:${sIst.minute.toString().padLeft(2, '0')}';
        final medKey = '$nameLower|$hhmm';
        if (seenKeys.contains(medKey)) continue;
        merged.add({
          ...s,
          'time_hhmm': hhmm,
          'meal_instruction': s['instructions'] ?? 'After food',
          'reminder_source': 'doctor',
          'period_group': MedicationReminder.periodGroupForHhmm(hhmm),
          '_source': 'scheduled',
        });
      }

      merged.sort((a, b) {
        final tA = _hhmmForDose(a);
        final tB = _hhmmForDose(b);
        return tA.compareTo(tB);
      });

      // Count truly active courses (non-expired, non-paused prescriptions + reminders)
      final activeCoursesForSummary = <Map<String, dynamic>>[
        ...activePrescriptions,
      ];
      final seenActiveNames = activePrescriptions
          .map((rx) => (rx['medicine_name'] ?? rx['name'] ?? '')
              .toString()
              .trim()
              .toLowerCase())
          .where((s) => s.isNotEmpty)
          .toSet();
      for (final rem in reminders) {
        final remMap = rem.toJson();
        if (!MedicationReminder.isCourseActiveOn(remMap)) continue;
        final name = rem.medicineName.trim().toLowerCase();
        if (name.isEmpty || seenActiveNames.contains(name)) continue;
        seenActiveNames.add(name);
        activeCoursesForSummary.add({
          ...remMap,
          'status': 'active',
        });
      }

      final summary = await _adherenceRepo.analyzeRecoveryProgress(
        user.id,
        doses: merged,
        prescriptions: activeCoursesForSummary,
        enrichWithAi: false,
      );

      if (mounted) {
        setState(() {
          _doses = merged;
          _pausedReminders = pausedReminders;
          _completedReminders = completedReminders;
          _prescriptions = activeCoursesForSummary;
          _emergencyContact = primaryContact;
          _recoverySummary = summary;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _hhmmForDose(Map<String, dynamic> dose) {
    final explicit = (dose['time_hhmm'] ?? '').toString().trim();
    final norm = MedicationReminder.normalizeHhmm(explicit);
    if (norm != null) return norm;
    final raw = (dose['scheduled_at'] ?? dose['scheduled_time'] ?? '').toString();
    final dt = DateTime.tryParse(raw)?.toLocal();
    if (dt != null) {
      return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    }
    return '09:30';
  }

  String _periodGroupForDose(Map<String, dynamic> dose) {
    final explicit = (dose['period_group'] ?? '').toString().trim();
    if (explicit == 'Morning' ||
        explicit == 'Afternoon' ||
        explicit == 'Evening / Night') {
      return explicit;
    }
    return MedicationReminder.periodGroupForHhmm(_hhmmForDose(dose));
  }

  void _queueDoseAction(Map<String, dynamic> dose, String actionStatus) {
    if (_pendingDoseId != null && _pendingDoseMap != null) {
      _undoTimer?.cancel();
      _countdownTicker?.cancel();
      _commitDoseAction(_pendingDoseMap!, _pendingActionStatus!);
    }

    final doseId = (dose['id'] ?? '').toString();
    final medName =
        (dose['medicine_name'] ?? dose['name'] ?? 'Medicine').toString();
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
    final logId = dose['log_id']?.toString();
    final reminderId = dose['reminder_id']?.toString();
    final medName =
        (dose['medicine_name'] ?? dose['name'] ?? 'Medicine').toString();
    final dosage = dose['dosage']?.toString();
    final meal =
        (dose['meal_instruction'] ?? dose['instructions'] ?? 'After food')
            .toString();
    final schedRaw =
        (dose['scheduled_at'] ?? dose['scheduled_time'] ?? '').toString();
    final schedDt = DateTime.tryParse(schedRaw);
    final schedLabel = _formatTimeLabel(schedRaw);
    final prescriptionId = dose['prescription_id']?.toString();
    final source = dose['_source']?.toString() ?? 'reminder';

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

        if (source == 'reminder') {
          if (!OfflineSyncService.instance.isOnline.value) {
            result = await OfflineSyncService.instance.queueDoseStatusChange(
              userId: user.id,
              logId: logId,
              reminderId: reminderId,
              medicineName: medName,
              dosage: dosage,
              mealInstruction: meal,
              scheduledAt: schedDt,
              status: actionStatus == 'taken' ? 'taken' : 'missed',
              reason: actionStatus == 'taken'
                  ? null
                  : 'Marked not taken by patient',
            );
          } else {
            try {
              if (actionStatus == 'taken') {
                result = await _reminderRepo
                    .markDoseTaken(
                      logId: logId,
                      reminderId: reminderId,
                      patientId: user.id,
                      medicineName: medName,
                      dosage: dosage,
                      mealInstruction: meal,
                      scheduledAt: schedDt,
                    )
                    .timeout(OfflineSyncService.networkTimeout);
              } else {
                result = await _reminderRepo
                    .markDoseMissed(
                      logId: logId,
                      reminderId: reminderId,
                      patientId: user.id,
                      medicineName: medName,
                      dosage: dosage,
                      mealInstruction: meal,
                      scheduledAt: schedDt,
                      reason: 'Marked not taken by patient',
                    )
                    .timeout(OfflineSyncService.networkTimeout);
                // Best-effort caretaker in-app alert
                final fallback = await _repo
                    .logMissedDoseEscalation(
                      patientId: user.id,
                      medicineName: medName,
                      dosage: dosage,
                      scheduledTime: schedLabel,
                    )
                    .timeout(OfflineSyncService.networkTimeout);
                if (fallback != null) {
                  result = {
                    ...result,
                    'caretaker_notified': true,
                    'caretaker_name': fallback['name']?.toString(),
                    'caretaker_phone': fallback['phone']?.toString(),
                  };
                }
              }
            } catch (e) {
              if (OfflineSyncService.isNetworkError(e)) {
                result = await OfflineSyncService.instance.queueDoseStatusChange(
                  userId: user.id,
                  logId: logId,
                  reminderId: reminderId,
                  medicineName: medName,
                  dosage: dosage,
                  mealInstruction: meal,
                  scheduledAt: schedDt,
                  status: actionStatus == 'taken' ? 'taken' : 'missed',
                  reason: actionStatus == 'taken'
                      ? null
                      : 'Marked not taken by patient',
                );
              } else {
                rethrow;
              }
            }
          }
        } else {
          if (actionStatus == 'taken') {
            result = await _legacyReminderService.markTaken(
              doseId: doseId,
              patientId: user.id,
              medicineName: medName,
              prescriptionId: prescriptionId,
              dosage: dosage,
              scheduledTime: schedRaw,
              source: source,
            );
          } else {
            result = await _legacyReminderService.markNotTaken(
              doseId: doseId,
              patientId: user.id,
              medicineName: medName,
              prescriptionId: prescriptionId,
              dosage: dosage,
              scheduledTime: schedLabel,
              source: source,
            );
          }
        }
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();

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
              'Saved: You took $medName${dosage != null && dosage.isNotEmpty ? ' ($dosage)' : ''}. Follow-up alert cancelled.';
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF15803D),
            content: Text('Confirmed: $medName marked as Taken.'),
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
                MedicationRepository.formatPrivacySafeMissedAlert(
                  patientName: _patientName,
                  scheduledTimeLabel: schedLabel,
                ))
            .toString();

        setState(() {
          _doses = updatedDoses;
          _recoverySummary = newSummary;
          if (notified) {
            _bannerType = 'escalation';
            final who = caretakerPhone.isNotEmpty
                ? '$caretakerName ($caretakerPhone)'
                : (caretakerName.isNotEmpty
                    ? caretakerName
                    : 'Emergency Contact');
            _bannerMessage = 'Caretaker Notified ($who): "$alertText"';
          } else {
            _bannerType = 'warning';
            _bannerMessage =
                'Dose Logged Missed ($medName). Add an emergency contact to receive missed-dose push alerts automatically.';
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

  Future<void> _toggleReminderPaused(MedicationReminder reminder) async {
    try {
      final nextState = !reminder.isActive;
      await _reminderRepo.setReminderActive(reminder.id, nextState);
      if (nextState) {
        final user = Supabase.instance.client.auth.currentUser;
        if (user != null) {
          await NotificationService.instance.syncAndRescheduleReminders(user.id);
        }
      } else {
        await NotificationService.instance.cancelReminderAlarms(reminder);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              nextState
                  ? '${reminder.medicineName} reminder resumed.'
                  : '${reminder.medicineName} reminder paused.',
            ),
          ),
        );
      }
      await _fetchDoses();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update reminder: $e')),
        );
      }
    }
  }

  Future<void> _confirmAndSoftRemoveReminder(MedicationReminder reminder) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Medicine Reminder?'),
        content: Text(
          'Stop future alarms for ${reminder.medicineName}? Past Taken and Missed records stay saved permanently in History.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            key: Key('confirm_soft_remove_${reminder.id}'),
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFB45309),
            ),
            icon: const Icon(Icons.archive_outlined, size: 18),
            label: const Text('Remove / Archive'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      if (widget.onSoftRemoveForTesting != null) {
        await widget.onSoftRemoveForTesting!(reminder);
      } else {
        await _reminderRepo.softRemoveReminder(reminder.id);
        await NotificationService.instance.cancelReminderAlarms(reminder);
      }
      if (!mounted) return;
      final archived = reminder.copyWith(
        isActive: false,
        removedAt: DateTime.now().toUtc(),
      );
      setState(() {
        _doses = _doses
            .where((d) => (d['reminder_id'] ?? '').toString() != reminder.id)
            .toList();
        _pausedReminders = [
          archived,
          ..._pausedReminders.where((r) => r.id != reminder.id),
        ];
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${reminder.medicineName} archived. Past dose logs remain saved.',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not remove reminder: $e')),
        );
      }
    }
  }

  Future<void> _openMedicineDayByDaySheet(Map<String, dynamic> dose) async {
    final medName =
        (dose['medicine_name'] ?? dose['name'] ?? 'Medicine').toString();
    final reminderId = dose['reminder_id']?.toString();
    final reminderObj = dose['_reminder'] is MedicationReminder
        ? dose['_reminder'] as MedicationReminder
        : null;

    List<Map<String, dynamic>> history = [];
    if (widget.initialDoseHistoryForTesting != null) {
      history = widget.initialDoseHistoryForTesting!
          .where((h) =>
              (reminderId != null &&
                  (h['reminder_id'] ?? '').toString() == reminderId) ||
              (h['medicine_name'] ?? '').toString().toLowerCase() ==
                  medName.toLowerCase())
          .toList();
    } else {
      try {
        final user = Supabase.instance.client.auth.currentUser;
        if (user != null) {
          history = await _reminderRepo.listDoseLogsForMedicine(
            patientId: user.id,
            reminderId: reminderId,
            medicineName: medName,
          );
        }
      } catch (_) {}
    }

    if (history.isEmpty) {
      history = _doses
          .where((d) =>
              (d['medicine_name'] ?? '').toString().toLowerCase() ==
              medName.toLowerCase())
          .toList();
    }

    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => Container(
        key: const Key('medicine_day_by_day_sheet'),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(ctx).size.height * 0.78,
        ),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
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
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(
                  Icons.calendar_month_rounded,
                  color: AppColors.primaryBlue,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    medName,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Back'),
                ),
              ],
            ),
            const Text(
              'Day-by-day alarm & dose log (IST)',
              style: TextStyle(
                fontSize: 12.5,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            Flexible(
              child: history.isEmpty
                  ? const Center(
                      child: Text(
                        'No logs saved for this medicine yet.',
                        style: TextStyle(color: AppColors.textSecondary),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: history.length,
                      itemBuilder: (context, idx) {
                        final row = history[idx];
                        final rawSched = (row['scheduled_at'] ??
                                row['scheduled_time'] ??
                                row['date'] ??
                                row['created_at'] ??
                                '')
                            .toString();
                        final rawTaken =
                            (row['taken_at'] ?? row['reported_at'] ?? '')
                                .toString();
                        final schedDt = DateTime.tryParse(rawSched);
                        final takenDt = DateTime.tryParse(rawTaken);
                        final dateStr = schedDt != null
                            ? MedicationReminder.formatIstDate(schedDt)
                            : MedicationReminder.formatIstDate(
                                MedicationReminder.istToday(),
                              );
                        final timeStr = schedDt != null
                            ? MedicationReminder.formatIstTime12h(schedDt)
                            : _formatTimeLabel(
                                row['time_hhmm']?.toString(),
                              );
                        final st =
                            (row['status'] ?? 'pending').toString().toLowerCase();
                        final alarmState = reminderObj?.isActive == false
                            ? 'Alarm stopped'
                            : 'Alarm active';
                        final statusLabel = st == 'taken'
                            ? 'Taken'
                            : (st == 'missed' || st == 'not_taken'
                                ? 'Missed'
                                : 'Pending');
                        final statusColor = st == 'taken'
                            ? const Color(0xFF166534)
                            : (st == 'missed' || st == 'not_taken'
                                ? const Color(0xFF991B1B)
                                : const Color(0xFF92400E));
                        final statusBg = st == 'taken'
                            ? const Color(0xFFDCFCE7)
                            : (st == 'missed' || st == 'not_taken'
                                ? const Color(0xFFFEE2E2)
                                : const Color(0xFFFEF3C7));

                        return Container(
                          key: Key('day_by_day_row_$idx'),
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '$dateStr • $timeStr',
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      alarmState,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                    if (st == 'taken' && takenDt != null)
                                      Text(
                                        'Clicked Taken: ${MedicationReminder.formatIstDate(takenDt)}, ${MedicationReminder.formatIstTime12h(takenDt)} IST',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF166534),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: statusBg,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  statusLabel,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    color: statusColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFiveStatSummaryStrip() {
    final takenCount = _doses
        .where((d) => (d['status'] ?? '').toString().toLowerCase() == 'taken')
        .length;
    final missedCount = _doses.where((d) {
      final st = (d['status'] ?? '').toString().toLowerCase();
      return st == 'missed' ||
          st == 'skipped' ||
          st == 'not_taken' ||
          st == 'unconfirmed';
    }).length;
    final pendingCount = _doses.length - takenCount - missedCount;
    final activeIds = _doses
        .map((d) => (d['reminder_id'] ?? d['medicine_name'] ?? '').toString())
        .where((s) => s.isNotEmpty)
        .toSet();
    final activeCount = activeIds.length;
    final removedCount = _pausedReminders.length;

    Widget statPill({
      required String keyName,
      required String label,
      required int count,
      required Color bg,
      required Color fg,
    }) {
      return Container(
        key: Key(keyName),
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: fg.withValues(alpha: 0.2)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$count',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w900,
                color: fg,
              ),
            ),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      key: const Key('medicine_tracker_5_stats_strip'),
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 2),
      child: Row(
        children: [
          statPill(
            keyName: 'stat_pill_taken',
            label: 'Taken',
            count: takenCount,
            bg: const Color(0xFFDCFCE7),
            fg: const Color(0xFF166534),
          ),
          statPill(
            keyName: 'stat_pill_missed',
            label: 'Missed',
            count: missedCount,
            bg: const Color(0xFFFEE2E2),
            fg: const Color(0xFF991B1B),
          ),
          statPill(
            keyName: 'stat_pill_pending',
            label: 'Pending',
            count: pendingCount < 0 ? 0 : pendingCount,
            bg: const Color(0xFFFEF3C7),
            fg: const Color(0xFF92400E),
          ),
          statPill(
            keyName: 'stat_pill_active',
            label: 'Active',
            count: activeCount,
            bg: const Color(0xFFDBEAFE),
            fg: const Color(0xFF1D4ED8),
          ),
          statPill(
            keyName: 'stat_pill_removed',
            label: 'Removed',
            count: removedCount,
            bg: const Color(0xFFF1F5F9),
            fg: const Color(0xFF475569),
          ),
        ],
      ),
    );
  }

  Future<void> _showAddOrEditReminderSheet({
    MedicationReminder? existingReminder,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetCtx) => _AddReminderBottomSheet(
        existingReminder: existingReminder,
        initialContactName: (_emergencyContact?['name'] ?? '').toString(),
        initialContactPhone: (_emergencyContact?['phone'] ?? '').toString(),
        availableContacts: _emergencyContacts,
        reminderRepo: _reminderRepo,
        onSavedRemote: () async {
          await _fetchDoses();
        },
        onSavedLocal: ({
          required String medicineName,
          required String dosage,
          required String mealInstruction,
          required List<String> reminderTimes,
          required DateTime startDate,
          DateTime? endDate,
          required String contactName,
          required String contactPhone,
        }) {
          if (!mounted) return;
          final now = DateTime.now();
          final newEntries = reminderTimes.map((hhmm) {
            final parsed = MedicationReminder.parseHhmm(hhmm);
            final sched = DateTime(
              now.year,
              now.month,
              now.day,
              parsed.hour,
              parsed.minute,
            );
            return <String, dynamic>{
              'id': 'local-${now.millisecondsSinceEpoch}-$hhmm',
              'medicine_name': medicineName,
              'dosage': dosage,
              'meal_instruction': mealInstruction,
              'instructions': mealInstruction,
              'time_hhmm': hhmm,
              'scheduled_time': sched.toIso8601String(),
              'scheduled_at': sched.toIso8601String(),
              'status': 'pending',
              'reminder_source': 'patient',
              'is_reminder_active': true,
              'period_group': MedicationReminder.periodGroupForHhmm(hhmm),
              '_source': 'reminder',
            };
          }).toList();

          setState(() {
            _doses = [...newEntries, ..._doses];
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
    if (raw.isEmpty) return '09:30 AM';
    final hhmmOnly = MedicationReminder.normalizeHhmm(raw);
    if (hhmmOnly != null && !raw.contains('T')) {
      return MedicationReminder.formatTime12h(hhmmOnly, padHour: true);
    }
    final dt = DateTime.tryParse(raw)?.toLocal();
    if (dt != null) {
      final hhmm =
          '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
      return MedicationReminder.formatTime12h(hhmm, padHour: true);
    }
    return raw;
  }

  String _formatTodayHeader() {
    final now = DateTime.now();
    const weekdays = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${weekdays[now.weekday - 1]}, ${now.day} ${months[now.month - 1]} ${now.year}';
  }

  Widget _buildTodayProgressHeader() {
    final total = _doses.length;
    final taken = _doses
        .where((d) => (d['status'] ?? '').toString().toLowerCase() == 'taken')
        .length;
    final progress = total > 0 ? (taken / total).clamp(0.0, 1.0) : 0.0;

    return Container(
      key: const Key('today_dose_progress_header'),
      margin: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: AppColors.primaryGradient,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: AppColors.primaryBlue.withValues(alpha: 0.18),
            blurRadius: 12,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.calendar_today_rounded,
                size: 16,
                color: Colors.white70,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _formatTodayHeader(),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  total > 0 ? '$taken / $total' : '0 / 0',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            total == 0
                ? 'No doses scheduled for today'
                : '$taken of $total doses taken today',
            style: const TextStyle(
              fontSize: 17.5,
              fontWeight: FontWeight.w900,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 8,
              backgroundColor: Colors.white.withValues(alpha: 0.25),
              valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
            ),
          ),
        ],
      ),
    );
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
                    onTap: () =>
                        Navigator.pushNamed(context, '/patient/emergency'),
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

    final totalToday = _doses.length;
    final takenToday = _doses
        .where((d) => (d['status'] ?? '').toString().toLowerCase() == 'taken')
        .length;
    final displayPct = totalToday > 0
        ? ((takenToday / totalToday) * 100).round().clamp(0, 100)
        : summary.adherencePercent;
    final progress = (displayPct / 100).clamp(0.0, 1.0);
    final goodStreak = summary.missedCount == 0 && (takenToday > 0 || totalToday == 0);

    return Card(
      key: const Key('ai_recovery_progress_card'),
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: goodStreak
              ? const Color(0xFF86EFAC)
              : const Color(0xFFFCD34D),
          width: 1.2,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.auto_awesome_rounded,
                  color: goodStreak
                      ? const Color(0xFF15803D)
                      : const Color(0xFFB45309),
                  size: 18,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    "Today's Progress & Course Info",
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ),
                Container(
                  key: const Key('recovery_progress_percent_badge'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: goodStreak
                        ? const Color(0xFF15803D)
                        : const Color(0xFFB45309),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '$displayPct%',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 6,
                backgroundColor: const Color(0xFFE2E8F0),
                valueColor: AlwaysStoppedAnimation(
                  goodStreak
                      ? const Color(0xFF16A34A)
                      : const Color(0xFFD97706),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              summary.guidanceMessage,
              style: const TextStyle(
                fontSize: 12.5,
                height: 1.35,
                fontWeight: FontWeight.w500,
                color: Color(0xFF334155),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPeriodGroupHeader(String group) {
    IconData icon;
    Color accent;
    switch (group) {
      case 'Morning':
        icon = Icons.wb_twilight_rounded;
        accent = const Color(0xFFD97706);
        break;
      case 'Afternoon':
        icon = Icons.wb_sunny_rounded;
        accent = const Color(0xFF2563EB);
        break;
      default:
        icon = Icons.nights_stay_rounded;
        accent = const Color(0xFF4F46E5);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Row(
        children: [
          Icon(icon, size: 19, color: accent),
          const SizedBox(width: 8),
          Text(
            group,
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w900,
              color: accent,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSourceBadge(Map<String, dynamic> dose) {
    final rawSource =
        (dose['reminder_source'] ?? dose['source'] ?? 'patient')
            .toString()
            .toLowerCase();
    final isDoctor = rawSource == 'doctor';
    final rawDocName = (dose['doctor_name'] ?? '').toString().trim();
    final docDisplay =
        MedicationReminder.formatDoctorName(rawDocName, fallback: 'Doctor');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: isDoctor ? const Color(0xFFDBEAFE) : const Color(0xFFCCFBF1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isDoctor ? Icons.verified_user_rounded : Icons.person_outline_rounded,
            size: 13,
            color: isDoctor ? const Color(0xFF1D4ED8) : const Color(0xFF0F766E),
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              isDoctor ? 'Prescribed by $docDisplay' : 'Added by You',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: isDoctor
                    ? const Color(0xFF1D4ED8)
                    : const Color(0xFF0F766E),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDoseCard(Map<String, dynamic> dose) {
    final doseId = (dose['id'] ?? '').toString();
    final medName =
        (dose['medicine_name'] ?? dose['name'] ?? 'Prescribed Medicine')
            .toString();
    final dosage = (dose['dosage'] ?? '1 tablet').toString();
    final meal =
        (dose['meal_instruction'] ?? dose['instructions'] ?? 'After food')
            .toString();
    final timeStr = _formatTimeLabel(
      dose['time_hhmm']?.toString() ?? dose['scheduled_time']?.toString(),
    );
    final status = (dose['status'] ?? 'pending').toString().toLowerCase();
    final isPaused = dose['is_reminder_active'] == false;
    final reminderObj = dose['_reminder'] is MedicationReminder
        ? dose['_reminder'] as MedicationReminder
        : null;

    final isTaken = status == 'taken';
    final isMissed = status == 'missed' ||
        status == 'skipped' ||
        status == 'not_taken' ||
        status == 'unconfirmed';
    final isCompleted = isTaken || isMissed;
    final isPendingUndo = _pendingDoseId == doseId;

    return Card(
      key: Key('dose_card_$doseId'),
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      elevation: 0,
      color: isPaused ? const Color(0xFFF8FAFC) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: isTaken
              ? const Color(0xFF86EFAC)
              : isMissed
                  ? const Color(0xFFFCA5A5)
                  : const Color(0xFFCBD5E1),
          width: 1.4,
        ),
      ),
      child: InkWell(
        key: Key('dose_card_tap_$doseId'),
        borderRadius: BorderRadius.circular(18),
        onTap: () => _openMedicineDayByDaySheet(dose),
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
            Row(
              children: [
                Flexible(
                  child: Container(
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
                          size: 15,
                          color: Color(0xFF1D4ED8),
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            timeStr,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF1E3A8A),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (isPaused) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE2E8F0),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text(
                      'PAUSED',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF475569),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                const Spacer(),
                _buildStatusChip(status),
              ],
            ),
            if (reminderObj != null) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    avatar: Icon(
                      reminderObj.isActive
                          ? Icons.pause_circle_outline_rounded
                          : Icons.play_circle_outline_rounded,
                      size: 16,
                      color: const Color(0xFF475569),
                    ),
                    label: Text(
                      reminderObj.isActive ? 'Pause' : 'Resume',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    onPressed: () => _toggleReminderPaused(reminderObj),
                  ),
                  if (!reminderObj.isDoctorPrescribed)
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      avatar: const Icon(
                        Icons.edit_outlined,
                        size: 16,
                        color: Color(0xFF475569),
                      ),
                      label: const Text(
                        'Edit',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      onPressed: () => _showAddOrEditReminderSheet(
                        existingReminder: reminderObj,
                      ),
                    ),
                  if (reminderObj.isActive)
                    ActionChip(
                      key: Key('soft_remove_reminder_btn_${reminderObj.id}'),
                      visualDensity: VisualDensity.compact,
                      avatar: const Icon(
                        Icons.remove_circle_outline,
                        size: 16,
                        color: Color(0xFFB45309),
                      ),
                      label: const Text(
                        'Remove',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFFB45309),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      onPressed: () => _confirmAndSoftRemoveReminder(reminderObj),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            Text(
              medName,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w900,
                color: isPaused
                    ? const Color(0xFF64748B)
                    : const Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '$dosage • $meal',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF475569),
                  ),
                ),
                _buildSourceBadge(dose),
              ],
            ),
            const SizedBox(height: 13),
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
                          ? 'Saving Taken in $_pendingSecondsLeft s...'
                          : 'Logging Missed & alerting caretaker in $_pendingSecondsLeft s...',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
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
                padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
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
                      size: 19,
                      color: isTaken
                          ? const Color(0xFF166534)
                          : const Color(0xFF991B1B),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        isTaken
                            ? 'TAKEN • Logged Permanently'
                            : 'MISSED • Caretaker Alerted',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 13,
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
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: OutlinedButton.icon(
                        key: Key('dose_not_taken_btn_$doseId'),
                        onPressed: () => _queueDoseAction(dose, 'missed'),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: const Color(0xFFFEF2F2),
                          foregroundColor: const Color(0xFFB91C1C),
                          side: const BorderSide(
                            color: Color(0xFFDC2626),
                            width: 1.5,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        icon: const Icon(Icons.close_rounded, size: 19),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'NOT TAKEN',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: ElevatedButton.icon(
                        key: Key('dose_taken_btn_$doseId'),
                        onPressed: () => _queueDoseAction(dose, 'taken'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF15803D),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        icon: const Icon(Icons.check_rounded, size: 19),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'Mark Taken',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w900,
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
      ),
    );
  }

  Widget _buildStatusChip(String status) {
    Color bg;
    Color fg;
    String text;

    switch (status) {
      case 'taken':
        bg = const Color(0xFFDCFCE7);
        fg = const Color(0xFF166534);
        text = 'Taken';
        break;
      case 'skipped':
      case 'missed':
      case 'not_taken':
      case 'unconfirmed':
        bg = const Color(0xFFFEE2E2);
        fg = const Color(0xFF991B1B);
        text = 'Missed';
        break;
      default:
        bg = const Color(0xFFFEF3C7);
        fg = const Color(0xFF92400E);
        text = 'Pending';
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
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  List<Widget> _buildGroupedDoseWidgets() {
    const order = ['Morning', 'Afternoon', 'Evening / Night'];
    final buckets = <String, List<Map<String, dynamic>>>{
      'Morning': [],
      'Afternoon': [],
      'Evening / Night': [],
    };
    for (final d in _doses) {
      final group = _periodGroupForDose(d);
      buckets.putIfAbsent(group, () => []).add(d);
    }

    final widgets = <Widget>[];
    for (final group in order) {
      final items = buckets[group] ?? const [];
      if (items.isEmpty) continue;
      items.sort((a, b) => _hhmmForDose(a).compareTo(_hhmmForDose(b)));
      widgets.add(_buildPeriodGroupHeader(group));
      widgets.addAll(items.map(_buildDoseCard));
    }
    return widgets;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Medicine Tracker'),
        actions: [
          IconButton(
            key: const Key('add_medicine_appbar_btn'),
            tooltip: 'Add Reminder',
            icon: const Icon(Icons.add_alarm_rounded),
            onPressed: () => _showAddOrEditReminderSheet(),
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
        backgroundColor: AppColors.primaryBlue,
        foregroundColor: Colors.white,
        onPressed: () => _showAddOrEditReminderSheet(),
        icon: const Icon(Icons.add_rounded),
        label: const Text(
          'Add Reminder',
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
                            padding: const EdgeInsets.only(bottom: 160),
                            children: [
                              if (_showPermissionCard)
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(16, 14, 16, 0),
                                  child: NotificationPermissionCard(
                                    requesting: _requestingPermission,
                                    permissionDenied: _permissionDenied,
                                    exactAlarmsDisabled: _exactAlarmsDisabled,
                                    onAllow: _allowReminders,
                                    onOpenSettings: _openNotificationSettings,
                                    onDismiss: () {
                                      NotificationService.instance
                                          .snoozePermissionCard();
                                      setState(
                                        () => _showPermissionCard = false,
                                      );
                                    },
                                  ),
                                ),
                              _buildFiveStatSummaryStrip(),
                              _buildTodayProgressHeader(),
                              _buildRecoveryProgressCard(),
                              if (_doses.isEmpty)
                                _buildEmptyState()
                              else
                                ..._buildGroupedDoseWidgets(),
                              if (_completedReminders.isNotEmpty)
                                _buildCompletedCoursesSection(),
                              if (_pausedReminders.isNotEmpty)
                                _buildPausedArchivedSection(),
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

  Widget _buildCompletedCoursesSection() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Card(
        key: const Key('completed_courses_section'),
        elevation: 0,
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFFCBD5E1)),
        ),
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            key: const Key('completed_courses_tile'),
            initiallyExpanded: false,
            leading: const Icon(
              Icons.task_alt_rounded,
              color: Color(0xFF15803D),
            ),
            title: Text(
              'Completed Courses (${_completedReminders.length})',
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: Color(0xFF334155),
              ),
            ),
            subtitle: const Text(
              'Finished fixed-day courses — no more daily alerts',
              style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
            ),
            children: _completedReminders.map((rem) {
              final endLabel = rem.endDate != null
                  ? MedicationReminder.formatIstDate(rem.endDate!)
                  : 'Finished';
              return ListTile(
                key: Key('completed_reminder_${rem.id}'),
                title: Text(
                  rem.medicineName,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF334155),
                  ),
                ),
                subtitle: Text(
                  '${rem.dosage} • ${rem.mealInstruction}\nEnded: $endLabel',
                  style: const TextStyle(fontSize: 12),
                ),
                isThreeLine: true,
                trailing: const Chip(
                  label: Text(
                    'Done',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF166534),
                    ),
                  ),
                  backgroundColor: Color(0xFFDCFCE7),
                  side: BorderSide.none,
                ),
              );
            }).toList(),
          ),
        ),
      ),
    );
  }

  Widget _buildPausedArchivedSection() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Card(
        key: const Key('paused_archived_section'),
        elevation: 0,
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            key: const Key('paused_archived_tile'),
            initiallyExpanded: false,
            leading: const Icon(
              Icons.pause_circle_outline_rounded,
              color: Color(0xFF64748B),
            ),
            title: Text(
              'Paused / Archived (${_pausedReminders.length})',
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: Color(0xFF334155),
              ),
            ),
            subtitle: const Text(
              'Alarms & missed-dose alerts are stopped for these',
              style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
            ),
            children: _pausedReminders.map((rem) {
              final timesLabel = rem.reminderTimes
                  .map((t) => MedicationReminder.formatTime12h(t))
                  .join(', ');
              return ListTile(
                key: Key('paused_reminder_${rem.id}'),
                title: Text(
                  rem.medicineName,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF475569),
                  ),
                ),
                subtitle: Text(
                  '${rem.dosage} • ${rem.mealInstruction}\n$timesLabel',
                  style: const TextStyle(fontSize: 12),
                ),
                isThreeLine: true,
                trailing: TextButton.icon(
                  key: Key('resume_reminder_${rem.id}'),
                  onPressed: () => _toggleReminderPaused(rem),
                  icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
                  label: const Text('Resume'),
                ),
              );
            }).toList(),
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
              color: Color(0xFFDBEAFE),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.medication_outlined,
              size: 36,
              color: AppColors.primaryBlue,
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'No Reminders Scheduled Yet',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          const Text(
            'Medicines prescribed by your doctor or reminders you add yourself will appear here grouped by Morning, Afternoon, and Evening / Night.',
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
                onPressed: () => _showAddOrEditReminderSheet(),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add Reminder'),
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

class _AddReminderBottomSheet extends StatefulWidget {
  final MedicationReminder? existingReminder;
  final String initialContactName;
  final String initialContactPhone;
  final List<Map<String, dynamic>> availableContacts;
  final MedicationReminderRepository reminderRepo;
  final Future<void> Function() onSavedRemote;
  final void Function({
    required String medicineName,
    required String dosage,
    required String mealInstruction,
    required List<String> reminderTimes,
    required DateTime startDate,
    DateTime? endDate,
    required String contactName,
    required String contactPhone,
  }) onSavedLocal;

  const _AddReminderBottomSheet({
    this.existingReminder,
    required this.initialContactName,
    required this.initialContactPhone,
    this.availableContacts = const [],
    required this.reminderRepo,
    required this.onSavedRemote,
    required this.onSavedLocal,
  });

  @override
  State<_AddReminderBottomSheet> createState() =>
      _AddReminderBottomSheetState();
}

class _AddReminderBottomSheetState extends State<_AddReminderBottomSheet> {
  late final TextEditingController _medCtrl;
  late final TextEditingController _dosageCtrl;
  late final TextEditingController _durationCtrl;
  late final TextEditingController _contactNameCtrl;
  late final TextEditingController _contactPhoneCtrl;

  String _mealInstruction = 'After food';
  late DateTime _startDate;
  DateTime? _endDate;
  late List<String> _reminderTimes;
  late double _doseQuantity;
  late String _doseUnit;
  double _doseStep = 0.5;
  late int _durationDays;
  bool _saving = false;

  static const _presetTimes = [
    (label: 'Morning', hhmm: '09:00'),
    (label: 'Afternoon', hhmm: '14:00'),
    (label: 'Night', hhmm: '21:00'),
  ];

  @override
  void initState() {
    super.initState();
    final existing = widget.existingReminder;
    final now = DateTime.now();
    _medCtrl = TextEditingController(text: existing?.medicineName ?? '');
    final initialDosage = existing?.dosage ?? '1 tablet';
    _dosageCtrl = TextEditingController(text: initialDosage);
    final parsedDose = SimpleDoseQuantityStepper.parseDoseText(initialDosage);
    _doseQuantity = parsedDose.quantity;
    _doseUnit = parsedDose.unit;
    _mealInstruction = existing?.mealInstruction ?? 'After food';
    _startDate =
        existing?.startDate ?? DateTime(now.year, now.month, now.day);
    _endDate = existing?.endDate ?? _startDate.add(const Duration(days: 4));
    final initialDays = _endDate != null
        ? (_endDate!.difference(_startDate).inDays + 1).clamp(1, 180)
        : 5;
    _durationDays = initialDays;
    _durationCtrl = TextEditingController(
      text: initialDays == 1 ? '1 Day' : '$initialDays Days',
    );
    _reminderTimes = existing != null && existing.reminderTimes.isNotEmpty
        ? List<String>.from(existing.reminderTimes)
        : <String>['09:30', '19:30'];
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

  Future<void> _pickDate({required bool isStart}) async {
    final initial = isStart ? _startDate : (_endDate ?? _startDate);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2024),
      lastDate: DateTime.now().add(const Duration(days: 365 * 2)),
    );
    if (picked == null) return;
    setState(() {
      if (isStart) {
        _startDate = picked;
        if (_endDate != null && _endDate!.isBefore(picked)) {
          _endDate = picked;
        }
      } else {
        _endDate = picked;
      }
      if (_endDate != null) {
        final days = (_endDate!.difference(_startDate).inDays + 1).clamp(1, 180);
        _durationDays = days;
        _durationCtrl.text = days == 1 ? '1 Day' : '$days Days';
      }
    });
  }

  Future<void> _pickCustomTime() async {
    final initial = _reminderTimes.isNotEmpty ? _reminderTimes.last : '09:30';
    final hhmm = await showSimpleAmPmTimeWheelSheet(
      context,
      initialHhmm: initial,
    );
    if (hhmm == null) return;
    setState(() {
      if (!_reminderTimes.contains(hhmm)) {
        _reminderTimes = [..._reminderTimes, hhmm]..sort();
      }
    });
  }

  void _togglePresetTime(String hhmm) {
    setState(() {
      if (_reminderTimes.contains(hhmm)) {
        if (_reminderTimes.length > 1) _reminderTimes.remove(hhmm);
      } else {
        _reminderTimes = [..._reminderTimes, hhmm]..sort();
      }
    });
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

    final dosage =
        _dosageCtrl.text.trim().isEmpty ? '1 tablet' : _dosageCtrl.text.trim();
    final contactName = _contactNameCtrl.text.trim();
    final contactPhone = _contactPhoneCtrl.text.trim();

    // Sync typed duration text (e.g., "10 Days") into effective end_date
    DateTime? effectiveEndDate = _endDate;
    final typedDays =
        MedicationReminderScreen.parseDurationDays(_durationCtrl.text);
    if (typedDays != null) {
      final startOnly =
          DateTime(_startDate.year, _startDate.month, _startDate.day);
      effectiveEndDate = startOnly.add(Duration(days: typedDays - 1));
    }

    var savedRemote = false;
    String? saveError;
    try {
      final client = Supabase.instance.client;
      final user = client.auth.currentUser;
      if (user != null) {
        if (widget.existingReminder != null) {
          await widget.reminderRepo.updateReminder(
            widget.existingReminder!.id,
            {
              'medicine_name': medName,
              'dosage': dosage,
              'meal_instruction': _mealInstruction,
              'reminder_times': _reminderTimes,
              'start_date': MedicationReminder.formatDateIso(_startDate),
              'end_date': effectiveEndDate != null
                  ? MedicationReminder.formatDateIso(effectiveEndDate)
                  : null,
            },
          );
        } else {
          await widget.reminderRepo.createReminder(
            patientId: user.id,
            addedByUserId: user.id,
            source: 'patient',
            medicineName: medName,
            dosage: dosage,
            mealInstruction: _mealInstruction,
            reminderTimes: _reminderTimes,
            startDate: _startDate,
            endDate: effectiveEndDate,
          );
        }

        if (MedicationReminderScreen.shouldInsertEmergencyContact(
          name: contactName,
          phone: contactPhone,
          initialName: widget.initialContactName,
          initialPhone: widget.initialContactPhone,
        )) {
          final normalizedContactPhone =
              PhoneUtils.normalizePhoneIn(contactPhone) ?? contactPhone;
          try {
            await client.from('emergency_contacts').insert({
              'patient_id': user.id,
              'name': contactName,
              'relationship': 'Caretaker',
              'phone': normalizedContactPhone,
              'phone_normalized': normalizedContactPhone,
              'notify_on_missed_dose': true,
            });
          } catch (_) {}
        }

        await NotificationService.instance.syncAndRescheduleReminders(user.id);
        savedRemote = true;
      }
    } catch (e) {
      saveError = e.toString();
    }

    if (!savedRemote) {
      widget.onSavedLocal(
        medicineName: medName,
        dosage: dosage,
        mealInstruction: _mealInstruction,
        reminderTimes: List<String>.from(_reminderTimes),
        startDate: _startDate,
        endDate: effectiveEndDate,
        contactName: contactName,
        contactPhone: contactPhone,
      );

      User? currentUser;
      try {
        currentUser = Supabase.instance.client.auth.currentUser;
      } catch (_) {
        currentUser = null;
      }
      final ownerId =
          currentUser?.id ?? widget.existingReminder?.patientId ?? 'offline';
      final clientId = widget.existingReminder?.id ??
          OfflineSyncService.generateUuidV4();
      final offlineReminder = MedicationReminder(
        id: clientId,
        patientId: ownerId,
        addedByUserId: ownerId,
        source: widget.existingReminder?.source ?? 'patient',
        medicineName: medName,
        dosage: dosage,
        mealInstruction: _mealInstruction,
        reminderTimes: List<String>.from(_reminderTimes),
        startDate: _startDate,
        endDate: effectiveEndDate,
      );

      if (currentUser != null) {
        unawaited(
          OfflineSyncService.instance.queueUpsertReminder(
            userId: currentUser.id,
            reminder: offlineReminder,
            isNew: widget.existingReminder == null,
          ),
        );
      } else {
        // Merge into local offline cache without blocking sheet close
        unawaited(
          NotificationService.instance
              .upsertCachedReminderAndReschedule(offlineReminder),
        );
      }
    }

    if (mounted) {
      if (!savedRemote && saveError != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFFB45309),
            content: Text(
              'Could not save online. Kept locally for now: $saveError',
            ),
          ),
        );
      }
      Navigator.pop(context);
    }
    if (savedRemote) await widget.onSavedRemote();
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.existingReminder != null;
    final customTimes = _reminderTimes
        .where((t) => !_presetTimes.any((p) => p.hhmm == t))
        .toList();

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
            Text(
              isEditing ? 'Edit Medicine Reminder' : 'Add Medicine Reminder',
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 4),
            const Text(
              'Works offline with exact daily alarms and private lock-screen text.',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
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
            const SizedBox(height: 12),
            SimpleDoseQuantityStepper(
              quantity: _doseQuantity,
              unit: _doseUnit,
              step: _doseStep,
              onStepChanged: (s) => setState(() => _doseStep = s),
              onQuantityChanged: (q) => setState(() {
                _doseQuantity = q;
                _dosageCtrl.text =
                    SimpleDoseQuantityStepper.formatDoseSummary(q, _doseUnit);
              }),
              onUnitChanged: (u) => setState(() {
                _doseUnit = u;
                _dosageCtrl.text = SimpleDoseQuantityStepper.formatDoseSummary(
                  _doseQuantity,
                  u,
                );
              }),
            ),
            const SizedBox(height: 10),
            SimpleDaysStepperWheel(
              days: _durationDays,
              startDate: _startDate,
              onChanged: (d) => setState(() {
                _durationDays = d;
                _durationCtrl.text = d == 1 ? '1 Day' : '$d Days';
                _endDate = DateTime(
                  _startDate.year,
                  _startDate.month,
                  _startDate.day,
                ).add(Duration(days: d - 1));
              }),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('patient_add_med_dosage_field'),
                    controller: _dosageCtrl,
                    onChanged: (v) {
                      final parsed = SimpleDoseQuantityStepper.parseDoseText(v);
                      setState(() {
                        _doseQuantity = parsed.quantity;
                        _doseUnit = parsed.unit;
                      });
                    },
                    decoration: const InputDecoration(
                      labelText: 'Dosage',
                      hintText: '1 tablet / 5 ml',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const Key('patient_add_med_duration_field'),
                    controller: _durationCtrl,
                    onChanged: (v) {
                      final days = MedicationReminderScreen.parseDurationDays(v);
                      if (days != null && days >= 1 && days <= 180) {
                        setState(() {
                          _durationDays = days;
                          _endDate = DateTime(
                            _startDate.year,
                            _startDate.month,
                            _startDate.day,
                          ).add(Duration(days: days - 1));
                        });
                      }
                    },
                    decoration: const InputDecoration(
                      labelText: 'Duration',
                      hintText: '5 Days',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SimpleFoodTimingPills(
              value: _mealInstruction,
              onChanged: (meal) => setState(() => _mealInstruction = meal),
              keyPrefix: 'patient_food_timing_',
            ),
            const SizedBox(height: 12),
            const Text(
              'Daily Reminder Times',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final preset in _presetTimes)
                  FilterChip(
                    label: Text(
                      '${preset.label} (${MedicationReminder.formatTime12h(preset.hhmm)})',
                      style: const TextStyle(fontSize: 12),
                    ),
                    selected: _reminderTimes.contains(preset.hhmm),
                    onSelected: (_) => _togglePresetTime(preset.hhmm),
                  ),
                for (final ct in customTimes)
                  InputChip(
                    label: Text(
                      MedicationReminder.formatTime12h(ct),
                      style: const TextStyle(fontSize: 12),
                    ),
                    onDeleted: _reminderTimes.length > 1
                        ? () => setState(() => _reminderTimes.remove(ct))
                        : null,
                  ),
                ActionChip(
                  key: const Key('patient_add_custom_time_btn'),
                  avatar: const Icon(Icons.add_alarm_rounded, size: 16),
                  label: const Text('Add Time', style: TextStyle(fontSize: 12)),
                  onPressed: _pickCustomTime,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickDate(isStart: true),
                    icon: const Icon(Icons.date_range_rounded, size: 16),
                    label: Text(
                      'Start: ${MedicationReminder.formatDateIso(_startDate)}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickDate(isStart: false),
                    icon: const Icon(Icons.event_rounded, size: 16),
                    label: Text(
                      _endDate != null
                          ? 'End: ${MedicationReminder.formatDateIso(_endDate!)}'
                          : 'End: Ongoing',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text(
              'Caretaker (for missed-dose alerts)',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            if (widget.availableContacts.isNotEmpty) ...[
              Wrap(
                key: const Key('inline_caretaker_picker'),
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final c in widget.availableContacts)
                    ChoiceChip(
                      label: Text(
                        '${(c['name'] ?? 'Caretaker').toString()} (${(c['phone'] ?? '').toString()})',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      selected: _contactPhoneCtrl.text.trim() ==
                          (c['phone'] ?? '').toString().trim(),
                      onSelected: (_) => setState(() {
                        _contactNameCtrl.text = (c['name'] ?? '').toString();
                        _contactPhoneCtrl.text = (c['phone'] ?? '').toString();
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 6),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('add_another_caretaker_btn'),
                onPressed: () =>
                    Navigator.pushNamed(context, '/patient/emergency'),
                icon: const Icon(Icons.person_add_alt_1_rounded, size: 17),
                label: const Text('Add another caretaker'),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('patient_add_med_caretaker_name'),
                    controller: _contactNameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Contact Name',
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
                      labelText: 'Contact Phone',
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
                backgroundColor: AppColors.primaryBlue,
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
                  : const Icon(Icons.alarm_add_rounded),
              label: Text(
                isEditing ? 'Save Changes' : 'Save Reminder',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
