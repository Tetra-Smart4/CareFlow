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
  final String dosage;
  final String mealInstruction;
  final List<String> reminderTimes; // 24-hour 'HH:mm' strings
  final DateTime startDate;
  final DateTime? endDate;
  final int graceMinutes;
  final bool isActive;
  final DateTime? removedAt;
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
    this.dosage = '1 tablet',
    this.mealInstruction = 'After food',
    this.reminderTimes = const ['09:30', '19:30'],
    required this.startDate,
    this.endDate,
    this.graceMinutes = 30,
    this.isActive = true,
    this.removedAt,
    this.timezone = 'Asia/Kolkata',
    this.createdAt,
  });

  bool get isDoctorPrescribed => source.toLowerCase() == 'doctor';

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
      dosage: (json['dosage'] ?? '1 tablet').toString().trim(),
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
      removedAt: DateTime.tryParse(json['removed_at']?.toString() ?? ''),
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
      'dosage': dosage.trim().isEmpty ? '1 tablet' : dosage.trim(),
      'meal_instruction': mealInstruction.trim().isEmpty
          ? 'After food'
          : mealInstruction.trim(),
      'reminder_times': reminderTimes,
      'start_date': formatDateIso(startDate),
      'end_date': endDate != null ? formatDateIso(endDate!) : null,
      'grace_minutes': graceMinutes,
      'is_active': isActive,
      if (removedAt != null) 'removed_at': removedAt!.toUtc().toIso8601String(),
      'timezone': timezone,
    };
  }

  MedicationReminder copyWith({
    String? id,
    String? medicineName,
    String? dosage,
    String? mealInstruction,
    List<String>? reminderTimes,
    DateTime? startDate,
    DateTime? endDate,
    bool clearEndDate = false,
    int? graceMinutes,
    bool? isActive,
    DateTime? removedAt,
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
      dosage: dosage ?? this.dosage,
      mealInstruction: mealInstruction ?? this.mealInstruction,
      reminderTimes: reminderTimes ?? this.reminderTimes,
      startDate: startDate ?? this.startDate,
      endDate: clearEndDate ? null : (endDate ?? this.endDate),
      graceMinutes: graceMinutes ?? this.graceMinutes,
      isActive: isActive ?? this.isActive,
      removedAt: removedAt ?? this.removedAt,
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
    final rawStatus = row['status']?.toString().trim().toLowerCase() ?? '';
    if (rawStatus == 'completed' ||
        rawStatus == 'discontinued' ||
        rawStatus == 'cancelled' ||
        rawStatus == 'paused') {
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
