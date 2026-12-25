import 'package:supabase_flutter/supabase_flutter.dart';

/// Pure red-flag & specialty evaluation result for pre-visit symptom triage.
class SymptomTriageResult {
  final bool isRedFlag;
  final String bodyArea;
  final String recommendedSpecialty;
  final List<String> triageSteps;
  final List<Map<String, dynamic>> matchedClinics;

  const SymptomTriageResult({
    required this.isRedFlag,
    required this.bodyArea,
    required this.recommendedSpecialty,
    required this.triageSteps,
    this.matchedClinics = const [],
  });
}

/// Structured output from Doctor Speak-to-Prescribe dictation.
class SpokenPrescriptionResult {
  final String dictatedNotes;
  final String diagnosis;
  final List<Map<String, dynamic>> medicines;
  final List<String> patientNumberedCareSteps;

  const SpokenPrescriptionResult({
    required this.dictatedNotes,
    required this.diagnosis,
    required this.medicines,
    required this.patientNumberedCareSteps,
  });
}

/// Aggregated Clinic & Platform Admin real-time operational impact metrics.
class ClinicImpactMetrics {
  final int totalQrCheckIns;
  final int receptionMinutesSaved;
  final double medicationAdherencePercent;
  final int earlyRiskAlertsFlagged;
  final int waitlistSlotsRefilled;

  const ClinicImpactMetrics({
    required this.totalQrCheckIns,
    required this.receptionMinutesSaved,
    required this.medicationAdherencePercent,
    required this.earlyRiskAlertsFlagged,
    required this.waitlistSlotsRefilled,
  });
}

class NextGenPreventiveService {
  NextGenPreventiveService({this.testClient});

  final SupabaseClient? testClient;
  SupabaseClient get client => testClient ?? Supabase.instance.client;

  static final RegExp _redFlagRegex = RegExp(
    r'\b(chest pain|shortness of breath|trouble breathing|difficulty breathing|not breathing|unconscious|passed out|severe bleeding|heavy bleeding|road accident|stroke|slurred speech|face droop|seizure|fits|snake bite|suicidal)\b',
    caseSensitive: false,
  );

  /// Pure deterministic triage evaluator used both offline and in unit tests.
  static SymptomTriageResult evaluateTriageLocally({
    required String symptoms,
    required String bodyArea,
    List<Map<String, dynamic>> matchedClinics = const [],
  }) {
    final text = '${bodyArea.trim()} ${symptoms.trim()}';
    final isRedFlag = _redFlagRegex.hasMatch(text);
    final lower = text.toLowerCase();

    var specialty = 'General Physician';
    if (RegExp(r'\b(chest|heart|palpitation|bp)\b').hasMatch(lower)) {
      specialty = 'Cardiology';
    } else if (RegExp(r'\b(skin|rash|itch|allergy|acne)\b').hasMatch(lower)) {
      specialty = 'Dermatology';
    } else if (RegExp(r'\b(joint|knee|back|bone|fracture|sprain)\b').hasMatch(lower)) {
      specialty = 'Orthopedics';
    } else if (RegExp(r'\b(ear|nose|throat|sinus|tonsil|headache)\b').hasMatch(lower)) {
      specialty = 'ENT';
    } else if (RegExp(r'\b(stomach|abdomen|acidity|nausea|vomit|diarrhea)\b').hasMatch(lower)) {
      specialty = 'Gastroenterology';
    } else if (RegExp(r'\b(child|baby|infant)\b').hasMatch(lower)) {
      specialty = 'Pediatrics';
    } else if (RegExp(r'\b(period|pregnan|gynec|pelvic)\b').hasMatch(lower)) {
      specialty = 'Gynecology';
    }

    final steps = isRedFlag
        ? <String>[
            '1. Call Emergency Ambulance 108 or 112 right away and alert your emergency contact.',
            '2. Sit or lie down safely and do not drive yourself to the hospital.',
            '3. Visit the nearest emergency clinic or hospital immediately.',
          ]
        : <String>[
            '1. Your ${bodyArea.toLowerCase()} symptoms match an in-person checkup with a $specialty doctor.',
            '2. Drink clean water, rest well, and avoid taking unprescribed medicines.',
            '3. Tap a nearby approved clinic below to book an in-clinic visit.',
          ];

    return SymptomTriageResult(
      isRedFlag: isRedFlag,
      bodyArea: bodyArea,
      recommendedSpecialty: specialty,
      triageSteps: steps,
      matchedClinics: matchedClinics,
    );
  }

  /// Pure deterministic Speak-to-Prescribe parser used both as an offline
  /// fallback and for unit testing.
  static SpokenPrescriptionResult parseSpokenPrescriptionLocally(
    String dictatedNotes, {
    String diagnosis = '',
  }) {
    final meds = <Map<String, dynamic>>[];
    final clauses = dictatedNotes
        .split(RegExp(r'[.;\n]+|\band\b', caseSensitive: false))
        .map((c) => c.trim())
        .where((c) => c.isNotEmpty);

    for (final clause in clauses) {
      final medMatch = RegExp(
        r'(?:prescribe|give|take|start|tab(?:let)?\.?|cap(?:sule)?\.?|syp\.?)?\s*([A-Za-z][A-Za-z0-9-]+(?:\s+\d+(?:\s*mg|\s*ml)?)?)',
        caseSensitive: false,
      ).firstMatch(clause);
      final candidate = medMatch?.group(1)?.trim() ?? '';
      final firstWord = candidate.split(' ').first.toLowerCase();
      if (candidate.length >= 3 &&
          !const {
            'rest',
            'drink',
            'avoid',
            'warm',
            'gargle',
            'steam',
            'follow',
            'review',
            'patient',
            'has',
            'with',
            'after',
            'before',
          }.contains(firstWord)) {
        final lowerClause = clause.toLowerCase();
        final freq = RegExp(r'\b(thrice|three times|1-1-1|tid)\b')
                .hasMatch(lowerClause)
            ? '1-1-1'
            : RegExp(r'\b(once|1-0-0|0-0-1|od|night|bedtime)\b')
                    .hasMatch(lowerClause)
                ? (RegExp(r'\b(night|bedtime)\b').hasMatch(lowerClause)
                    ? '0-0-1'
                    : '1-0-0')
                : '1-0-1';
        final timing = RegExp(r'before\s+food|empty\s+stomach').hasMatch(lowerClause)
            ? 'Before Food'
            : 'After Food';
        final durMatch = RegExp(r'(\d+)\s*(day|days|week|weeks)', caseSensitive: false)
            .firstMatch(clause);
        final duration = durMatch != null
            ? '${durMatch.group(1)} ${durMatch.group(2)!.toLowerCase().startsWith('w') ? 'Weeks' : 'Days'}'
            : '5 Days';
        final doseMatch = RegExp(r'(\d+\s*(?:mg|ml|mcg|g))', caseSensitive: false)
            .firstMatch(clause);
        meds.add({
          'medicine_name': candidate,
          'dosage': doseMatch?.group(1) ?? '1 tablet',
          'frequency': freq,
          'timing': timing,
          'duration': duration,
          'instructions': '$freq • $timing • $duration',
        });
      }
    }

    final careSteps = <String>[
      '1. Take every prescribed medicine on time without skipping doses.',
      '2. Drink plenty of clean water and eat warm, home-cooked meals.',
      '3. Rest well and visit the clinic if symptoms worsen or do not improve.',
    ];

    return SpokenPrescriptionResult(
      dictatedNotes: dictatedNotes.trim(),
      diagnosis: diagnosis,
      medicines: meds,
      patientNumberedCareSteps: careSteps,
    );
  }

  /// Loads open (`active` or `booked`) `early_risk_alerts` for [patientId].
  /// Excludes `resolved` and `dismissed` alerts so stale "Book now" prompts never repeat.
  Future<List<Map<String, dynamic>>> loadActiveEarlyRiskAlerts(
    String patientId,
  ) async {
    try {
      dynamic rows;
      try {
        rows = await client
            .from('early_risk_alerts')
            .select()
            .eq('patient_id', patientId)
            .inFilter('status', ['active', 'booked'])
            .order('created_at', ascending: false)
            .limit(10);
      } catch (_) {
        rows = await client
            .from('early_risk_alerts')
            .select()
            .eq('patient_id', patientId)
            .order('created_at', ascending: false)
            .limit(10);
      }
      return List<Map<String, dynamic>>.from(rows as List).where((a) {
        final st = (a['status'] ?? 'active').toString().trim().toLowerCase();
        if (st == 'resolved' || st == 'dismissed') return false;
        if (a['doctor_reviewed'] == true && !a.containsKey('status')) {
          return false;
        }
        return true;
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Transitions an `early_risk_alerts` row to `active`, `booked`, `resolved`, or `dismissed`.
  Future<bool> updateAlertStatus({
    required String alertId,
    required String status,
    String? resolutionNote,
  }) async {
    final norm = status.trim().toLowerCase();
    if (!const {'active', 'booked', 'resolved', 'dismissed'}.contains(norm)) {
      return false;
    }
    try {
      final nowIso = DateTime.now().toUtc().toIso8601String();
      final payload = <String, dynamic>{
        'status': norm,
        'updated_at': nowIso,
        if (norm == 'resolved' || norm == 'dismissed') 'resolved_at': nowIso,
        if (resolutionNote != null && resolutionNote.trim().isNotEmpty)
          'resolution_note': resolutionNote.trim(),
      };
      await client
          .from('early_risk_alerts')
          .update(payload)
          .eq('id', alertId);
      return true;
    } catch (_) {
      // Fallback if 20261229000000 status column is not yet deployed
      try {
        if (norm == 'resolved' || norm == 'dismissed') {
          await client
              .from('early_risk_alerts')
              .update({
                'doctor_reviewed': true,
                'reviewed_at': DateTime.now().toUtc().toIso8601String(),
              })
              .eq('id', alertId);
          return true;
        }
      } catch (_) {}
      return false;
    }
  }

  /// Loads recent `symptom_triage_logs` for [patientId] (used in Doctor QR view).
  Future<List<Map<String, dynamic>>> loadRecentTriageLogs(
    String patientId,
  ) async {
    try {
      final rows = await client
          .from('symptom_triage_logs')
          .select()
          .eq('patient_id', patientId)
          .order('created_at', ascending: false)
          .limit(5);
      return List<Map<String, dynamic>>.from(rows);
    } catch (_) {
      return const [];
    }
  }

  /// Runs Pre-Visit Symptom Triage via `careflow-health-chat` (Mode A) with
  /// clean local fallback.
  Future<SymptomTriageResult> runSymptomTriage({
    required String symptoms,
    required String bodyArea,
    String? dependentId,
    Map<String, dynamic>? location,
  }) async {
    try {
      final res = await client.functions.invoke(
        'careflow-health-chat',
        body: {
          'action': 'symptom_triage',
          'symptoms': symptoms,
          'body_area': bodyArea,
          'dependent_id': ?dependentId,
          if (location != null && location.isNotEmpty) 'location': location,
        },
      );
      if (res.data is Map) {
        final data = Map<String, dynamic>.from(res.data as Map);
        final steps = (data['triage_steps'] as List? ?? const [])
            .map((e) => e.toString())
            .toList();
        final clinics = (data['matched_clinics'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        if (steps.isNotEmpty) {
          return SymptomTriageResult(
            isRedFlag: data['is_red_flag'] == true,
            bodyArea: (data['body_area'] ?? bodyArea).toString(),
            recommendedSpecialty:
                (data['recommended_specialty'] ?? 'General Physician').toString(),
            triageSteps: steps,
            matchedClinics: clinics,
          );
        }
      }
    } catch (_) {}

    return evaluateTriageLocally(symptoms: symptoms, bodyArea: bodyArea);
  }

  /// Smart One-Tap Reschedule / Free Slot backed by `careflow_reschedule_and_fill_waitlist`.
  Future<Map<String, dynamic>> rescheduleOrFreeSlot({
    required String appointmentId,
    DateTime? newDate,
    String? newTime24h,
    bool freeSlot = false,
  }) async {
    final newDateStr = newDate == null
        ? null
        : '${newDate.year.toString().padLeft(4, '0')}-${newDate.month.toString().padLeft(2, '0')}-${newDate.day.toString().padLeft(2, '0')}';

    final res = await client.rpc(
      'careflow_reschedule_and_fill_waitlist',
      params: {
        'p_appointment_id': appointmentId,
        'p_new_date': ?newDateStr,
        if (newTime24h != null && newTime24h.isNotEmpty) 'p_new_time': newTime24h,
        'p_action': freeSlot ? 'free_slot' : 'reschedule',
      },
    );
    if (res is Map) {
      return Map<String, dynamic>.from(res);
    }
    return const {'success': true, 'waitlist_filled': false};
  }

  /// Joins `appointment_waitlist` when a slot is full.
  Future<void> joinWaitlist({
    required String patientId,
    required String clinicId,
    required String doctorId,
    required DateTime preferredDate,
    String? reason,
  }) async {
    final dateStr =
        '${preferredDate.year.toString().padLeft(4, '0')}-${preferredDate.month.toString().padLeft(2, '0')}-${preferredDate.day.toString().padLeft(2, '0')}';
    await client.from('appointment_waitlist').insert({
      'patient_id': patientId,
      'clinic_id': clinicId,
      'doctor_id': doctorId,
      'preferred_date': dateStr,
      if (reason != null && reason.isNotEmpty) 'reason': reason,
      'status': 'waiting',
    });
  }

  /// Converts doctor's dictated notes into structured medicines + patient-friendly
  /// numbered home-care steps via `careflow-health-chat` (Mode B) with local fallback.
  Future<SpokenPrescriptionResult> structureSpokenPrescription({
    required String dictatedNotes,
    String? patientName,
    String? diagnosis,
  }) async {
    try {
      final res = await client.functions.invoke(
        'careflow-health-chat',
        body: {
          'action': 'speak_to_prescribe',
          'dictated_notes': dictatedNotes,
          'patient_name': ?patientName,
          'diagnosis': ?diagnosis,
        },
      );
      if (res.data is Map) {
        final data = Map<String, dynamic>.from(res.data as Map);
        final meds = (data['structured_medicines'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        final steps = (data['patient_numbered_care_steps'] as List? ?? const [])
            .map((e) => e.toString())
            .toList();
        if (meds.isNotEmpty || steps.isNotEmpty) {
          return SpokenPrescriptionResult(
            dictatedNotes: dictatedNotes,
            diagnosis: (data['diagnosis'] ?? diagnosis ?? '').toString(),
            medicines: meds,
            patientNumberedCareSteps: steps,
          );
        }
      }
    } catch (_) {}

    return parseSpokenPrescriptionLocally(
      dictatedNotes,
      diagnosis: diagnosis ?? '',
    );
  }

  /// Computes real Live Clinic Impact metrics from Supabase tables.
  Future<ClinicImpactMetrics> loadClinicImpactMetrics({String? clinicId}) async {
    var qrCheckIns = 0;
    var takenDoses = 0;
    var totalDoses = 0;
    var riskAlerts = 0;
    var waitlistRefilled = 0;

    try {
      var apptQ = client
          .from('careflow_appointments')
          .select('id, checked_in_at, status');
      if (clinicId != null && clinicId.isNotEmpty) {
        apptQ = apptQ.eq('clinic_id', clinicId);
      }
      final appts = await apptQ.limit(500);
      for (final row in List<Map<String, dynamic>>.from(appts)) {
        final st = (row['status'] ?? '').toString().toLowerCase();
        if (row['checked_in_at'] != null ||
            st == 'checked_in' ||
            st == 'in_consultation' ||
            st == 'completed') {
          qrCheckIns++;
        }
      }
    } catch (_) {}

    try {
      final doseLogs = await client
          .from('medication_dose_logs')
          .select('status')
          .limit(500);
      for (final row in List<Map<String, dynamic>>.from(doseLogs)) {
        final st = (row['status'] ?? '').toString().toLowerCase();
        if (st == 'taken' || st == 'missed' || st == 'not_taken') {
          totalDoses++;
          if (st == 'taken') takenDoses++;
        }
      }
    } catch (_) {}

    try {
      final alerts = await client
          .from('early_risk_alerts')
          .select('id')
          .limit(500);
      riskAlerts = (alerts as List).length;
    } catch (_) {}

    try {
      var wlQ = client
          .from('appointment_waitlist')
          .select('id')
          .eq('status', 'booked');
      if (clinicId != null && clinicId.isNotEmpty) {
        wlQ = wlQ.eq('clinic_id', clinicId);
      }
      final wl = await wlQ.limit(500);
      waitlistRefilled = (wl as List).length;
    } catch (_) {}

    final adherencePct = totalDoses > 0 ? (takenDoses * 100.0) / totalDoses : 0.0;
    return ClinicImpactMetrics(
      totalQrCheckIns: qrCheckIns,
      receptionMinutesSaved: qrCheckIns * 5,
      medicationAdherencePercent: adherencePct,
      earlyRiskAlertsFlagged: riskAlerts,
      waitlistSlotsRefilled: waitlistRefilled,
    );
  }
}
