import 'package:flutter/foundation.dart';

/// Represents a daily medication reminder stored in `public.medication_reminders`.
/// Supports both doctor-prescribed (`source == 'doctor'`) and patient-added
/// (`source == 'patient'`) reminders.
@immutable
class MedicationReminder {
  final String id;
  final String patientId;
  final String? addedByUserId;
  final String source; // 'doctor' | 'patient'
  final String? prescriptionId;
  final String? doctorName;
  final String medicineName;
  final String? medicineType;
  final String dosage;
  final String? frequency;
  final String mealInstruction;
  final List<String> reminderTimes; // 24-hour 'HH:mm' strings
  final DateTime startDate;
  final DateTime? endDate;
  final int graceMinutes;
  final bool isActive;
  final String? caretakerContactId;
  final DateTime? pausedAt;
  final DateTime? resumedAt;
  final DateTime? removedAt;
  final DateTime? deletedAt;
  final String timezone;
  final DateTime? createdAt;

  const MedicationReminder({
    required this.id,
    required this.patientId,
    this.addedByUserId,
    this.source = 'patient',
    this.prescriptionId,
    this.doctorName,
    required this.medicineName,
    this.medicineType,
    this.dosage = '1 tablet',
    this.frequency,
    this.mealInstruction = 'After food',
    this.reminderTimes = const ['09:30', '19:30'],
    required this.startDate,
    this.endDate,
    this.graceMinutes = 30,
    this.isActive = true,
    this.caretakerContactId,
    this.pausedAt,
    this.resumedAt,
    this.removedAt,
    this.deletedAt,
    this.timezone = 'Asia/Kolkata',
    this.createdAt,
  });

  bool get isDoctorPrescribed => source.toLowerCase() == 'doctor';
  bool get isDeleted => deletedAt != null;
  bool get isPaused => !isActive && deletedAt == null;

  static const List<String> medicineTypes = [
    'Tablet',
    'Capsule',
    'Syrup',
    'Drops',
    'Injection',
    'Inhaler',
    'Other',
  ];

  static const List<String> frequencyOptions = [
    'Once daily',
    'Twice daily',
    'Three times daily',
    'Four times daily',
  ];

  static const List<String> mealTimingOptions = [
    'After food',
    'Before food',
    'Empty stomach',
    'Any time',
  ];

  static const List<String> presetReminderTimes = [
    '06:00',
    '07:00',
    '08:00',
    '09:00',
    '09:30',
    '10:00',
    '12:00',
    '13:00',
    '14:00',
    '16:00',
    '18:00',
    '19:30',
    '20:00',
    '21:00',
    '22:00',
  ];

  static List<String> amountsForType(String type) {
    switch (type.trim().toLowerCase()) {
      case 'capsule':
        return const ['1', '2', '3', '4'];
      case 'syrup':
        return const ['2.5 ml', '5 ml', '7.5 ml', '10 ml', '15 ml', '20 ml'];
      case 'drops':
        return const [
          '1 drop',
          '2 drops',
          '3 drops',
          '4 drops',
          '5 drops',
          '10 drops',
        ];
      case 'injection':
        return const ['0.5 ml', '1 ml', '2 ml', '1 injection', '2 injections'];
      case 'inhaler':
        return const ['1 puff', '2 puffs', '3 puffs', '4 puffs'];
      case 'other':
        return const ['0.5', '1', '2', '3', '5 ml', '10 ml'];
      case 'tablet':
      default:
        return const ['0.5', '1', '1.5', '2', '3', '4'];
    }
  }

  static String defaultAmountForType(String type) {
    switch (type.trim().toLowerCase()) {
      case 'syrup':
        return '5 ml';
      case 'drops':
        return '2 drops';
      case 'inhaler':
        return '2 puffs';
      case 'injection':
        return '1 ml';
      default:
        return '1';
    }
  }

  static String normalizeMedicineType(String? raw) {
    final lower = (raw ?? '').trim().toLowerCase();
    for (final t in medicineTypes) {
      if (t.toLowerCase() == lower) return t;
    }
    if (lower.contains('cap')) return 'Capsule';
    if (lower.contains('syrup') || lower.contains('liquid')) return 'Syrup';
    if (lower.contains('drop')) return 'Drops';
    if (lower.contains('inject') || lower.contains('syringe')) return 'Injection';
    if (lower.contains('inhal') || lower.contains('puff')) return 'Inhaler';
    if (lower.contains('tab')) return 'Tablet';
    if (lower.isEmpty) return 'Tablet';
    return 'Other';
  }

  static String formatDosage(String type, String amount) {
    final cleanType = normalizeMedicineType(type);
    final cleanAmount = amount.trim();
    if (cleanAmount.isEmpty) return formatDosage(cleanType, defaultAmountForType(cleanType));
    final lowerAmt = cleanAmount.toLowerCase();
    if (RegExp(r'(ml|mg|mcg|iu|g|drop|puff|injection|tablet|capsule|dose)').hasMatch(lowerAmt)) {
      return cleanAmount;
    }
    final numVal = double.tryParse(cleanAmount);
    final isPlural = numVal != null && numVal > 1.01;
    switch (cleanType) {
      case 'Tablet':
        return '$cleanAmount ${isPlural ? 'tablets' : 'tablet'}';
      case 'Capsule':
        return '$cleanAmount ${isPlural ? 'capsules' : 'capsule'}';
      case 'Syrup':
        return '$cleanAmount ml';
      case 'Drops':
        return '$cleanAmount ${isPlural ? 'drops' : 'drop'}';
      case 'Injection':
        return '$cleanAmount ${isPlural ? 'injections' : 'injection'}';
      case 'Inhaler':
        return '$cleanAmount ${isPlural ? 'puffs' : 'puff'}';
      case 'Other':
      default:
        return '$cleanAmount ${isPlural ? 'doses' : 'dose'}';
    }
  }

  static ({String type, String amount}) parseDosageToTypeAndAmount(
    String rawDosage, {
    String? medicineType,
  }) {
    final text = rawDosage.trim();
    final lower = text.toLowerCase();

    String resolvedType;
    if (medicineType != null && medicineType.trim().isNotEmpty) {
      resolvedType = normalizeMedicineType(medicineType);
    } else if (lower.contains('cap')) {
      resolvedType = 'Capsule';
    } else if (lower.contains('drop')) {
      resolvedType = 'Drops';
    } else if (lower.contains('inhal') || lower.contains('puff')) {
      resolvedType = 'Inhaler';
    } else if (lower.contains('inject')) {
      resolvedType = 'Injection';
    } else if (lower.contains('ml') || lower.contains('syrup')) {
      resolvedType = 'Syrup';
    } else if (lower.contains('tab')) {
      resolvedType = 'Tablet';
    } else if (text.isNotEmpty &&
        RegExp(r'(mg|mcg|iu|g\b|dose)').hasMatch(lower)) {
      resolvedType = 'Other';
    } else {
      resolvedType = 'Tablet';
    }

    if (text.isEmpty) {
      return (type: resolvedType, amount: defaultAmountForType(resolvedType));
    }

    String? normalizedQty;
    if (text.startsWith('½')) {
      normalizedQty = '0.5';
    } else {
      final frac = RegExp(r'^(\d+)\s*½').firstMatch(text);
      if (frac != null) {
        normalizedQty = '${frac.group(1)}.5';
      }
    }

    if (resolvedType == 'Syrup') {
      final m = RegExp(r'(\d+(?:\.\d+)?)\s*ml', caseSensitive: false).firstMatch(text);
      if (m != null) {
        return (type: resolvedType, amount: '${m.group(1)} ml');
      }
    }
    if (resolvedType == 'Drops') {
      final m = RegExp(r'(\d+)\s*drop', caseSensitive: false).firstMatch(text);
      if (m != null) {
        final n = int.tryParse(m.group(1)!) ?? 1;
        return (type: resolvedType, amount: n == 1 ? '1 drop' : '$n drops');
      }
    }
    if (resolvedType == 'Inhaler') {
      final m = RegExp(r'(\d+)\s*puff', caseSensitive: false).firstMatch(text);
      if (m != null) {
        final n = int.tryParse(m.group(1)!) ?? 1;
        return (type: resolvedType, amount: n == 1 ? '1 puff' : '$n puffs');
      }
    }
    if (resolvedType == 'Injection') {
      final mlMatch = RegExp(r'(\d+(?:\.\d+)?)\s*ml', caseSensitive: false).firstMatch(text);
      if (mlMatch != null) {
        return (type: resolvedType, amount: '${mlMatch.group(1)} ml');
      }
      final injMatch = RegExp(r'(\d+)\s*inject', caseSensitive: false).firstMatch(text);
      if (injMatch != null) {
        final n = int.tryParse(injMatch.group(1)!) ?? 1;
        return (
          type: resolvedType,
          amount: n == 1 ? '1 injection' : '$n injections',
        );
      }
    }

    if (resolvedType == 'Tablet' || resolvedType == 'Capsule') {
      final qty = normalizedQty ??
          RegExp(r'^(\d+(?:\.\d+)?)').firstMatch(text)?.group(1);
      if (qty != null &&
          !RegExp(r'(mg|mcg|iu|ml)', caseSensitive: false).hasMatch(lower)) {
        final cleaned = qty.endsWith('.0') ? qty.substring(0, qty.length - 2) : qty;
        return (type: resolvedType, amount: cleaned);
      }
    }

    // Preserve exact custom dosage text (e.g. "500 mg", "60000 IU") cleanly
    return (type: resolvedType, amount: text);
  }

  static int countForFrequency(String frequency) {
    switch (frequency.trim().toLowerCase()) {
      case 'twice daily':
        return 2;
      case 'three times daily':
        return 3;
      case 'four times daily':
        return 4;
      case 'once daily':
      default:
        return 1;
    }
  }

  static String frequencyForTimesCount(int count) {
    switch (count) {
      case 2:
        return 'Twice daily';
      case 3:
        return 'Three times daily';
      case 4:
        return 'Four times daily';
      default:
        return count > 4 ? 'Four times daily' : 'Once daily';
    }
  }

  static List<String> defaultTimesForFrequency(String frequency) {
    switch (frequency.trim().toLowerCase()) {
      case 'twice daily':
        return const ['09:00', '21:00'];
      case 'three times daily':
        return const ['08:00', '14:00', '20:00'];
      case 'four times daily':
        return const ['07:00', '13:00', '18:00', '22:00'];
      case 'once daily':
      default:
        return const ['09:00'];
    }
  }

  static String normalizeMealTiming(String? raw) {
    final lower = (raw ?? '').trim().toLowerCase();
    if (lower.contains('empty')) return 'Empty stomach';
    if (lower.contains('before')) return 'Before food';
    if (lower.contains('any')) return 'Any time';
    if (lower.contains('after') || lower.isEmpty) return 'After food';
    return raw!.trim();
  }

  factory MedicationReminder.fromJson(Map<String, dynamic> json) {
    final rawTimes = json['reminder_times'];
    final times = <String>[];
    if (rawTimes is List) {
      for (final item in rawTimes) {
        final norm = normalizeHhmm(item?.toString() ?? '');
        if (norm != null && !times.contains(norm)) {
          times.add(norm);
        }
      }
    }
    times.sort();

    final parsedStart = DateTime.tryParse(json['start_date']?.toString() ?? '');
    final parsedEnd = DateTime.tryParse(json['end_date']?.toString() ?? '');

    return MedicationReminder(
      id: (json['id'] ?? '').toString(),
      patientId: (json['patient_id'] ?? '').toString(),
      addedByUserId: json['added_by_user_id']?.toString(),
      source: (json['source'] ?? 'patient').toString().toLowerCase() == 'doctor'
          ? 'doctor'
          : 'patient',
      prescriptionId: json['prescription_id']?.toString(),
      doctorName: json['doctor_name']?.toString(),
      medicineName: (json['medicine_name'] ?? 'Medicine').toString().trim(),
      medicineType: json['medicine_type']?.toString(),
      dosage: (json['dosage'] ?? '1 tablet').toString().trim(),
      frequency: json['frequency']?.toString(),
      mealInstruction:
          (json['meal_instruction'] ?? 'After food').toString().trim(),
      reminderTimes: times.isNotEmpty ? times : const ['09:30'],
      startDate: parsedStart != null
          ? DateTime(parsedStart.year, parsedStart.month, parsedStart.day)
          : DateTime(
              DateTime.now().year,
              DateTime.now().month,
              DateTime.now().day,
            ),
      endDate: parsedEnd != null
          ? DateTime(parsedEnd.year, parsedEnd.month, parsedEnd.day)
          : null,
      graceMinutes: (json['grace_minutes'] as num?)?.toInt() ?? 30,
      isActive: json['is_active'] != false,
      caretakerContactId: json['caretaker_contact_id']?.toString(),
      pausedAt: DateTime.tryParse(json['paused_at']?.toString() ?? ''),
      resumedAt: DateTime.tryParse(json['resumed_at']?.toString() ?? ''),
      removedAt: DateTime.tryParse(json['removed_at']?.toString() ?? ''),
      deletedAt: DateTime.tryParse(json['deleted_at']?.toString() ?? ''),
      timezone: (json['timezone'] ?? 'Asia/Kolkata').toString().trim(),
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? ''),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (id.isNotEmpty) 'id': id,
      'patient_id': patientId,
      if (addedByUserId != null && addedByUserId!.isNotEmpty)
        'added_by_user_id': addedByUserId,
      'source': isDoctorPrescribed ? 'doctor' : 'patient',
      if (prescriptionId != null && prescriptionId!.isNotEmpty)
        'prescription_id': prescriptionId,
      if (doctorName != null && doctorName!.trim().isNotEmpty)
        'doctor_name': doctorName!.trim(),
      'medicine_name': medicineName.trim(),
      if (medicineType != null && medicineType!.trim().isNotEmpty)
        'medicine_type': medicineType!.trim().toLowerCase(),
      'dosage': dosage.trim().isEmpty ? '1 tablet' : dosage.trim(),
      if (frequency != null && frequency!.trim().isNotEmpty)
        'frequency': frequency!.trim(),
      'meal_instruction': mealInstruction.trim().isEmpty
          ? 'After food'
          : mealInstruction.trim(),
      'reminder_times': reminderTimes,
      'start_date': formatDateIso(startDate),
      'end_date': endDate != null ? formatDateIso(endDate!) : null,
      'grace_minutes': graceMinutes,
      'is_active': isActive,
      if (caretakerContactId != null && caretakerContactId!.trim().isNotEmpty)
        'caretaker_contact_id': caretakerContactId!.trim(),
      if (pausedAt != null) 'paused_at': pausedAt!.toUtc().toIso8601String(),
      if (resumedAt != null) 'resumed_at': resumedAt!.toUtc().toIso8601String(),
      if (removedAt != null) 'removed_at': removedAt!.toUtc().toIso8601String(),
      if (deletedAt != null) 'deleted_at': deletedAt!.toUtc().toIso8601String(),
      'timezone': timezone,
    };
  }

  MedicationReminder copyWith({
    String? id,
    String? medicineName,
    String? medicineType,
    String? dosage,
    String? frequency,
    String? mealInstruction,
    List<String>? reminderTimes,
    DateTime? startDate,
    DateTime? endDate,
    bool clearEndDate = false,
    int? graceMinutes,
    bool? isActive,
    String? caretakerContactId,
    bool clearCaretaker = false,
    DateTime? pausedAt,
    bool clearPausedAt = false,
    DateTime? resumedAt,
    DateTime? removedAt,
    bool clearRemovedAt = false,
    DateTime? deletedAt,
    String? doctorName,
  }) {
    return MedicationReminder(
      id: id ?? this.id,
      patientId: patientId,
      addedByUserId: addedByUserId,
      source: source,
      prescriptionId: prescriptionId,
      doctorName: doctorName ?? this.doctorName,
      medicineName: medicineName ?? this.medicineName,
      medicineType: medicineType ?? this.medicineType,
      dosage: dosage ?? this.dosage,
      frequency: frequency ?? this.frequency,
      mealInstruction: mealInstruction ?? this.mealInstruction,
      reminderTimes: reminderTimes ?? this.reminderTimes,
      startDate: startDate ?? this.startDate,
      endDate: clearEndDate ? null : (endDate ?? this.endDate),
      graceMinutes: graceMinutes ?? this.graceMinutes,
      isActive: isActive ?? this.isActive,
      caretakerContactId: clearCaretaker
          ? null
          : (caretakerContactId ?? this.caretakerContactId),
      pausedAt: clearPausedAt ? null : (pausedAt ?? this.pausedAt),
      resumedAt: resumedAt ?? this.resumedAt,
      removedAt: clearRemovedAt ? null : (removedAt ?? this.removedAt),
      deletedAt: deletedAt ?? this.deletedAt,
      timezone: timezone,
      createdAt: createdAt,
    );
  }

  /// Returns true if this reminder is scheduled for the given local calendar day.
  bool isDueOn(DateTime localDay) {
    final day = DateTime(localDay.year, localDay.month, localDay.day);
    final start = DateTime(startDate.year, startDate.month, startDate.day);
    if (day.isBefore(start)) return false;
    if (endDate != null) {
      final end = DateTime(endDate!.year, endDate!.month, endDate!.day);
      if (day.isAfter(end)) return false;
    }
    return true;
  }

  /// Normalizes strings like `"9:30"`, `"09:30:00"`, `"09:30"` to `"09:30"`.
  static String? normalizeHhmm(String raw) {
    final match = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(raw.trim());
    if (match == null) return null;
    final hour = int.tryParse(match.group(1)!);
    final minute = int.tryParse(match.group(2)!);
    if (hour == null || minute == null) return null;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
    return '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
  }

  /// Parses `"09:30"` into `(hour: 9, minute: 30)`.
  static ({int hour, int minute}) parseHhmm(String hhmm) {
    final norm = normalizeHhmm(hhmm) ?? '09:30';
    final parts = norm.split(':');
    return (
      hour: int.parse(parts[0]),
      minute: int.parse(parts[1]),
    );
  }

  /// Formats `"09:30"` as `"9:30 AM"` (or padded `"09:30 AM"` when requested).
  static String formatTime12h(String hhmm, {bool padHour = false}) {
    final parsed = parseHhmm(hhmm);
    final period = parsed.hour >= 12 ? 'PM' : 'AM';
    final h12 = parsed.hour == 0
        ? 12
        : (parsed.hour > 12 ? parsed.hour - 12 : parsed.hour);
    final hStr = padHour ? h12.toString().padLeft(2, '0') : '$h12';
    final mStr = parsed.minute.toString().padLeft(2, '0');
    return '$hStr:$mStr $period';
  }

  /// Returns `"Morning"`, `"Afternoon"`, or `"Evening / Night"` for grouping.
  static String periodGroupForHhmm(String hhmm) {
    final parsed = parseHhmm(hhmm);
    if (parsed.hour < 12) return 'Morning';
    if (parsed.hour < 17) return 'Afternoon';
    return 'Evening / Night';
  }

  static String formatDateIso(DateTime date) {
    return '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
  }

  /// Returns the current (or [override]) instant expressed as Asia/Kolkata
  /// (+05:30) wall-clock date/time components regardless of device OS timezone.
  static DateTime toIstWallClock(DateTime dt) {
    final ist = dt.toUtc().add(const Duration(hours: 5, minutes: 30));
    return DateTime(
      ist.year,
      ist.month,
      ist.day,
      ist.hour,
      ist.minute,
      ist.second,
      ist.millisecond,
    );
  }

  static DateTime istNow({DateTime? override}) =>
      toIstWallClock(override ?? DateTime.now());

  static DateTime istToday({DateTime? override}) {
    final n = istNow(override: override);
    return DateTime(n.year, n.month, n.day);
  }

  /// Strips repeated leading "Dr." / "Dr " prefixes and formats as "Dr. Name".
  static String formatDoctorName(String? raw, {String fallback = 'Doctor'}) {
    var clean = (raw ?? '').trim();
    if (clean.isEmpty) return fallback;
    clean = clean.replaceFirst(
      RegExp(r'^(dr\.?\s*)+', caseSensitive: false),
      '',
    ).trim();
    if (clean.isEmpty) return fallback;
    return 'Dr. $clean';
  }

  static const _monthsShort = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  /// Formats an instant as IST date like `"22 Dec 2026"`.
  static String formatIstDate(DateTime dt) {
    final ist = toIstWallClock(dt);
    return '${ist.day.toString().padLeft(2, '0')} ${_monthsShort[ist.month - 1]} ${ist.year}';
  }

  /// Formats an instant as IST 12-hour time like `"07:30 PM"`.
  static String formatIstTime12h(DateTime dt, {bool padHour = true}) {
    final ist = toIstWallClock(dt);
    final hhmm =
        '${ist.hour.toString().padLeft(2, '0')}:${ist.minute.toString().padLeft(2, '0')}';
    return formatTime12h(hhmm, padHour: padHour);
  }

  /// Parses an explicit `end_date` or calculates one from `start_date`/`created_at`
  /// + `duration_days`/`duration` (e.g., `2026-12-11` + `5 Days` -> `2026-12-15`).
  static DateTime? computeCourseEndDate(Map<String, dynamic> row) {
    final rawEnd = row['end_date']?.toString().trim() ?? '';
    if (rawEnd.isNotEmpty) {
      final parsedEnd = DateTime.tryParse(rawEnd);
      if (parsedEnd != null) {
        return DateTime(parsedEnd.year, parsedEnd.month, parsedEnd.day);
      }
    }

    int? days;
    final rawDurDays = row['duration_days'];
    if (rawDurDays is num && rawDurDays.toInt() > 0) {
      days = rawDurDays.toInt();
    } else {
      final durText = (row['duration'] ?? '').toString().trim();
      final match = RegExp(r'(\d+)').firstMatch(durText);
      if (match != null) {
        final parsed = int.tryParse(match.group(1)!);
        if (parsed != null && parsed > 0 && parsed <= 365) {
          days = parsed;
        }
      }
    }
    if (days == null) return null;

    final rawStart = (row['start_date'] ?? row['created_at'] ?? '').toString();
    final parsedStart = DateTime.tryParse(rawStart);
    if (parsedStart == null) return null;
    final startIst = rawStart.contains('T')
        ? toIstWallClock(parsedStart)
        : parsedStart;
    final startDay = DateTime(startIst.year, startIst.month, startIst.day);
    return startDay.add(Duration(days: days - 1));
  }

  /// Returns true only when the course/reminder is active on IST today:
  /// `is_active != false`, `today >= start_date`, and (`end_date == null || today <= end_date`).
  static bool isCourseActiveOn(
    Map<String, dynamic> row, {
    DateTime? nowOverride,
  }) {
    if (row['is_active'] == false) return false;
    if (row['deleted_at'] != null || row['removed_at'] != null) return false;
    final rawStatus = row['status']?.toString().trim().toLowerCase() ?? '';
    if (rawStatus == 'completed' ||
        rawStatus == 'discontinued' ||
        rawStatus == 'cancelled' ||
        rawStatus == 'paused' ||
        rawStatus == 'deleted' ||
        rawStatus == 'archived' ||
        rawStatus == 'inactive' ||
        rawStatus == 'stopped') {
      return false;
    }

    final today = istToday(override: nowOverride);
    final rawStart = (row['start_date'] ?? row['created_at'] ?? '').toString();
    if (rawStart.isNotEmpty) {
      final parsedStart = DateTime.tryParse(rawStart);
      if (parsedStart != null) {
        final startIst = rawStart.contains('T')
            ? toIstWallClock(parsedStart)
            : parsedStart;
        final startDay = DateTime(startIst.year, startIst.month, startIst.day);
        if (today.isBefore(startDay)) return false;
      }
    }

    final endDay = computeCourseEndDate(row);
    if (endDay != null && today.isAfter(endDay)) return false;
    return true;
  }

  /// Returns true when the course has finished (past its `end_date` in IST).
  static bool isCourseCompletedOn(
    Map<String, dynamic> row, {
    DateTime? nowOverride,
  }) {
    if (row['deleted_at'] != null) return false;
    final rawStatus = row['status']?.toString().trim().toLowerCase() ?? '';
    if (rawStatus == 'completed') return true;
    final endDay = computeCourseEndDate(row);
    if (endDay == null) return false;
    return istToday(override: nowOverride).isAfter(endDay);
  }

  /// Builds the smart plain-English upcoming-dose & meal nudge shown on Home.
  static String buildHomeDoseNudge({
    required List<Map<String, dynamic>> activeTodayDoses,
    required bool hasActiveCourses,
    DateTime? nowOverride,
  }) {
    if (!hasActiveCourses && activeTodayDoses.isEmpty) {
      return 'No active medicines right now.';
    }
    if (activeTodayDoses.isEmpty) {
      return 'No doses scheduled for today.';
    }

    final nowIst = istNow(override: nowOverride);
    final todayIst = DateTime(nowIst.year, nowIst.month, nowIst.day);

    final untaken = <({Map<String, dynamic> dose, DateTime sched, String status})>[];
    for (final d in activeTodayDoses) {
      final st = (d['status'] ?? 'pending').toString().trim().toLowerCase();
      if (st == 'taken' || st == 'cancelled') continue;

      DateTime? sched;
      final explicitHhmm = (d['time_hhmm'] ?? '').toString().trim();
      final norm = normalizeHhmm(explicitHhmm);
      if (norm != null) {
        final p = parseHhmm(norm);
        sched = DateTime(todayIst.year, todayIst.month, todayIst.day, p.hour, p.minute);
      } else {
        final rawDt = (d['scheduled_at'] ?? d['scheduled_time'] ?? '').toString();
        final parsed = DateTime.tryParse(rawDt);
        if (parsed != null) {
          final ist = toIstWallClock(parsed);
          sched = DateTime(todayIst.year, todayIst.month, todayIst.day, ist.hour, ist.minute);
        }
      }
      if (sched != null) {
        untaken.add((dose: d, sched: sched, status: st));
      }
    }

    if (untaken.isEmpty) {
      return 'All doses taken for today.';
    }

    untaken.sort((a, b) => a.sched.compareTo(b.sched));

    // Check upcoming doses first (still ahead of nowIst)
    final upcoming = untaken.where((e) => e.sched.isAfter(nowIst)).toList();
    final passed = untaken.where((e) => !e.sched.isAfter(nowIst)).toList();

    if (passed.isNotEmpty) {
      final overdue = passed.last;
      final medName =
          (overdue.dose['medicine_name'] ?? overdue.dose['name'] ?? 'medicine')
              .toString()
              .trim();
      final timeLabel = formatTime12h(
        '${overdue.sched.hour.toString().padLeft(2, '0')}:${overdue.sched.minute.toString().padLeft(2, '0')}',
      );
      final prefix = (overdue.status == 'missed' || overdue.status == 'not_taken')
          ? 'Missed'
          : 'Pending';
      return '$prefix: $medName from $timeLabel — mark Taken if you already had it.';
    }

    final next = upcoming.first;
    final medName =
        (next.dose['medicine_name'] ?? next.dose['name'] ?? 'medicine')
            .toString()
            .trim();
    final hhmm =
        '${next.sched.hour.toString().padLeft(2, '0')}:${next.sched.minute.toString().padLeft(2, '0')}';
    final timeLabel = formatTime12h(hhmm);
    final food = (next.dose['meal_instruction'] ??
            next.dose['meal_timing'] ??
            next.dose['timing'] ??
            next.dose['instructions'] ??
            '')
        .toString()
        .toLowerCase();
    final minsUntil = next.sched.difference(nowIst).inMinutes;

    if (food.contains('after') && minsUntil <= 180) {
      final mealWord = next.sched.hour < 12
          ? 'breakfast'
          : (next.sched.hour < 17 ? 'lunch' : 'dinner');
      return 'You have $medName at $timeLabel. Have your $mealWord soon so you can take it after food.';
    }
    if (food.contains('before') && minsUntil <= 120) {
      return 'You have $medName at $timeLabel. Take it before your meal.';
    }
    return 'Next dose: $medName at $timeLabel today.';
  }
}
