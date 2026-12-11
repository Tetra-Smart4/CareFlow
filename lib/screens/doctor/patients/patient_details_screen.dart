import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/color_tokens.dart';
import '../../../repositories/encounter_repository.dart';
import '../../../repositories/patient_repository.dart';
import '../../../repositories/prescription_repository.dart';
import '../../../repositories/report_repository.dart';
import '../../../services/nextgen_preventive_service.dart';
import '../../../widgets/doctor/doctor_clinical_brief_card.dart';
import '../../../widgets/nextgen_preventive_widgets.dart';
import 'doctor_patient_action_helper.dart';

class PatientDetailsScreen extends StatefulWidget {
  final bool? initialLoadingForTesting;
  final Map<String, dynamic>? initialPatientForTesting;
  final bool? hasActiveAccessForTesting;
  final List<Map<String, dynamic>>? initialEarlyRiskAlertsForTesting;
  final List<Map<String, dynamic>>? initialTriageLogsForTesting;
  final List<Map<String, dynamic>>? initialReportsForTesting;
  final String? currentDoctorIdForTesting;

  const PatientDetailsScreen({
    super.key,
    this.initialLoadingForTesting,
    this.initialPatientForTesting,
    this.hasActiveAccessForTesting,
    this.initialEarlyRiskAlertsForTesting,
    this.initialTriageLogsForTesting,
    this.initialReportsForTesting,
    this.currentDoctorIdForTesting,
  });

  @override
  State<PatientDetailsScreen> createState() => _PatientDetailsScreenState();
}

class _PatientDetailsScreenState extends State<PatientDetailsScreen> {
  final EncounterRepository _encounterRepo = EncounterRepository();
  final PrescriptionRepository _rxRepo = PrescriptionRepository();
  final PatientRepository _patientRepo = PatientRepository();
  final NextGenPreventiveService _nextGenService = NextGenPreventiveService();

  String _patientId = '';
  String _patientName = 'Patient';
  String _phone = '--';
  String _clinicId = '';
  String _appointmentId = '';
  String _queueId = '';
  String _bookedReason = '';
  String _emergencyContact = 'None registered';
  List<Map<String, dynamic>> _recentConsultations = [];
  List<Map<String, dynamic>> _recentVitals = [];
  List<Map<String, dynamic>> _recentPrescriptions = [];
  List<Map<String, dynamic>> _healthMemory = [];
  List<Map<String, dynamic>> _aiMemory = [];
  List<Map<String, dynamic>> _conditions = [];
  List<Map<String, dynamic>> _allergies = [];
  List<Map<String, dynamic>> _reports = [];
  List<Map<String, dynamic>> _reportExtractions = [];
  List<Map<String, dynamic>> _earlyRiskAlerts = [];
  List<Map<String, dynamic>> _triageLogs = [];
  Map<String, dynamic>? _patientHealthProfile;
  bool _hasActiveAccess = true;
  bool _loading = true;
  bool _loadedOnce = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialEarlyRiskAlertsForTesting != null) {
      _earlyRiskAlerts = List<Map<String, dynamic>>.from(
        widget.initialEarlyRiskAlertsForTesting!,
      );
    }
    if (widget.initialTriageLogsForTesting != null) {
      _triageLogs = List<Map<String, dynamic>>.from(
        widget.initialTriageLogsForTesting!,
      );
    }
    if (widget.initialReportsForTesting != null) {
      _reports = List<Map<String, dynamic>>.from(
        widget.initialReportsForTesting!,
      );
    }
    if (widget.initialPatientForTesting != null) {
      _applyMap(widget.initialPatientForTesting!);
      _loading = widget.initialLoadingForTesting ?? false;
      _loadedOnce = true;
    } else if (widget.initialLoadingForTesting == false) {
      _hasActiveAccess = widget.hasActiveAccessForTesting ?? true;
      _loading = false;
      _loadedOnce = true;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loadedOnce) {
      _loadedOnce = true;
      _initData();
    }
  }

  void _applyMap(Map<dynamic, dynamic> args) {
    _patientId = (args['patient_id'] ?? args['id'] ?? '').toString();
    _patientName =
        (args['full_name'] ?? args['patient_name'] ?? args['name'] ?? 'Patient')
            .toString();
    _phone = (args['phone'] ?? args['patient_phone'] ?? '--').toString();
    _clinicId = (args['clinic_id'] ?? '').toString();
    _appointmentId =
        (args['latest_appointment_id'] ?? args['appointment_id'] ?? '')
            .toString();
    _queueId =
        (args['latest_queue_id'] ?? args['queue_id'] ?? '').toString();
    _bookedReason =
        (args['latest_reason'] ??
                args['reason'] ??
                args['chief_complaint'] ??
                args['symptoms'] ??
                '')
            .toString()
            .trim();
    final rawStatus =
        (args['latest_status'] ?? args['status'] ?? '').toString().trim().toLowerCase();
    if (widget.hasActiveAccessForTesting != null) {
      _hasActiveAccess = widget.hasActiveAccessForTesting!;
    } else if (args['has_active_access'] is bool) {
      _hasActiveAccess = args['has_active_access'] as bool;
    } else if (rawStatus == 'completed' ||
        rawStatus == 'cancelled' ||
        rawStatus == 'rejected') {
      _hasActiveAccess = false;
    }
    if (args['health_memory'] is List) {
      _healthMemory = List<Map<String, dynamic>>.from(args['health_memory'] as List);
    }
    if (args['reports'] is List) {
      _reports = List<Map<String, dynamic>>.from(args['reports'] as List);
    }
    if (args['report_extractions'] is List) {
      _reportExtractions = List<Map<String, dynamic>>.from(
        args['report_extractions'] as List,
      );
    }
    if (args['conditions'] is List) {
      _conditions = List<Map<String, dynamic>>.from(args['conditions'] as List);
    }
    if (args['allergies'] is List) {
      _allergies = List<Map<String, dynamic>>.from(args['allergies'] as List);
    }
  }

  Future<void> _initData() async {
    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is Map) {
      _applyMap(args);
    } else if (args is String && args.isNotEmpty) {
      _patientId = args;
    }

    if (_patientId.isNotEmpty) {
      try {
        final hasAccess = widget.hasActiveAccessForTesting ??
            await _patientRepo.hasActiveDoctorAccess(patientId: _patientId);
        if (!hasAccess) {
          _hasActiveAccess = false;
          if (mounted) setState(() => _loading = false);
          return;
        }
        _hasActiveAccess = true;

        final client = Supabase.instance.client;
        final results = await Future.wait([
          client
              .from('careflow_emergency_contacts')
              .select('name, relationship, phone')
              .eq('patient_id', _patientId)
              .limit(1)
              .then((v) => List<Map<String, dynamic>>.from(v))
              .catchError((_) => <Map<String, dynamic>>[]),
          _encounterRepo
              .list(patientId: _patientId)
              .catchError((_) => <Map<String, dynamic>>[]),
          _encounterRepo
              .loadVitals(patientId: _patientId)
              .catchError((_) => <Map<String, dynamic>>[]),
          _rxRepo
              .list(patientId: _patientId)
              .catchError((_) => <Map<String, dynamic>>[]),
          _patientRepo
              .loadActivePatientClinicalContext(_patientId)
              .catchError((_) => <String, dynamic>{}),
          _nextGenService
              .loadActiveEarlyRiskAlerts(_patientId)
              .catchError((_) => <Map<String, dynamic>>[]),
          _nextGenService
              .loadRecentTriageLogs(_patientId)
              .catchError((_) => <Map<String, dynamic>>[]),
        ]);

        final contacts = results[0] as List<Map<String, dynamic>>;
        if (contacts.isNotEmpty) {
          final c = contacts.first;
          final name = c['name'] ?? '';
          final rel = c['relationship'] ?? '';
          final ph = c['phone'] ?? '';
          _emergencyContact =
              '$name ${rel.isNotEmpty ? "($rel)" : ""} ${ph.isNotEmpty ? "• $ph" : ""}'
                  .trim();
        }
        _recentConsultations = results[1] as List<Map<String, dynamic>>;
        _recentVitals = results[2] as List<Map<String, dynamic>>;
        _recentPrescriptions = results[3] as List<Map<String, dynamic>>;

        final ctx = results[4] as Map<String, dynamic>;
        _earlyRiskAlerts = results[5] as List<Map<String, dynamic>>;
        _triageLogs = results[6] as List<Map<String, dynamic>>;
        if (ctx.isNotEmpty && ctx['has_access'] != false) {
          _patientHealthProfile = ctx['patient_profile'] is Map
              ? Map<String, dynamic>.from(ctx['patient_profile'] as Map)
              : null;
          _healthMemory = List<Map<String, dynamic>>.from(
            ctx['health_memory'] as List? ?? const [],
          );
          _aiMemory = List<Map<String, dynamic>>.from(
            ctx['ai_memory'] as List? ?? const [],
          );
          _conditions = List<Map<String, dynamic>>.from(
            ctx['conditions'] as List? ?? const [],
          );
          _allergies = List<Map<String, dynamic>>.from(
            ctx['allergies'] as List? ?? const [],
          );
          _reports = List<Map<String, dynamic>>.from(
            ctx['reports'] as List? ?? const [],
          );
          _reportExtractions = List<Map<String, dynamic>>.from(
            ctx['report_extractions'] as List? ?? const [],
          );
        }
      } catch (_) {}
    }

    if (mounted) setState(() => _loading = false);
  }

  List<String> _collectConditionLabels() {
    final labels = <String>{};
    for (final m in _healthMemory) {
      final lbl = (m['condition_label'] ?? m['condition_key'] ?? '').toString().trim();
      if (lbl.isNotEmpty) labels.add(lbl);
    }
    for (final c in _conditions) {
      final lbl = (c['condition_name'] ?? c['name'] ?? '').toString().trim();
      if (lbl.isNotEmpty) labels.add(lbl);
    }
    for (final m in _aiMemory) {
      final cat = (m['category'] ?? '').toString().toLowerCase();
      if (cat == 'condition' || cat == 'symptom') {
        final v = (m['fact_value'] ?? m['fact_key'] ?? '').toString().trim();
        if (v.isNotEmpty) labels.add(v);
      }
    }
    final rawChronic = (_patientHealthProfile?['chronic_conditions'] ?? '').toString().trim();
    if (rawChronic.isNotEmpty) {
      for (final p in rawChronic.split(RegExp(r'[,;\n]+'))) {
        if (p.trim().isNotEmpty) labels.add(p.trim());
      }
    }
    return labels.toList();
  }

  List<String> _collectAllergyLabels() {
    final labels = <String>{};
    for (final a in _allergies) {
      final lbl = (a['allergen'] ?? a['allergy_name'] ?? a['name'] ?? '').toString().trim();
      if (lbl.isNotEmpty) labels.add(lbl);
    }
    final raw = (_patientHealthProfile?['allergies'] ?? '').toString().trim();
    if (raw.isNotEmpty && raw.toLowerCase() != 'none') {
      labels.add(raw);
    }
    return labels.toList();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final latestVitals = _recentVitals.isNotEmpty ? _recentVitals.first : null;
    final latestDiagnosis = _recentConsultations.isNotEmpty
        ? (_recentConsultations.first['diagnosis'] ?? '').toString().trim()
        : '';
    final conditionLabels = _collectConditionLabels();
    final allergyLabels = _collectAllergyLabels();

    if (!_hasActiveAccess) {
      return Scaffold(
        backgroundColor: ColorTokens.background,
        appBar: AppBar(title: Text(_patientName)),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Card(
              key: const Key('doctor_access_revoked_card'),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: ColorTokens.border),
              ),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.lock_outline_rounded,
                      size: 48,
                      color: ColorTokens.primaryBlue,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Consultation Completed • Access Revoked',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: ColorTokens.darkNavy,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Detailed medical history, chronic conditions, prescriptions, and lab reports are only accessible while this patient has an active appointment with you.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: ColorTokens.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Back to Active Patients'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: ColorTokens.background,
      appBar: AppBar(
        title: Text(_patientName),
        actions: [
          if (_patientId.isNotEmpty && _hasActiveAccess)
            IconButton(
              key: const Key('record_plus_btn'),
              tooltip: 'Add Prescription, Vitals or Follow-up',
              icon: const Icon(Icons.add_circle_outline_rounded),
              onPressed: () => showDoctorPatientPlusMenu(
                context: context,
                patientId: _patientId,
                patientName: _patientName,
                clinicId: _clinicId.isEmpty ? null : _clinicId,
                appointmentId: _appointmentId.isEmpty ? null : _appointmentId,
                onSaved: _initData,
              ),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_earlyRiskAlerts.isNotEmpty) ...[
            EarlyRiskRadarCard(
              alerts: _earlyRiskAlerts,
              isDoctorView: true,
              onMarkReviewed: (alertId) async {
                try {
                  final docId = Supabase.instance.client.auth.currentUser?.id;
                  await Supabase.instance.client
                      .from('early_risk_alerts')
                      .update({
                        'doctor_reviewed': true,
                        'reviewed_by': ?docId,
                        'reviewed_at': DateTime.now().toUtc().toIso8601String(),
                      })
                      .eq('id', alertId);
                  if (mounted) _initData();
                } catch (_) {}
              },
            ),
            const SizedBox(height: 12),
          ],
          if (_triageLogs.isNotEmpty) ...[
            Container(
              key: const Key('doctor_qr_triage_card'),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: _triageLogs.first['is_red_flag'] == true
                      ? ColorTokens.error
                      : ColorTokens.primaryBlue.withValues(alpha: 0.3),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        _triageLogs.first['is_red_flag'] == true
                            ? Icons.emergency_rounded
                            : Icons.fact_check_outlined,
                        color: _triageLogs.first['is_red_flag'] == true
                            ? ColorTokens.error
                            : ColorTokens.primaryBlue,
                        size: 19,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Pre-Visit Triage • ${_triageLogs.first['body_area'] ?? 'General'} (${_triageLogs.first['recommended_specialty'] ?? 'General Physician'})',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13.5,
                            color: ColorTokens.darkNavy,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    (_triageLogs.first['symptoms_input'] ?? '').toString(),
                    style: const TextStyle(fontSize: 12.5, color: ColorTokens.darkNavy),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (_bookedReason.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: ColorTokens.lightWarning,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: ColorTokens.warning.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.sick_outlined,
                    color: ColorTokens.warning,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Booked Symptoms / Reason',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: ColorTokens.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _bookedReason,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: ColorTokens.darkNavy,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  key: const Key('patient_record_treat_now_btn'),
                  onPressed: () => launchDoctorConsultationForPatient(
                    context: context,
                    patientId: _patientId,
                    patientName: _patientName,
                    clinicId: _clinicId.isEmpty ? null : _clinicId,
                    appointmentId:
                        _appointmentId.isEmpty ? null : _appointmentId,
                    queueId: _queueId.isEmpty ? null : _queueId,
                    reason: _bookedReason,
                    onCompleted: _initData,
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: ColorTokens.primaryBlue,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  icon: const Icon(Icons.medical_services_rounded, size: 18),
                  label: const Text(
                    'Treat Now',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                key: const Key('patient_record_inline_plus_btn'),
                onPressed: () => showDoctorPatientPlusMenu(
                  context: context,
                  patientId: _patientId,
                  patientName: _patientName,
                  clinicId: _clinicId.isEmpty ? null : _clinicId,
                  appointmentId: _appointmentId.isEmpty ? null : _appointmentId,
                  onSaved: _initData,
                ),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const Key('doctor_upload_report_anytime_btn'),
                onPressed: _patientId.isEmpty
                    ? null
                    : () async {
                        final ok = await showDoctorUploadReportDialog(
                          context: context,
                          patientId: _patientId,
                          patientName: _patientName,
                          clinicId: _clinicId.isEmpty ? null : _clinicId,
                          appointmentId:
                              _appointmentId.isEmpty ? null : _appointmentId,
                        );
                        if (ok && mounted) _initData();
                      },
                icon: const Icon(Icons.upload_file_rounded, size: 17),
                label: const Text('Upload Report / Record'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: ColorTokens.primaryBlue,
                  side: const BorderSide(color: ColorTokens.primaryBlue),
                ),
              ),
              OutlinedButton.icon(
                key: const Key('doctor_add_prescription_anytime_btn'),
                onPressed: _patientId.isEmpty
                    ? null
                    : () async {
                        final ok = await showDoctorAddPrescriptionDialog(
                          context: context,
                          patientId: _patientId,
                          patientName: _patientName,
                          clinicId: _clinicId.isEmpty ? null : _clinicId,
                          appointmentId:
                              _appointmentId.isEmpty ? null : _appointmentId,
                        );
                        if (ok && mounted) _initData();
                      },
                icon: const Icon(Icons.medication_rounded, size: 17),
                label: const Text('Add Prescription'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: ColorTokens.careGreen,
                  side: const BorderSide(color: ColorTokens.careGreen),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          if (_patientId.isNotEmpty)
            DoctorClinicalBriefCard(
              patientId: _patientId,
              patientName: _patientName,
            ),
          const SizedBox(height: 12),

          if (conditionLabels.isNotEmpty || allergyLabels.isNotEmpty) ...[
            Card(
              key: const Key('active_health_conditions_card'),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: const BorderSide(color: ColorTokens.border),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(
                          Icons.health_and_safety_outlined,
                          color: ColorTokens.primaryBlue,
                          size: 18,
                        ),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Active Consultation • Patient Health Conditions',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (conditionLabels.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: conditionLabels
                            .map(
                              (c) => Chip(
                                visualDensity: VisualDensity.compact,
                                backgroundColor: ColorTokens.lightBlue,
                                label: Text(
                                  c,
                                  style: const TextStyle(
                                    color: ColorTokens.primaryBlue,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    ],
                    if (allergyLabels.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Allergies: ${allergyLabels.join(', ')}',
                        style: const TextStyle(
                          color: ColorTokens.error,
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],

          if (_reports.isNotEmpty || _reportExtractions.isNotEmpty) ...[
            Card(
              key: const Key('active_patient_lab_reports_card'),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: const BorderSide(color: ColorTokens.border),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.description_outlined,
                          color: ColorTokens.careGreen,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Uploaded Lab Reports (${_reportExtractions.isNotEmpty ? _reportExtractions.length : _reports.length})',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ...(_reportExtractions.isNotEmpty
                            ? _reportExtractions
                            : _reports)
                        .take(5)
                        .map((rep) {
                      final title = (rep['file_name'] ??
                              rep['title'] ??
                              rep['report_type'] ??
                              'Lab Report')
                          .toString();
                      final summary = (rep['plain_summary'] ??
                              rep['summary'] ??
                              rep['diagnosis'] ??
                              '')
                          .toString()
                          .trim();
                      final dateStr =
                          (rep['report_date'] ?? rep['created_at'] ?? '')
                              .toString()
                              .split('T')
                              .first;
                      final reportId = (rep['id'] ?? '').toString();
                      final uploadedRole =
                          (rep['uploaded_by_role'] ?? '').toString().toLowerCase();
                      final uploadedDocId =
                          (rep['uploaded_by_doctor_id'] ?? rep['doctor_id'] ?? '')
                              .toString();
                      String? currentDocId = widget.currentDoctorIdForTesting;
                      if (currentDocId == null) {
                        try {
                          currentDocId =
                              Supabase.instance.client.auth.currentUser?.id;
                        } catch (_) {}
                      }
                      final canDoctorDelete = reportId.isNotEmpty &&
                          uploadedRole == 'doctor' &&
                          currentDocId != null &&
                          currentDocId.isNotEmpty &&
                          uploadedDocId == currentDocId;
                      final sourceBadge = uploadedRole == 'doctor'
                          ? 'Doctor Upload'
                          : 'Patient Upload';
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: ColorTokens.background,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      dateStr.isNotEmpty
                                          ? '$title • $dateStr'
                                          : title,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: uploadedRole == 'doctor'
                                          ? ColorTokens.lightBlue
                                          : ColorTokens.lightGreen,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      sourceBadge,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: uploadedRole == 'doctor'
                                            ? ColorTokens.primaryBlue
                                            : ColorTokens.careGreen,
                                      ),
                                    ),
                                  ),
                                  if (canDoctorDelete)
                                    IconButton(
                                      key: Key('doctor_delete_report_$reportId'),
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 18,
                                        color: ColorTokens.error,
                                      ),
                                      tooltip: 'Delete doctor-uploaded report',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () async {
                                        try {
                                          await ReportRepository().deleteReport(
                                            reportId: reportId,
                                            storagePath:
                                                rep['storage_path']?.toString(),
                                          );
                                          if (mounted) _initData();
                                        } catch (_) {}
                                      },
                                    ),
                                ],
                              ),
                              if (summary.isNotEmpty) ...[
                                const SizedBox(height: 3),
                                Text(
                                  summary,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: ColorTokens.textSecondary,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],

          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: ColorTokens.border),
            ),
            child: Column(
              children: [
                ListTile(
                  title: const Text(
                    'Contact Information',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  subtitle: Text(_phone.isNotEmpty ? _phone : '--'),
                ),
                const Divider(height: 1),
                ListTile(
                  title: const Text(
                    'Emergency Contact',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  subtitle: Text(_emergencyContact),
                ),
                if (latestVitals != null) ...[
                  const Divider(height: 1),
                  ListTile(
                    title: const Text(
                      'Latest Vitals',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text(
                      [
                        if ((latestVitals['blood_pressure'] ?? '').toString().isNotEmpty)
                          'BP ${latestVitals['blood_pressure']}',
                        if ((latestVitals['heart_rate'] ?? '').toString().isNotEmpty)
                          'HR ${latestVitals['heart_rate']}',
                        if ((latestVitals['temperature'] ?? '').toString().isNotEmpty)
                          'Temp ${latestVitals['temperature']}',
                        if ((latestVitals['oxygen_saturation'] ?? '').toString().isNotEmpty)
                          'SpO2 ${latestVitals['oxygen_saturation']}',
                      ].join(' • '),
                    ),
                  ),
                ],
                if (latestDiagnosis.isNotEmpty) ...[
                  const Divider(height: 1),
                  ListTile(
                    title: const Text(
                      'Latest Diagnosis',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text(latestDiagnosis),
                  ),
                ],
                if (_recentPrescriptions.isNotEmpty) ...[
                  const Divider(height: 1),
                  ListTile(
                    title: Text(
                      'Recent Prescriptions (${_recentPrescriptions.length})',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text(
                      _recentPrescriptions
                          .take(3)
                          .map((rx) => (rx['medicine_name'] ?? 'Prescription').toString())
                          .join(', '),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: () =>
                Navigator.pushNamed(context, '/doctor/medical-history'),
            child: const Text('View All Records'),
          ),
        ],
      ),
    );
  }
}
