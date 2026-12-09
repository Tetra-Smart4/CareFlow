import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/color_tokens.dart';
import '../../../repositories/encounter_repository.dart';
import '../../../repositories/prescription_repository.dart';
import '../../../widgets/doctor/doctor_clinical_brief_card.dart';
import 'doctor_patient_action_helper.dart';

class PatientDetailsScreen extends StatefulWidget {
  final bool? initialLoadingForTesting;
  final Map<String, dynamic>? initialPatientForTesting;

  const PatientDetailsScreen({
    super.key,
    this.initialLoadingForTesting,
    this.initialPatientForTesting,
  });

  @override
  State<PatientDetailsScreen> createState() => _PatientDetailsScreenState();
}

class _PatientDetailsScreenState extends State<PatientDetailsScreen> {
  final EncounterRepository _encounterRepo = EncounterRepository();
  final PrescriptionRepository _rxRepo = PrescriptionRepository();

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
  bool _loading = true;
  bool _loadedOnce = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialPatientForTesting != null) {
      _applyMap(widget.initialPatientForTesting!);
      _loading = widget.initialLoadingForTesting ?? false;
      _loadedOnce = true;
    } else if (widget.initialLoadingForTesting == false) {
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
        ]);

        final contacts = results[0];
        if (contacts.isNotEmpty) {
          final c = contacts.first;
          final name = c['name'] ?? '';
          final rel = c['relationship'] ?? '';
          final ph = c['phone'] ?? '';
          _emergencyContact =
              '$name ${rel.isNotEmpty ? "($rel)" : ""} ${ph.isNotEmpty ? "• $ph" : ""}'
                  .trim();
        }
        _recentConsultations = results[1];
        _recentVitals = results[2];
        _recentPrescriptions = results[3];
      } catch (_) {}
    }

    if (mounted) setState(() => _loading = false);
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

    return Scaffold(
      backgroundColor: ColorTokens.background,
      appBar: AppBar(
        title: Text(_patientName),
        actions: [
          if (_patientId.isNotEmpty)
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
          const SizedBox(height: 14),

          if (_patientId.isNotEmpty)
            DoctorClinicalBriefCard(
              patientId: _patientId,
              patientName: _patientName,
            ),
          const SizedBox(height: 12),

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
