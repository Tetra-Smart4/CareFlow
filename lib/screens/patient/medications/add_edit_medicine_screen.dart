import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/utils/phone_utils.dart';
import '../../../data/local/careflow_local_db.dart';
import '../../../models/medication_reminder.dart';
import '../../../repositories/emergency_repository.dart';
import '../../../repositories/medication_reminder_repository.dart';
import '../../../services/notification_service.dart';
import '../../../services/offline_sync_service.dart';

/// Compact, dropdown-first Add / Edit Medicine & Medicine Reminder page.
///
/// Exact top-to-bottom layout:
///   1. Medicine Name (single required text input)
///   2. Medicine Type & How Much Each Time (compact single row, two dropdowns)
///   3. How Many Days (compact numeric input with Up / Down arrow stepper, min=1)
///   4. Frequency / Schedule (single dropdown)
///   5. Daily Reminder Timings (compact dropdown rows) + Meal Timing dropdown
///   6. Caretaker (optional dropdown: None / existing contact / Add new...)
///   7. Primary "Save Medicine" button (with inline validation & loading state)
class AddEditMedicineScreen extends StatefulWidget {
  final MedicationReminder? existingReminder;
  final List<Map<String, dynamic>> availableContacts;
  final MedicationReminderRepository? reminderRepo;
  final DateTime? nowOverrideForTesting;

  /// Optional test hook invoked on save instead of Supabase.
  final Future<void> Function(Map<String, dynamic> payload)? onSaveForTesting;

  /// Optional test hook invoked when toggling Pause/Resume in Edit mode.
  final Future<void> Function(MedicationReminder reminder, bool nextIsActive)?
      onTogglePauseForTesting;

  /// Optional test hook invoked when confirming Delete in Edit mode.
  final Future<void> Function(MedicationReminder reminder)? onDeleteForTesting;

  const AddEditMedicineScreen({
    super.key,
    this.existingReminder,
    this.availableContacts = const [],
    this.reminderRepo,
    this.nowOverrideForTesting,
    this.onSaveForTesting,
    this.onTogglePauseForTesting,
    this.onDeleteForTesting,
  });

  @override
  State<AddEditMedicineScreen> createState() => _AddEditMedicineScreenState();
}

class _AddEditMedicineScreenState extends State<AddEditMedicineScreen> {
  static const String _kCaretakerNone = '__none__';
  static const String _kCaretakerNew = '__new__';
  static const String _kCustomTime = '__custom__';

  static const List<String> _kMonthsShort = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  final _formKey = GlobalKey<FormState>();
  late final MedicationReminderRepository _reminderRepo;
  final EmergencyRepository _emergencyRepo = EmergencyRepository();

  late final TextEditingController _nameCtrl;
  late final TextEditingController _daysCtrl;
  late final TextEditingController _newCaretakerNameCtrl;
  late final TextEditingController _newCaretakerPhoneCtrl;

  late String _selectedType;
  late String _selectedAmount;
  late int _days;
  late DateTime _startDate;
  late String _frequency;
  late List<String> _selectedTimes;
  late String _mealTiming;

  List<Map<String, dynamic>> _contacts = [];
  String _selectedCaretakerKey = _kCaretakerNone;

  bool _saving = false;
  bool _actionBusy = false;
  bool _isActive = true;
  String? _formError;
  String? _daysError;

  bool get _isEditing => widget.existingReminder != null;

  @override
  void initState() {
    super.initState();
    _reminderRepo = widget.reminderRepo ?? MedicationReminderRepository();
    _contacts = widget.availableContacts
        .map((c) => Map<String, dynamic>.from(c))
        .toList();

    final existing = widget.existingReminder;
    final todayIst = MedicationReminder.istToday(
      override: widget.nowOverrideForTesting,
    );

    _nameCtrl = TextEditingController(text: existing?.medicineName ?? '');
    _newCaretakerNameCtrl = TextEditingController();
    _newCaretakerPhoneCtrl = TextEditingController();

    if (existing != null) {
      final parsed = MedicationReminder.parseDosageToTypeAndAmount(
        existing.dosage,
        medicineType: existing.medicineType,
      );
      _selectedType = parsed.type;
      _selectedAmount = parsed.amount;
      _startDate = DateTime(
        existing.startDate.year,
        existing.startDate.month,
        existing.startDate.day,
      );
      if (existing.endDate != null) {
        final endOnly = DateTime(
          existing.endDate!.year,
          existing.endDate!.month,
          existing.endDate!.day,
        );
        _days = (endOnly.difference(_startDate).inDays + 1).clamp(1, 365);
      } else {
        _days = 30;
      }
      _selectedTimes = existing.reminderTimes.isNotEmpty
          ? List<String>.from(existing.reminderTimes)
          : <String>['09:00'];
      final savedFreq = existing.frequency?.trim() ?? '';
      _frequency = MedicationReminder.frequencyOptions.contains(savedFreq)
          ? savedFreq
          : MedicationReminder.frequencyForTimesCount(_selectedTimes.length);
      _alignTimesCountToFrequency(useDefaultsIfEmpty: false);
      _mealTiming = MedicationReminder.normalizeMealTiming(
        existing.mealInstruction,
      );
      _isActive = existing.isActive;

      // Pre-select linked caretaker if present in contacts list
      final savedContactId = existing.caretakerContactId?.trim() ?? '';
      if (savedContactId.isNotEmpty) {
        final match = _contacts.any(
          (c) => (c['id'] ?? '').toString() == savedContactId,
        );
        if (match) _selectedCaretakerKey = savedContactId;
      }
    } else {
      _selectedType = 'Tablet';
      _selectedAmount = '1';
      _startDate = todayIst;
      _days = 5;
      _frequency = 'Twice daily';
      _selectedTimes = List<String>.from(
        MedicationReminder.defaultTimesForFrequency(_frequency),
      );
      _mealTiming = 'After food';
      _isActive = true;
    }

    _daysCtrl = TextEditingController(text: '$_days');

    // If opened directly without pre-loaded contacts, load saved contacts cleanly.
    if (_contacts.isEmpty && widget.onSaveForTesting == null) {
      unawaited(_loadContactsIfAvailable());
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _daysCtrl.dispose();
    _newCaretakerNameCtrl.dispose();
    _newCaretakerPhoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadContactsIfAvailable() async {
    User? user;
    try {
      user = Supabase.instance.client.auth.currentUser;
    } catch (_) {
      return;
    }
    if (user == null) return;

    try {
      final db = await CareFlowLocalDb.getInstance();
      final cached = await db.getEmergencyContacts(user.id);
      if (cached.isNotEmpty && mounted) {
        setState(() {
          _contacts = cached;
          _matchSavedCaretaker();
        });
      }
    } catch (_) {}

    if (!OfflineSyncService.instance.isOnline.value) return;

    try {
      final remote = await _emergencyRepo
          .list(patientId: user.id)
          .timeout(OfflineSyncService.networkTimeout);
      if (remote.isNotEmpty && mounted) {
        setState(() {
          _contacts = remote;
          _matchSavedCaretaker();
        });
        try {
          final db = await CareFlowLocalDb.getInstance();
          await db.upsertEmergencyContacts(user.id, remote);
        } catch (_) {}
      }
    } catch (_) {}
  }

  void _matchSavedCaretaker() {
    final savedId = widget.existingReminder?.caretakerContactId?.trim() ?? '';
    if (savedId.isEmpty) return;
    if (_contacts.any((c) => _contactKey(c) == savedId)) {
      _selectedCaretakerKey = savedId;
    }
  }

  String _contactKey(Map<String, dynamic> contact) {
    final id = (contact['id'] ?? '').toString().trim();
    if (id.isNotEmpty) return id;
    return 'phone:${(contact['phone'] ?? '').toString().trim()}';
  }

  DateTime get _computedEndDate {
    final startOnly = DateTime(
      _startDate.year,
      _startDate.month,
      _startDate.day,
    );
    final safeDays = _days.clamp(1, 365);
    return startOnly.add(Duration(days: safeDays - 1));
  }

  String _formatDateShort(DateTime d, {bool includeYear = false}) {
    final day = d.day.toString().padLeft(2, '0');
    final mon = _kMonthsShort[d.month - 1];
    return includeYear ? '$day $mon ${d.year}' : '$day $mon';
  }

  String get _dateRangePreview {
    final end = _computedEndDate;
    final startStr = _formatDateShort(
      _startDate,
      includeYear: _startDate.year != end.year,
    );
    final endStr = _formatDateShort(end, includeYear: true);
    return '$startStr \u2192 $endStr';
  }

  void _alignTimesCountToFrequency({bool useDefaultsIfEmpty = true}) {
    final needed = MedicationReminder.countForFrequency(_frequency);
    final defaults = MedicationReminder.defaultTimesForFrequency(_frequency);
    final next = <String>[];
    for (var i = 0; i < needed; i++) {
      if (i < _selectedTimes.length) {
        next.add(_selectedTimes[i]);
      } else if (i < defaults.length && useDefaultsIfEmpty) {
        next.add(defaults[i]);
      } else {
        next.add(defaults.isNotEmpty ? defaults.last : '09:00');
      }
    }
    _selectedTimes = next;
  }

  void _onTypeChanged(String? nextType) {
    if (nextType == null || nextType == _selectedType) return;
    setState(() {
      _selectedType = nextType;
      _selectedAmount = MedicationReminder.defaultAmountForType(nextType);
    });
  }

  void _onFrequencyChanged(String? nextFreq) {
    if (nextFreq == null || nextFreq == _frequency) return;
    setState(() {
      _frequency = nextFreq;
      _alignTimesCountToFrequency(useDefaultsIfEmpty: true);
    });
  }

  void _setDays(int next) {
    final clamped = next.clamp(1, 365);
    setState(() {
      _days = clamped;
      _daysError = null;
      _daysCtrl.text = '$clamped';
      _daysCtrl.selection = TextSelection.fromPosition(
        TextPosition(offset: _daysCtrl.text.length),
      );
    });
  }

  void _onDaysTextChanged(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) {
      setState(() => _daysError = 'Enter at least 1 day.');
      return;
    }
    final parsed = int.tryParse(clean);
    if (parsed == null || parsed < 1) {
      setState(() => _daysError = 'Minimum 1 day.');
      return;
    }
    if (parsed > 365) {
      setState(() {
        _days = 365;
        _daysError = 'Maximum 365 days.';
      });
      return;
    }
    setState(() {
      _days = parsed;
      _daysError = null;
    });
  }

  Future<void> _onTimeSlotChanged(int index, String? value) async {
    if (value == null) return;
    if (value == _kCustomTime) {
      final current = MedicationReminder.parseHhmm(_selectedTimes[index]);
      final picked = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(hour: current.hour, minute: current.minute),
      );
      if (picked == null || !mounted) return;
      final hhmm =
          '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
      setState(() {
        _selectedTimes[index] = hhmm;
      });
      return;
    }
    setState(() {
      _selectedTimes[index] = value;
    });
  }

  List<String> _amountItems() {
    final items = List<String>.from(
      MedicationReminder.amountsForType(_selectedType),
    );
    if (!items.contains(_selectedAmount)) {
      items.insert(0, _selectedAmount);
    }
    return items;
  }

  List<String> _mealItems() {
    final items = List<String>.from(MedicationReminder.mealTimingOptions);
    if (!items.contains(_mealTiming)) {
      items.insert(0, _mealTiming);
    }
    return items;
  }

  List<DropdownMenuItem<String>> _timeItemsForSlot(String currentHhmm) {
    final norm = MedicationReminder.normalizeHhmm(currentHhmm) ?? '09:00';
    final times = List<String>.from(MedicationReminder.presetReminderTimes);
    if (!times.contains(norm)) {
      times.add(norm);
      times.sort();
    }
    return [
      for (final hhmm in times)
        DropdownMenuItem<String>(
          value: hhmm,
          child: Text(
            MedicationReminder.formatTime12h(hhmm, padHour: true),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      const DropdownMenuItem<String>(
        value: _kCustomTime,
        child: Text(
          'Custom time...',
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: AppColors.primaryBlue,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ];
  }

  Future<void> _submit() async {
    setState(() => _formError = null);

    final daysParsed = int.tryParse(_daysCtrl.text.trim());
    if (daysParsed == null || daysParsed < 1 || daysParsed > 365) {
      setState(() => _daysError = 'Enter 1 to 365 days.');
    }

    final valid = _formKey.currentState?.validate() ?? false;
    if (!valid || _daysError != null) return;

    final effectiveDays = daysParsed!.clamp(1, 365);
    final medName = _nameCtrl.text.trim();
    final dosage = MedicationReminder.formatDosage(
      _selectedType,
      _selectedAmount,
    );
    final startDate = DateTime(
      _startDate.year,
      _startDate.month,
      _startDate.day,
    );
    final endDate = startDate.add(Duration(days: effectiveDays - 1));
    final normalizedTimes = _selectedTimes
        .map(MedicationReminder.normalizeHhmm)
        .whereType<String>()
        .toSet()
        .toList()
      ..sort();
    final effectiveTimes =
        normalizedTimes.isNotEmpty ? normalizedTimes : <String>['09:00'];

    String? selectedCaretakerId;
    String? newCaretakerName;
    String? newCaretakerPhone;

    if (_selectedCaretakerKey == _kCaretakerNew) {
      newCaretakerName = _newCaretakerNameCtrl.text.trim();
      final rawPhone = _newCaretakerPhoneCtrl.text.trim();
      newCaretakerPhone = PhoneUtils.normalizePhoneIn(rawPhone) ?? rawPhone;
    } else if (_selectedCaretakerKey != _kCaretakerNone) {
      if (!_selectedCaretakerKey.startsWith('phone:')) {
        selectedCaretakerId = _selectedCaretakerKey;
      }
    }

    final payload = <String, dynamic>{
      if (_isEditing) 'id': widget.existingReminder!.id,
      'medicine_name': medName,
      'medicine_type': _selectedType.toLowerCase(),
      'dosage': dosage,
      'frequency': _frequency,
      'meal_instruction': _mealTiming,
      'reminder_times': effectiveTimes,
      'start_date': MedicationReminder.formatDateIso(startDate),
      'end_date': MedicationReminder.formatDateIso(endDate),
      'duration_days': effectiveDays,
      'caretaker_contact_id': selectedCaretakerId,
      if (newCaretakerName != null && newCaretakerName.isNotEmpty)
        'new_caretaker_name': newCaretakerName,
      if (newCaretakerPhone != null && newCaretakerPhone.isNotEmpty)
        'new_caretaker_phone': newCaretakerPhone,
      'is_active': _isActive,
    };

    setState(() => _saving = true);
    try {
      if (widget.onSaveForTesting != null) {
        await widget.onSaveForTesting!(payload);
        if (!mounted) return;
        Navigator.pop(context, payload);
        return;
      }

      User? user;
      try {
        user = Supabase.instance.client.auth.currentUser;
      } catch (_) {
        user = null;
      }
      if (user == null) {
        throw StateError('Please sign in to save medicine reminders.');
      }

      // 1. Save new caretaker or ensure selected caretaker receives missed-dose alerts.
      if (_selectedCaretakerKey == _kCaretakerNew &&
          newCaretakerName != null &&
          newCaretakerName.isNotEmpty &&
          newCaretakerPhone != null &&
          newCaretakerPhone.isNotEmpty &&
          OfflineSyncService.instance.isOnline.value) {
        final createdContact = await _emergencyRepo.create({
          'patient_id': user.id,
          'name': newCaretakerName,
          'relationship': 'Caretaker',
          'phone': newCaretakerPhone,
          'phone_normalized': newCaretakerPhone,
          'notify_on_missed_dose': true,
        });
        final createdId = (createdContact['id'] ?? '').toString().trim();
        if (createdId.isNotEmpty) {
          selectedCaretakerId = createdId;
          try {
            final db = await CareFlowLocalDb.getInstance();
            await db.upsertEmergencyContacts(user.id, [createdContact]);
          } catch (_) {}
        }
      } else if (selectedCaretakerId != null &&
          OfflineSyncService.instance.isOnline.value) {
        final matched = _contacts.where(
          (c) => (c['id'] ?? '').toString() == selectedCaretakerId,
        );
        if (matched.isNotEmpty &&
            matched.first['notify_on_missed_dose'] == false) {
          try {
            await _emergencyRepo.update(
              selectedCaretakerId,
              {'notify_on_missed_dose': true},
            );
          } catch (_) {}
        }
      }

      // 2. Save medicine reminder (online first, offline queue ONLY on network errors)
      MedicationReminder savedReminder;
      var savedOffline = false;

      if (!OfflineSyncService.instance.isOnline.value) {
        savedReminder = await _queueOfflineReminder(
          userId: user.id,
          medName: medName,
          dosage: dosage,
          startDate: startDate,
          endDate: endDate,
          effectiveTimes: effectiveTimes,
          caretakerId: selectedCaretakerId,
        );
        savedOffline = true;
      } else {
        try {
          if (_isEditing) {
            final updated = await _reminderRepo
                .updateReminder(
                  widget.existingReminder!.id,
                  {
                    'medicine_name': medName,
                    'medicine_type': _selectedType.toLowerCase(),
                    'dosage': dosage,
                    'frequency': _frequency,
                    'meal_instruction': _mealTiming,
                    'reminder_times': effectiveTimes,
                    'start_date': MedicationReminder.formatDateIso(startDate),
                    'end_date': MedicationReminder.formatDateIso(endDate),
                    'caretaker_contact_id': selectedCaretakerId,
                  },
                )
                .timeout(OfflineSyncService.networkTimeout);
            savedReminder = updated!;
          } else {
            savedReminder = await _reminderRepo
                .createReminder(
                  patientId: user.id,
                  addedByUserId: user.id,
                  source: 'patient',
                  medicineName: medName,
                  medicineType: _selectedType.toLowerCase(),
                  dosage: dosage,
                  frequency: _frequency,
                  mealInstruction: _mealTiming,
                  reminderTimes: effectiveTimes,
                  startDate: startDate,
                  endDate: endDate,
                  caretakerContactId: selectedCaretakerId,
                )
                .timeout(OfflineSyncService.networkTimeout);
          }

          try {
            final db = await CareFlowLocalDb.getInstance();
            await db.upsertReminders(
              user.id,
              [savedReminder.toJson()],
              isPendingSync: false,
              preservePending: false,
            );
          } catch (_) {}
          unawaited(
            NotificationService.instance
                .upsertCachedReminderAndReschedule(savedReminder),
          );
        } catch (e) {
          if (OfflineSyncService.isNetworkError(e)) {
            savedReminder = await _queueOfflineReminder(
              userId: user.id,
              medName: medName,
              dosage: dosage,
              startDate: startDate,
              endDate: endDate,
              effectiveTimes: effectiveTimes,
              caretakerId: selectedCaretakerId,
            );
            savedOffline = true;
          } else {
            rethrow;
          }
        }
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: savedOffline
              ? const Color(0xFFB45309)
              : const Color(0xFF15803D),
          content: Text(
            savedOffline
                ? '$medName saved offline. It will sync automatically when you reconnect.'
                : (_isEditing
                    ? '$medName updated.'
                    : '$medName reminder saved.'),
          ),
        ),
      );
      Navigator.pop(context, savedReminder);
    } catch (e) {
      if (!mounted) return;
      final readable = e.toString().replaceFirst('Bad state: ', '').replaceFirst('Exception: ', '');
      setState(() => _formError = 'Could not save medicine: $readable');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF991B1B),
          content: Text('Could not save medicine: $readable'),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<MedicationReminder> _queueOfflineReminder({
    required String userId,
    required String medName,
    required String dosage,
    required DateTime startDate,
    required DateTime endDate,
    required List<String> effectiveTimes,
    String? caretakerId,
  }) async {
    final existing = widget.existingReminder;
    final offlineReminder = MedicationReminder(
      id: existing?.id ?? OfflineSyncService.generateUuidV4(),
      patientId: userId,
      addedByUserId: existing?.addedByUserId ?? userId,
      source: existing?.source ?? 'patient',
      prescriptionId: existing?.prescriptionId,
      doctorName: existing?.doctorName,
      medicineName: medName,
      medicineType: _selectedType.toLowerCase(),
      dosage: dosage,
      frequency: _frequency,
      mealInstruction: _mealTiming,
      reminderTimes: effectiveTimes,
      startDate: startDate,
      endDate: endDate,
      graceMinutes: existing?.graceMinutes ?? 30,
      isActive: _isActive,
      caretakerContactId: caretakerId,
    );

    return OfflineSyncService.instance.queueUpsertReminder(
      userId: userId,
      reminder: offlineReminder,
      isNew: existing == null,
    );
  }

  Future<void> _handlePauseResumeInEdit() async {
    final existing = widget.existingReminder;
    if (existing == null || _actionBusy) return;
    final nextState = !_isActive;
    setState(() {
      _actionBusy = true;
      _formError = null;
    });
    try {
      if (widget.onTogglePauseForTesting != null) {
        await widget.onTogglePauseForTesting!(existing, nextState);
      } else {
        final user = Supabase.instance.client.auth.currentUser;
        if (user == null) {
          throw StateError('Please sign in to update this medicine.');
        }
        if (!OfflineSyncService.instance.isOnline.value) {
          await OfflineSyncService.instance.queueSetReminderActive(
            userId: user.id,
            reminder: existing,
            isActive: nextState,
          );
        } else {
          await _reminderRepo
              .setReminderActive(existing.id, nextState)
              .timeout(OfflineSyncService.networkTimeout);
          try {
            final db = await CareFlowLocalDb.getInstance();
            await db.setReminderActiveLocal(
              userId: user.id,
              reminderId: existing.id,
              isActive: nextState,
            );
            if (!nextState) {
              await db.cancelPendingDoseLogsForReminder(user.id, existing.id);
            }
          } catch (_) {}
          await NotificationService.instance
              .setCachedReminderActiveAndSyncAlarms(existing, nextState);
        }
      }
      if (!mounted) return;
      setState(() => _isActive = nextState);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            nextState
                ? '${existing.medicineName} resumed.'
                : '${existing.medicineName} paused.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst('Bad state: ', '');
      setState(() => _formError = msg);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF991B1B),
          content: Text('Could not update status: $msg'),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _confirmAndDeleteInEdit() async {
    final existing = widget.existingReminder;
    if (existing == null || _actionBusy) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Medicine?'),
        content: Text(
          'Delete ${existing.medicineName}? Future reminders and missed-dose alerts will stop. Past taken dose logs stay in History.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('edit_confirm_delete_medicine_btn'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _actionBusy = true;
      _formError = null;
    });
    try {
      if (widget.onDeleteForTesting != null) {
        await widget.onDeleteForTesting!(existing);
      } else {
        final user = Supabase.instance.client.auth.currentUser;
        if (user == null) {
          throw StateError('Please sign in to delete this medicine.');
        }
        if (!OfflineSyncService.instance.isOnline.value) {
          await OfflineSyncService.instance.queueDeleteReminder(
            userId: user.id,
            reminder: existing,
          );
        } else {
          await _reminderRepo
              .deleteReminder(
                existing.id,
                prescriptionId: existing.prescriptionId,
              )
              .timeout(OfflineSyncService.networkTimeout);
          try {
            final db = await CareFlowLocalDb.getInstance();
            await db.deleteReminderLocal(user.id, existing.id);
          } catch (_) {}
          await NotificationService.instance
              .removeCachedReminderAndCancelAlarms(existing);
        }
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${existing.medicineName} deleted.')),
      );
      Navigator.pop(context, 'deleted');
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst('Bad state: ', '');
      setState(() => _formError = 'Could not delete medicine: $msg');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF991B1B),
          content: Text('Could not delete medicine: $msg'),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  InputDecoration _fieldDecoration({
    required String label,
    String? hint,
    String? errorText,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      errorText: errorText,
      filled: true,
      fillColor: Colors.white,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppColors.primaryBlue, width: 1.5),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final amountOptions = _amountItems();
    final mealOptions = _mealItems();

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: Text(_isEditing ? 'Edit Medicine' : 'Add Medicine'),
        actions: [
          if (_isEditing) ...[
            TextButton.icon(
              key: const Key('edit_medicine_pause_btn'),
              onPressed: _actionBusy ? null : _handlePauseResumeInEdit,
              icon: Icon(
                _isActive
                    ? Icons.pause_circle_outline_rounded
                    : Icons.play_circle_outline_rounded,
                size: 18,
                color: _isActive
                    ? const Color(0xFFB45309)
                    : const Color(0xFF15803D),
              ),
              label: Text(
                _isActive ? 'Pause' : 'Resume',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: _isActive
                      ? const Color(0xFFB45309)
                      : const Color(0xFF15803D),
                ),
              ),
            ),
            IconButton(
              key: const Key('edit_medicine_delete_btn'),
              tooltip: 'Delete Medicine',
              onPressed: _actionBusy ? null : _confirmAndDeleteInEdit,
              icon: const Icon(
                Icons.delete_outline_rounded,
                color: Color(0xFFDC2626),
              ),
            ),
          ],
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: Form(
              key: _formKey,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_isEditing) ...[
                      Row(
                        children: [
                          Container(
                            key: const Key('edit_medicine_status_badge'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: _isActive
                                  ? const Color(0xFFDCFCE7)
                                  : const Color(0xFFFEF3C7),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              _isActive ? 'Active' : 'Paused',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: _isActive
                                    ? const Color(0xFF166534)
                                    : const Color(0xFF92400E),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (_formError != null) ...[
                      Container(
                        key: const Key('add_edit_medicine_error_banner'),
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF2F2),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFFCA5A5)),
                        ),
                        child: Text(
                          _formError!,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF991B1B),
                          ),
                        ),
                      ),
                    ],

                    // 1. Medicine Name
                    TextFormField(
                      key: const Key('patient_add_med_name_field'),
                      controller: _nameCtrl,
                      textInputAction: TextInputAction.next,
                      decoration: _fieldDecoration(
                        label: 'Medicine Name *',
                        hint: 'e.g. Paracetamol 650mg',
                      ),
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) {
                          return 'Medicine name is required.';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),

                    // 2. Medicine Type & How Much Each Time (single compact row)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            key: const Key('med_type_dropdown'),
                            initialValue: _selectedType,
                            isExpanded: true,
                            decoration: _fieldDecoration(label: 'Type'),
                            items: MedicationReminder.medicineTypes
                                .map(
                                  (t) => DropdownMenuItem<String>(
                                    value: t,
                                    child: Text(
                                      t,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: _onTypeChanged,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            key: ValueKey('med_amount_$_selectedType'),
                            initialValue: _selectedAmount,
                            isExpanded: true,
                            decoration: _fieldDecoration(
                              label: 'How Much',
                            ),
                            items: amountOptions
                                .map(
                                  (a) => DropdownMenuItem<String>(
                                    value: a,
                                    child: Text(
                                      a,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) {
                              if (v != null) {
                                setState(() => _selectedAmount = v);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // 3. How Many Days (compact numeric input + Up / Down arrows)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: TextFormField(
                            key: const Key('med_days_input'),
                            controller: _daysCtrl,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(3),
                            ],
                            onChanged: _onDaysTextChanged,
                            decoration: _fieldDecoration(
                              label: 'How Many Days',
                              hint: '5',
                              errorText: _daysError,
                            ).copyWith(
                              suffixText: _days == 1 ? 'day' : 'days',
                              helperText: _daysError == null
                                  ? _dateRangePreview
                                  : null,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 44,
                                height: 46,
                                child: IconButton(
                                  key: const Key('med_days_down_btn'),
                                  tooltip: 'Decrease days',
                                  onPressed: _days > 1
                                      ? () => _setDays(_days - 1)
                                      : null,
                                  icon: const Icon(
                                    Icons.keyboard_arrow_down_rounded,
                                    size: 24,
                                  ),
                                ),
                              ),
                              Container(
                                width: 1,
                                height: 28,
                                color: AppColors.border,
                              ),
                              SizedBox(
                                width: 44,
                                height: 46,
                                child: IconButton(
                                  key: const Key('med_days_up_btn'),
                                  tooltip: 'Increase days',
                                  onPressed: _days < 365
                                      ? () => _setDays(_days + 1)
                                      : null,
                                  icon: const Icon(
                                    Icons.keyboard_arrow_up_rounded,
                                    size: 24,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // 4. Frequency / Schedule dropdown
                    DropdownButtonFormField<String>(
                      key: const Key('med_frequency_dropdown'),
                      initialValue: _frequency,
                      isExpanded: true,
                      decoration: _fieldDecoration(label: 'Frequency'),
                      items: MedicationReminder.frequencyOptions
                          .map(
                            (f) => DropdownMenuItem<String>(
                              value: f,
                              child: Text(f, overflow: TextOverflow.ellipsis),
                            ),
                          )
                          .toList(),
                      onChanged: _onFrequencyChanged,
                    ),
                    const SizedBox(height: 12),

                    // 5. Daily Reminder Timings (compact dropdown rows)
                    const Text(
                      'Daily Reminder Timings',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    for (var i = 0; i < _selectedTimes.length; i += 2) ...[
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              key: ValueKey('med_time_${i}_${_selectedTimes[i]}'),
                              initialValue: MedicationReminder.normalizeHhmm(
                                    _selectedTimes[i],
                                  ) ??
                                  '09:00',
                              isExpanded: true,
                              decoration: _fieldDecoration(
                                label: 'Time ${i + 1}',
                              ),
                              items: _timeItemsForSlot(_selectedTimes[i]),
                              onChanged: (v) => _onTimeSlotChanged(i, v),
                            ),
                          ),
                          if (i + 1 < _selectedTimes.length) ...[
                            const SizedBox(width: 10),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                key: ValueKey(
                                  'med_time_${i + 1}_${_selectedTimes[i + 1]}',
                                ),
                                initialValue: MedicationReminder.normalizeHhmm(
                                      _selectedTimes[i + 1],
                                    ) ??
                                    '21:00',
                                isExpanded: true,
                                decoration: _fieldDecoration(
                                  label: 'Time ${i + 2}',
                                ),
                                items: _timeItemsForSlot(_selectedTimes[i + 1]),
                                onChanged: (v) => _onTimeSlotChanged(i + 1, v),
                              ),
                            ),
                          ] else
                            const Expanded(child: SizedBox.shrink()),
                        ],
                      ),
                      const SizedBox(height: 10),
                    ],

                    // Meal Timing dropdown directly below timings
                    DropdownButtonFormField<String>(
                      key: const Key('med_meal_timing_dropdown'),
                      initialValue: _mealTiming,
                      isExpanded: true,
                      decoration: _fieldDecoration(label: 'Meal Timing'),
                      items: mealOptions
                          .map(
                            (m) => DropdownMenuItem<String>(
                              value: m,
                              child: Text(m, overflow: TextOverflow.ellipsis),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _mealTiming = v);
                      },
                    ),
                    const SizedBox(height: 12),

                    // 6. Caretaker (compact optional dropdown)
                    DropdownButtonFormField<String>(
                      key: ValueKey('med_caretaker_$_selectedCaretakerKey'),
                      initialValue: _caretakerDropdownValue(),
                      isExpanded: true,
                      decoration: _fieldDecoration(
                        label: 'Caretaker (Optional)',
                      ),
                      items: [
                        const DropdownMenuItem<String>(
                          value: _kCaretakerNone,
                          child: Text('None'),
                        ),
                        for (final c in _contacts)
                          DropdownMenuItem<String>(
                            value: _contactKey(c),
                            child: Text(
                              _formatContactLabel(c),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        const DropdownMenuItem<String>(
                          value: _kCaretakerNew,
                          child: Text(
                            'Add new caretaker...',
                            style: TextStyle(
                              color: AppColors.primaryBlue,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) {
                          setState(() => _selectedCaretakerKey = v);
                        }
                      },
                    ),
                    if (_selectedCaretakerKey == _kCaretakerNew) ...[
                      const SizedBox(height: 10),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextFormField(
                              key: const Key('patient_add_med_caretaker_name'),
                              controller: _newCaretakerNameCtrl,
                              decoration: _fieldDecoration(
                                label: 'Caretaker Name *',
                              ),
                              validator: (v) {
                                if (_selectedCaretakerKey != _kCaretakerNew) {
                                  return null;
                                }
                                if (v == null || v.trim().isEmpty) {
                                  return 'Enter name.';
                                }
                                return null;
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextFormField(
                              key: const Key('patient_add_med_caretaker_phone'),
                              controller: _newCaretakerPhoneCtrl,
                              keyboardType: TextInputType.phone,
                              decoration: _fieldDecoration(
                                label: 'Phone *',
                                hint: '9876543210',
                              ),
                              validator: (v) {
                                if (_selectedCaretakerKey != _kCaretakerNew) {
                                  return null;
                                }
                                final raw = (v ?? '').trim();
                                if (raw.isEmpty ||
                                    PhoneUtils.normalizePhoneIn(raw) == null) {
                                  return 'Valid phone required.';
                                }
                                return null;
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 20),

                    // 7. Save Medicine button
                    SizedBox(
                      height: 48,
                      child: ElevatedButton.icon(
                        key: const Key('patient_save_added_medicine_btn'),
                        onPressed: (_saving || _actionBusy) ? null : _submit,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primaryBlue,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: _saving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.check_rounded, size: 20),
                        label: Text(
                          _saving ? 'Saving...' : 'Save Medicine',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _caretakerDropdownValue() {
    if (_selectedCaretakerKey == _kCaretakerNone ||
        _selectedCaretakerKey == _kCaretakerNew) {
      return _selectedCaretakerKey;
    }
    if (_contacts.any((c) => _contactKey(c) == _selectedCaretakerKey)) {
      return _selectedCaretakerKey;
    }
    return _kCaretakerNone;
  }

  String _formatContactLabel(Map<String, dynamic> contact) {
    final name = (contact['name'] ?? 'Caretaker').toString().trim();
    final phone = PhoneUtils.formatPhoneDisplay(
      (contact['phone'] ?? '').toString(),
    );
    return phone.isNotEmpty ? '$name ($phone)' : name;
  }
}
