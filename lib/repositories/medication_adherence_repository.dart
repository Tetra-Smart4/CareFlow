import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/medication_adherence.dart';

class RecoveryProgressSummary {
  final int takenCount;
  final int missedCount;
  final int pendingCount;
  final int streakCount;
  final int adherencePercent;
  final int remainingDays;
  final int activeMedicinesCount;
  final String guidanceMessage;
  final bool isAiGenerated;

  const RecoveryProgressSummary({
    required this.takenCount,
    required this.missedCount,
    required this.pendingCount,
    required this.streakCount,
    required this.adherencePercent,
    required this.remainingDays,
    required this.activeMedicinesCount,
    required this.guidanceMessage,
    this.isAiGenerated = false,
  });
}

class MedicationAdherenceRepository {
  SupabaseClient get _client => Supabase.instance.client;

  /// Pure computation helper for AI Recovery & Course Progress metrics and
  /// everyday-language recovery guidance.
  static RecoveryProgressSummary computeRecoverySummary({
    required List<Map<String, dynamic>> doses,
    required List<Map<String, dynamic>> prescriptions,
    DateTime? now,
  }) {
    final referenceNow = now ?? DateTime.now();
    var taken = 0;
    var missed = 0;
    var pending = 0;

    final completedSorted = <Map<String, dynamic>>[];
    String? detectedTiming;

    for (final d in doses) {
      final rawStatus = (d['status'] ?? 'pending').toString().trim().toLowerCase();
      final instr = (d['instructions'] ?? '').toString().toLowerCase();
      if (detectedTiming == null) {
        if (instr.contains('after food') || instr.contains('after meal')) {
          detectedTiming = 'after food';
        } else if (instr.contains('before food') ||
            instr.contains('empty stomach')) {
          detectedTiming = 'before food';
        }
      }

      if (rawStatus == 'taken') {
        taken++;
        completedSorted.add({...d, '_normStatus': 'taken'});
      } else if (rawStatus == 'missed' ||
          rawStatus == 'not_taken' ||
          rawStatus == 'nottaken' ||
          rawStatus == 'skipped' ||
          rawStatus == 'unconfirmed') {
        missed++;
        completedSorted.add({...d, '_normStatus': 'missed'});
      } else {
        pending++;
      }
    }

    completedSorted.sort((a, b) {
      final tB = (b['scheduled_time'] ?? b['created_at'] ?? '').toString();
      final tA = (a['scheduled_time'] ?? a['created_at'] ?? '').toString();
      return tB.compareTo(tA);
    });

    var streak = 0;
    for (final item in completedSorted) {
      if (item['_normStatus'] == 'taken') {
        streak++;
      } else {
        break;
      }
    }

    var activeCount = 0;
    var maxRemainingDays = 0;
    final todayDate = DateTime(
      referenceNow.year,
      referenceNow.month,
      referenceNow.day,
    );

    for (final rx in prescriptions) {
      final status = (rx['status'] ?? 'active').toString().toLowerCase();
      if (status != 'active' && status != 'scheduled') continue;
      activeCount++;

      final rxInstr = (rx['instructions'] ?? rx['timing_label'] ?? '')
          .toString()
          .toLowerCase();
      if (detectedTiming == null) {
        if (rxInstr.contains('after food') || rxInstr.contains('after meal')) {
          detectedTiming = 'after food';
        } else if (rxInstr.contains('before food')) {
          detectedTiming = 'before food';
        }
      }

      DateTime? endDate;
      final rawEnd = rx['end_date']?.toString();
      if (rawEnd != null && rawEnd.isNotEmpty) {
        final parsed = DateTime.tryParse(rawEnd);
        if (parsed != null) {
          endDate = DateTime(parsed.year, parsed.month, parsed.day);
        }
      }

      if (endDate == null) {
        final rawStart = rx['start_date']?.toString() ?? rx['created_at']?.toString();
        final startParsed =
            rawStart != null ? DateTime.tryParse(rawStart) : null;
        final startDay = startParsed != null
            ? DateTime(startParsed.year, startParsed.month, startParsed.day)
            : todayDate;
        final durText = (rx['duration'] ?? '').toString();
        final match = RegExp(r'(\d+)').firstMatch(durText);
        final days = match != null ? (int.tryParse(match.group(1)!) ?? 5) : 5;
        endDate = startDay.add(Duration(days: (days - 1).clamp(0, 90)));
      }

      final diff = endDate.difference(todayDate).inDays + 1;
      if (diff > maxRemainingDays) {
        maxRemainingDays = diff;
      }
    }

    if (maxRemainingDays == 0 && pending > 0) {
      maxRemainingDays = 1;
    }

    final totalDone = taken + missed;
    final pct =
        totalDone > 0 ? ((taken / totalDone) * 100).round().clamp(0, 100) : 100;
    final timingHint = detectedTiming ?? 'after food';
    final daysPhrase =
        '$maxRemainingDays ${maxRemainingDays == 1 ? 'day' : 'days'}';

    late final String message;
    if (missed == 0 && taken > 0) {
      if (maxRemainingDays > 0) {
        message =
            'You have taken $pct% of your tablets on time. Only $daysPhrase left in your course—continue taking your doses $timingHint for a full recovery.';
      } else {
        message =
            'Great job! You have taken $pct% of your scheduled tablets on time ($taken of $taken). Keep following healthy habits as you finish your recovery.';
      }
    } else if (missed > 0) {
      final courseNote = maxRemainingDays > 0
          ? 'Finishing the remaining $daysPhrase of your course'
          : 'Taking your remaining doses consistently';
      message =
          'You have taken $pct% of your tablets ($taken of $totalDone), with $missed missed. $courseNote helps stop symptoms from coming back—try taking each dose $timingHint.';
    } else {
      final medsLabel = activeCount > 0 ? activeCount : 1;
      message =
          'You have $medsLabel medicine${medsLabel == 1 ? '' : 's'} active${maxRemainingDays > 0 ? ' with $daysPhrase left in your course' : ''}. Tap TAKEN when you finish each dose to track your recovery.';
    }

    return RecoveryProgressSummary(
      takenCount: taken,
      missedCount: missed,
      pendingCount: pending,
      streakCount: streak,
      adherencePercent: pct,
      remainingDays: maxRemainingDays,
      activeMedicinesCount: activeCount,
      guidanceMessage: message,
      isAiGenerated: false,
    );
  }

  /// Fetches doses scheduled for today in the patient's local timezone
  Future<List<MedicationAdherence>> getTodayDoses(String patientId) async {
    try {
      final now = DateTime.now();
      final startOfDay =
          DateTime(now.year, now.month, now.day).toUtc().toIso8601String();
      final endOfDay = DateTime(now.year, now.month, now.day, 23, 59, 59, 999)
          .toUtc()
          .toIso8601String();

      final data = await _client
          .from('careflow_medication_adherence')
          .select()
          .eq('patient_id', patientId)
          .gte('scheduled_time', startOfDay)
          .lte('scheduled_time', endOfDay)
          .order('scheduled_time', ascending: true);

      return (data as List).map((e) => MedicationAdherence.fromJson(e)).toList();
    } catch (e) {
      debugPrint('Error fetching today doses: $e');
      return [];
    }
  }

  /// Fetches dose history for a patient
  Future<List<MedicationAdherence>> getDoseHistory(
    String patientId, {
    int limit = 50,
  }) async {
    try {
      final data = await _client
          .from('careflow_medication_adherence')
          .select()
          .eq('patient_id', patientId)
          .order('scheduled_time', ascending: false)
          .limit(limit);

      return (data as List).map((e) => MedicationAdherence.fromJson(e)).toList();
    } catch (e) {
      debugPrint('Error fetching dose history: $e');
      return [];
    }
  }

  /// Fetches permanent dose logs from `medication_dose_logs`.
  Future<List<Map<String, dynamic>>> getDoseLogs(
    String patientId, {
    int limit = 100,
  }) async {
    try {
      final data = await _client
          .from('medication_dose_logs')
          .select()
          .eq('patient_id', patientId)
          .order('scheduled_time', ascending: false)
          .limit(limit);
      return List<Map<String, dynamic>>.from(data);
    } catch (_) {
      return [];
    }
  }

  /// Permanently logs a dose (`taken` or `missed`) in `medication_dose_logs` &
  /// `careflow_medication_adherence`, and alerts emergency caretaker on missed.
  Future<Map<String, dynamic>> logDosePermanent({
    String? doseId,
    String? prescriptionId,
    required String patientId,
    required String medicineName,
    String? dosage,
    String? scheduledTime,
    required String status,
    String? reason,
  }) async {
    final normalizedStatus =
        status.toLowerCase() == 'taken' ? 'taken' : 'missed';

    try {
      final res = await _client.rpc(
        'careflow_log_dose_and_alert_caretaker',
        params: {
          if (doseId != null && doseId.isNotEmpty) 'p_dose_id': doseId,
          if (prescriptionId != null && prescriptionId.isNotEmpty)
            'p_prescription_id': prescriptionId,
          'p_medicine_name': medicineName,
          if (dosage != null && dosage.isNotEmpty) 'p_dosage': dosage,
          if (scheduledTime != null && scheduledTime.isNotEmpty)
            'p_scheduled_time': scheduledTime,
          'p_status': normalizedStatus,
          if (reason != null && reason.isNotEmpty) 'p_reason': reason,
        },
      );
      if (res is Map) {
        return Map<String, dynamic>.from(res);
      }
    } catch (e) {
      debugPrint('careflow_log_dose_and_alert_caretaker RPC fallback: $e');
    }

    // Resilient direct fallback
    if (doseId != null && doseId.isNotEmpty) {
      if (normalizedStatus == 'taken') {
        await confirmDoseTaken(doseId);
      } else {
        await reportDoseNotTaken(doseId, reason: reason);
      }
    }

    try {
      await _client.from('medication_dose_logs').insert({
        'patient_id': patientId,
        if (prescriptionId != null && prescriptionId.isNotEmpty)
          'prescription_id': prescriptionId,
        if (doseId != null && doseId.isNotEmpty) 'adherence_id': doseId,
        'medicine_name': medicineName,
        'dosage': dosage,
        'scheduled_time':
            scheduledTime ?? DateTime.now().toUtc().toIso8601String(),
        'status': normalizedStatus,
        if (normalizedStatus == 'taken')
          'taken_at': DateTime.now().toUtc().toIso8601String(),
        'reported_at': DateTime.now().toUtc().toIso8601String(),
        'notes': ?reason,
      });
    } catch (_) {}

    return {'success': true, 'status': normalizedStatus};
  }

  /// Adds an add-only medicine for [patientId] into `careflow_prescriptions`,
  /// optionally stores caretaker details in `emergency_contacts`, and generates
  /// scheduled doses immediately so the patient never loses history.
  Future<Map<String, dynamic>> addSelfManagedMedicine({
    required String patientId,
    required String medicineName,
    required String dosage,
    required String frequency,
    required String timingLabel,
    required String duration,
    required List<String> administrationTimes,
    String? emergencyContactName,
    String? emergencyContactPhone,
  }) async {
    final todayStr = DateTime.now().toIso8601String().split('T').first;
    final durMatch = RegExp(r'(\d+)').firstMatch(duration);
    final durationDays =
        durMatch != null ? (int.tryParse(durMatch.group(1)!) ?? 5) : 5;
    final endDateStr = DateTime.now()
        .add(Duration(days: (durationDays - 1).clamp(0, 90)))
        .toIso8601String()
        .split('T')
        .first;
    final instructions = '$timingLabel • Self-added ($frequency, $duration)';

    final inserted = await _client
        .from('careflow_prescriptions')
        .insert({
          'patient_id': patientId,
          'added_by_role': 'patient',
          'medicine_name': medicineName.trim(),
          'dosage': dosage.trim().isEmpty ? '1 Tablet' : dosage.trim(),
          'frequency': frequency,
          'timing_label': timingLabel,
          'duration': duration,
          'instructions': instructions,
          'start_date': todayStr,
          'end_date': endDateStr,
          'administration_times': administrationTimes,
          'status': 'active',
          if (emergencyContactName != null &&
              emergencyContactName.trim().isNotEmpty)
            'emergency_contact_name': emergencyContactName.trim(),
          if (emergencyContactPhone != null &&
              emergencyContactPhone.trim().isNotEmpty)
            'emergency_contact_phone': emergencyContactPhone.trim(),
          'medicines': [
            {
              'medicine_name': medicineName.trim(),
              'dosage': dosage.trim().isEmpty ? '1 Tablet' : dosage.trim(),
              'frequency': frequency,
              'timing': timingLabel,
              'duration': duration,
              'instructions': instructions,
            },
          ],
        })
        .select()
        .single();

    final rxId = inserted['id']?.toString();
    var generatedCount = 0;

    if (rxId != null && rxId.isNotEmpty) {
      final rpcRes = await generateDosesForPrescription(rxId);
      generatedCount = (rpcRes['doses_created'] as num?)?.toInt() ?? 0;
    }

    if (generatedCount == 0) {
      final now = DateTime.now();
      for (final timeStr in administrationTimes) {
        final parts = timeStr.split(':');
        final h = int.tryParse(parts.first) ?? 8;
        final m = parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0;
        final sched = DateTime(now.year, now.month, now.day, h, m).toUtc();
        try {
          await _client.from('careflow_medication_adherence').insert({
            'patient_id': patientId,
            'prescription_id': ?rxId,
            'medicine_name': medicineName.trim(),
            'dosage': dosage.trim().isEmpty ? '1 Tablet' : dosage.trim(),
            'instructions': instructions,
            'status': 'scheduled',
            'scheduled_time': sched.toIso8601String(),
            'escalation_status': 'pending',
          });
        } catch (_) {}
      }
    }

    if (emergencyContactName != null &&
        emergencyContactName.trim().isNotEmpty &&
        emergencyContactPhone != null &&
        emergencyContactPhone.trim().isNotEmpty) {
      try {
        await _client.from('emergency_contacts').insert({
          'patient_id': patientId,
          'name': emergencyContactName.trim(),
          'relationship': 'Caretaker',
          'phone': emergencyContactPhone.trim(),
          'notify_on_missed_dose': true,
        });
      } catch (_) {}
    }

    return Map<String, dynamic>.from(inserted);
  }

  /// Computes adherence & course progress and optionally enriches the guidance
  /// with everyday recovery messaging from `careflow-health-chat`.
  Future<RecoveryProgressSummary> analyzeRecoveryProgress(
    String patientId, {
    List<Map<String, dynamic>>? doses,
    List<Map<String, dynamic>>? prescriptions,
    bool enrichWithAi = true,
  }) async {
    var resolvedDoses = doses;
    var resolvedPrescriptions = prescriptions;

    if (resolvedDoses == null) {
      try {
        final [adhRows, logRows] = await Future.wait([
          getDoseHistory(patientId, limit: 100),
          getDoseLogs(patientId, limit: 100),
        ]);
        final adherenceList = adhRows as List<MedicationAdherence>;
        final logList = logRows as List<Map<String, dynamic>>;

        final byAdhId = <String, Map<String, dynamic>>{};
        final combined = <Map<String, dynamic>>[];

        for (final log in logList) {
          final aid = log['adherence_id']?.toString() ?? '';
          if (aid.isNotEmpty) byAdhId[aid] = log;
          combined.add(log);
        }
        for (final a in adherenceList) {
          if (byAdhId.containsKey(a.id)) continue;
          combined.add({
            'id': a.id,
            'medicine_name': a.medicineName,
            'dosage': a.dosage,
            'instructions': a.instructions,
            'status': a.status.toDbString(),
            'scheduled_time': a.scheduledTime.toIso8601String(),
          });
        }
        resolvedDoses = combined;
      } catch (_) {
        resolvedDoses = [];
      }
    }

    if (resolvedPrescriptions == null) {
      try {
        final raw = await _client
            .from('careflow_prescriptions')
            .select()
            .eq('patient_id', patientId)
            .order('created_at', ascending: false);
        resolvedPrescriptions = List<Map<String, dynamic>>.from(raw);
      } catch (_) {
        resolvedPrescriptions = [];
      }
    }

    final baseSummary = computeRecoverySummary(
      doses: resolvedDoses,
      prescriptions: resolvedPrescriptions,
    );

    if (!enrichWithAi ||
        (baseSummary.takenCount + baseSummary.missedCount) == 0) {
      return baseSummary;
    }

    try {
      final prompt = baseSummary.missedCount == 0
          ? 'In 2 simple everyday sentences with no medical jargon, encourage a patient who took ${baseSummary.adherencePercent}% of their tablets (${baseSummary.takenCount} doses) with ${baseSummary.remainingDays} days left in their course.'
          : 'In 2 simple everyday sentences with no medical jargon, gently remind a patient who took ${baseSummary.adherencePercent}% of tablets with ${baseSummary.missedCount} missed doses and ${baseSummary.remainingDays} days left why finishing the full course matters.';

      final res = await _client.functions
          .invoke(
            'careflow-health-chat',
            body: {
              'message': prompt,
              'mode': 'care_procedure',
            },
          )
          .timeout(const Duration(seconds: 4));

      String? aiText;
      if (res.data is Map && res.data['response'] != null) {
        aiText = res.data['response'].toString().trim();
      } else if (res.data is String) {
        final decoded = jsonDecode(res.data as String);
        if (decoded is Map && decoded['response'] != null) {
          aiText = decoded['response'].toString().trim();
        }
      }
      if (aiText != null && aiText.isNotEmpty) {
        final clean = aiText
            .replaceAll(RegExp(r'\s*\n+\s*'), ' ')
            .replaceAll(RegExp(r'^\d+\.\s*'), '')
            .trim();
        if (clean.length >= 24) {
          return RecoveryProgressSummary(
            takenCount: baseSummary.takenCount,
            missedCount: baseSummary.missedCount,
            pendingCount: baseSummary.pendingCount,
            streakCount: baseSummary.streakCount,
            adherencePercent: baseSummary.adherencePercent,
            remainingDays: baseSummary.remainingDays,
            activeMedicinesCount: baseSummary.activeMedicinesCount,
            guidanceMessage: clean,
            isAiGenerated: true,
          );
        }
      }
    } catch (_) {
      // Non-blocking fallback to deterministic everyday guidance
    }

    return baseSummary;
  }

  /// Patient confirms dose taken using server-time security definer operation
  Future<Map<String, dynamic>> confirmDoseTaken(String doseId) async {
    try {
      final res = await _client.rpc(
        'careflow_confirm_dose_taken',
        params: {'p_dose_id': doseId},
      );
      return Map<String, dynamic>.from(res as Map);
    } catch (e) {
      debugPrint('Error confirming dose taken: $e');
      try {
        await _client
            .from('careflow_medication_adherence')
            .update({
              'status': 'taken',
              'taken_at': DateTime.now().toUtc().toIso8601String(),
              'reported_at': DateTime.now().toUtc().toIso8601String(),
              'escalation_status': 'resolved',
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            })
            .eq('id', doseId);
        return {'success': true, 'status': 'taken'};
      } catch (fallbackError) {
        return {'success': false, 'error': fallbackError.toString()};
      }
    }
  }

  /// Patient explicitly reports dose not taken with optional reason
  Future<Map<String, dynamic>> reportDoseNotTaken(
    String doseId, {
    String? reason,
  }) async {
    try {
      final res = await _client.rpc(
        'careflow_report_dose_not_taken',
        params: {'p_dose_id': doseId, 'p_reason': reason},
      );
      return Map<String, dynamic>.from(res as Map);
    } catch (e) {
      debugPrint('Error reporting dose not taken: $e');
      try {
        await _client
            .from('careflow_medication_adherence')
            .update({
              'status': 'not_taken',
              'reported_at': DateTime.now().toUtc().toIso8601String(),
              'patient_notes': reason,
              'escalation_status': 'escalated',
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            })
            .eq('id', doseId);
        return {'success': true, 'status': 'not_taken'};
      } catch (fallbackError) {
        return {'success': false, 'error': fallbackError.toString()};
      }
    }
  }

  /// Generates scheduled doses for a saved prescription
  Future<Map<String, dynamic>> generateDosesForPrescription(
    String prescriptionId,
  ) async {
    try {
      final res = await _client.rpc(
        'careflow_generate_doses_for_prescription',
        params: {'p_prescription_id': prescriptionId},
      );
      return Map<String, dynamic>.from(res as Map);
    } catch (e) {
      debugPrint('Error generating doses: $e');
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Claims and processes due doses atomically (runs scheduler)
  Future<Map<String, dynamic>> triggerDueDoseScheduler({int limit = 50}) async {
    try {
      final res = await _client.rpc(
        'careflow_claim_and_process_due_doses',
        params: {'p_limit': limit},
      );
      return Map<String, dynamic>.from(res as Map);
    } catch (e) {
      debugPrint('Error claiming due doses: $e');
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Fetches medication alert consents for a patient
  Future<List<Map<String, dynamic>>> getConsents(String patientId) async {
    try {
      final data = await _client
          .from('careflow_medication_alert_consents')
          .select()
          .eq('patient_id', patientId);
      return List<Map<String, dynamic>>.from(data);
    } catch (_) {
      return [];
    }
  }

  /// Updates or inserts a medication alert consent
  Future<bool> setConsent({
    required String patientId,
    required String contactType,
    String? familyUserId,
    String? emergencyContactId,
    required bool granted,
  }) async {
    try {
      final payload = <String, dynamic>{
        'patient_id': patientId,
        'contact_type': contactType,
        'medication_alert_permission': granted,
        'consent_status': granted ? 'granted' : 'revoked',
        'consented_at': granted ? DateTime.now().toUtc().toIso8601String() : null,
        'revoked_at': granted ? null : DateTime.now().toUtc().toIso8601String(),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };
      if (familyUserId != null) payload['family_user_id'] = familyUserId;
      if (emergencyContactId != null) {
        payload['emergency_contact_id'] = emergencyContactId;
      }

      await _client
          .from('careflow_medication_alert_consents')
          .upsert(payload);
      return true;
    } catch (e) {
      debugPrint('Error updating consent: $e');
      return false;
    }
  }
}
