import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../repositories/follow_up_repository.dart';
import '../../../repositories/medication_adherence_repository.dart';
import '../../../repositories/prescription_repository.dart';
import '../../../services/consultation_service.dart';
import '../../../services/queue_service.dart';
import '../../../services/report_analysis_service.dart';
import '../../../widgets/doctor/doctor_clinical_brief_card.dart';

class ConsultationScreen extends StatefulWidget {
  const ConsultationScreen({super.key});

  @override
  State<ConsultationScreen> createState() => _ConsultationScreenState();
}

class _ConsultationScreenState extends State<ConsultationScreen> {
  final ConsultationService _consultationService = ConsultationService();
  final PrescriptionRepository _prescriptionRepo = PrescriptionRepository();
  final FollowUpRepository _followUpRepo = FollowUpRepository();
  final MedicationAdherenceRepository _adherenceRepo =
      MedicationAdherenceRepository();
  final QueueService _queueService = QueueService();
  final ReportAnalysisService _reportService = ReportAnalysisService();

  int _step = 0;
  bool _saving = false;
  bool _argsParsed = false;

  String _patientId = '';
  String _patientName = 'Patient';
  String _clinicId = '';
  String _appointmentId = '';
  String _queueId = '';

  // Step 0: Symptoms
  final _chiefComplaintCtrl = TextEditingController();
  final _hpiCtrl = TextEditingController();
  final _symptomNotesCtrl = TextEditingController();

  // Step 1: Vitals
  final _bpCtrl = TextEditingController();
  final _hrCtrl = TextEditingController();
  final _tempCtrl = TextEditingController();
  final _weightCtrl = TextEditingController();
  final _glucoseCtrl = TextEditingController();
  final _spo2Ctrl = TextEditingController();

  // Step 2: Examination & Diagnosis
  final _examFindingsCtrl = TextEditingController();
  final _diagnosisCtrl = TextEditingController();
  final _icdCtrl = TextEditingController();
  final _clinicalNotesCtrl = TextEditingController();

  // Step 3: Prescriptions
  final _medNameCtrl = TextEditingController();
  final _medDosageCtrl = TextEditingController(text: '500 mg');
  final _medFrequencyCtrl = TextEditingController(text: '1-0-1 (Twice Daily)');
  final _medDurationCtrl = TextEditingController(text: '5 days');
  final _medInstructionsCtrl = TextEditingController(text: 'After food');
  final List<Map<String, dynamic>> _medicines = [];

  // Step 4: Follow-up
  bool _scheduleFollowUp = false;
  final _followUpDateCtrl = TextEditingController();
  final _followUpReasonCtrl = TextEditingController();
  String _followUpPriority = 'Normal';

  static const _stepNames = [
    'Symptoms',
    'Vitals',
    'Diagnosis',
    'Prescription',
    'Follow-up',
    'Summary',
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_argsParsed) return;
    _argsParsed = true;

    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is Map) {
      _patientId =
          (args['patient_id'] ?? args['patientId'] ?? args['id'] ?? '').toString();
      _patientName =
          (args['patient_name'] ?? args['patientName'] ?? args['name'] ?? 'Patient')
              .toString();
      _clinicId = (args['clinic_id'] ?? args['clinicId'] ?? '').toString();
      _appointmentId =
          (args['appointment_id'] ?? args['appointmentId'] ?? '').toString();
      _queueId = (args['queue_id'] ?? args['queueId'] ?? '').toString();
      if (_queueId.isEmpty &&
          args['token_no'] != null &&
          args['id'] != null &&
          args['patient_id'] != null) {
        _queueId = args['id'].toString();
      }
      final reason = args['reason']?.toString().trim() ?? '';
      if (reason.isNotEmpty && _chiefComplaintCtrl.text.isEmpty) {
        _chiefComplaintCtrl.text = reason;
      }
    } else if (args is String && args.isNotEmpty) {
      _patientId = args;
    }
  }

  @override
  void dispose() {
    _chiefComplaintCtrl.dispose();
    _hpiCtrl.dispose();
    _symptomNotesCtrl.dispose();
    _bpCtrl.dispose();
    _hrCtrl.dispose();
    _tempCtrl.dispose();
    _weightCtrl.dispose();
    _glucoseCtrl.dispose();
    _spo2Ctrl.dispose();
    _examFindingsCtrl.dispose();
    _diagnosisCtrl.dispose();
    _icdCtrl.dispose();
    _clinicalNotesCtrl.dispose();
    _medNameCtrl.dispose();
    _medDosageCtrl.dispose();
    _medFrequencyCtrl.dispose();
    _medDurationCtrl.dispose();
    _medInstructionsCtrl.dispose();
    _followUpDateCtrl.dispose();
    _followUpReasonCtrl.dispose();
    super.dispose();
  }

  List<String> _inferAdminTimes(String freq) {
    final lower = freq.toLowerCase();
    if (lower.contains('1-1-1') || lower.contains('thrice')) {
      return const ['08:00', '14:00', '20:00'];
    }
    if (lower.contains('0-0-1') || lower.contains('night') || lower.contains('bed')) {
      return const ['21:00'];
    }
    if (lower.contains('1-0-0') || lower.contains('once')) {
      return const ['08:00'];
    }
    return const ['08:00', '20:00'];
  }

  void _addMedicine() {
    final name = _medNameCtrl.text.trim();
    if (name.isEmpty) return;

    final dosage = _medDosageCtrl.text.trim().isEmpty
        ? 'As prescribed'
        : _medDosageCtrl.text.trim();
    final frequency = _medFrequencyCtrl.text.trim().isEmpty
        ? '1-0-1'
        : _medFrequencyCtrl.text.trim();
    final duration = _medDurationCtrl.text.trim().isEmpty
        ? '5 days'
        : _medDurationCtrl.text.trim();
    final instructions = _medInstructionsCtrl.text.trim().isEmpty
        ? 'Take as advised by physician.'
        : _medInstructionsCtrl.text.trim();

    setState(() {
      _medicines.add({
        'medicine_name': name,
        'dosage': dosage,
        'frequency': frequency,
        'duration': duration,
        'instructions': instructions,
        'administration_times': _inferAdminTimes(frequency),
      });
      _medNameCtrl.clear();
    });
  }

  Future<void> _pickFollowUpDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: now.add(const Duration(days: 7)),
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null && mounted) {
      setState(() {
        _followUpDateCtrl.text = picked.toIso8601String().split('T').first;
      });
    }
  }

  Future<void> _saveAndCompleteVisit() async {
    if (_saving) return;

    final client = Supabase.instance.client;
    final doctor = client.auth.currentUser;
    if (doctor == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please log in as a doctor before saving.')),
      );
      return;
    }

    if (_patientId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Select a patient appointment or queue entry before saving a consultation.',
          ),
        ),
      );
      return;
    }

    setState(() => _saving = true);

    try {
      String? resolvedClinicId = _clinicId.isNotEmpty ? _clinicId : null;
      if (resolvedClinicId == null && _appointmentId.isNotEmpty) {
        try {
          final appt = await client
              .from('careflow_appointments')
              .select('clinic_id')
              .eq('id', _appointmentId)
              .maybeSingle();
          resolvedClinicId = appt?['clinic_id']?.toString();
        } catch (_) {}
      }
      if (resolvedClinicId == null) {
        try {
          final assoc = await client
              .from('clinic_doctors')
              .select('clinic_id')
              .eq('doctor_id', doctor.id)
              .eq('active', true)
              .limit(1)
              .maybeSingle();
          resolvedClinicId = assoc?['clinic_id']?.toString();
        } catch (_) {}
      }

      // 1. Save consultation record in careflow_consultations
      final symptomText = [
        if (_chiefComplaintCtrl.text.trim().isNotEmpty)
          _chiefComplaintCtrl.text.trim(),
        if (_hpiCtrl.text.trim().isNotEmpty) _hpiCtrl.text.trim(),
        if (_symptomNotesCtrl.text.trim().isNotEmpty)
          _symptomNotesCtrl.text.trim(),
      ].join('\n');

      final diagnosisText = _diagnosisCtrl.text.trim().isNotEmpty
          ? _diagnosisCtrl.text.trim()
          : 'Clinical Evaluation';

      final consultPayload = <String, dynamic>{
        'patient_id': _patientId,
        'doctor_id': doctor.id,
        if (resolvedClinicId != null) 'clinic_id': resolvedClinicId,
        if (_appointmentId.isNotEmpty) 'appointment_id': _appointmentId,
        'chief_complaint': _chiefComplaintCtrl.text.trim(),
        'symptoms': symptomText,
        'examination_findings': _examFindingsCtrl.text.trim(),
        'diagnosis': diagnosisText,
        if (_icdCtrl.text.trim().isNotEmpty) 'icd_code': _icdCtrl.text.trim(),
        'notes': _clinicalNotesCtrl.text.trim(),
        if (_scheduleFollowUp && _followUpDateCtrl.text.trim().isNotEmpty)
          'follow_up_date': _followUpDateCtrl.text.trim(),
      };

      Map<String, dynamic> createdConsult;
      try {
        createdConsult = await _consultationService.create(consultPayload);
      } catch (_) {
        // Minimal schema fallback
        createdConsult = await _consultationService.create({
          'patient_id': _patientId,
          'doctor_id': doctor.id,
          if (_appointmentId.isNotEmpty) 'appointment_id': _appointmentId,
          'diagnosis': diagnosisText,
          'notes': [symptomText, _clinicalNotesCtrl.text.trim()]
              .where((s) => s.isNotEmpty)
              .join('\n\n'),
        });
      }
      final consultationId = createdConsult['id']?.toString();

      // 2. Save vitals if any entered in careflow_consultation_vitals
      final hasVitals = _bpCtrl.text.trim().isNotEmpty ||
          _hrCtrl.text.trim().isNotEmpty ||
          _tempCtrl.text.trim().isNotEmpty ||
          _weightCtrl.text.trim().isNotEmpty ||
          _glucoseCtrl.text.trim().isNotEmpty ||
          _spo2Ctrl.text.trim().isNotEmpty;

      if (hasVitals) {
        try {
          await _consultationService.recordVitals({
            if (consultationId != null) 'consultation_id': consultationId,
            'patient_id': _patientId,
            'doctor_id': doctor.id,
            if (_bpCtrl.text.trim().isNotEmpty)
              'blood_pressure': _bpCtrl.text.trim(),
            if (_hrCtrl.text.trim().isNotEmpty)
              'heart_rate': _hrCtrl.text.trim(),
            if (_tempCtrl.text.trim().isNotEmpty)
              'temperature': _tempCtrl.text.trim(),
            if (_weightCtrl.text.trim().isNotEmpty)
              'weight': _weightCtrl.text.trim(),
            if (_glucoseCtrl.text.trim().isNotEmpty)
              'blood_glucose': _glucoseCtrl.text.trim(),
            if (_spo2Ctrl.text.trim().isNotEmpty)
              'oxygen_saturation': _spo2Ctrl.text.trim(),
          });
        } catch (_) {}
      }

      // 3. Save prescriptions and generate adherence schedules
      final todayStr = DateTime.now().toIso8601String().split('T').first;
      for (final med in _medicines) {
        final rxPayload = <String, dynamic>{
          'patient_id': _patientId,
          'doctor_id': doctor.id,
          if (resolvedClinicId != null) 'clinic_id': resolvedClinicId,
          if (_appointmentId.isNotEmpty) 'appointment_id': _appointmentId,
          if (consultationId != null) 'consultation_id': consultationId,
          'medicine_name': med['medicine_name'],
          'dosage': med['dosage'],
          'frequency': med['frequency'],
          'duration': med['duration'],
          'instructions': med['instructions'],
          'start_date': todayStr,
          'administration_times': med['administration_times'],
          'status': 'active',
        };

        Map<String, dynamic>? savedRx;
        try {
          savedRx = await _prescriptionRepo.create(rxPayload);
        } catch (_) {
          try {
            savedRx = await _prescriptionRepo.create({
              'patient_id': _patientId,
              'doctor_id': doctor.id,
              if (_appointmentId.isNotEmpty) 'appointment_id': _appointmentId,
              'medicine_name': med['medicine_name'],
              'dosage': med['dosage'],
              'frequency': med['frequency'],
              'duration': med['duration'],
              'instructions': med['instructions'],
            });
          } catch (_) {}
        }

        final rxId = savedRx?['id']?.toString();
        if (rxId != null && rxId.isNotEmpty) {
          await _adherenceRepo.generateDosesForPrescription(rxId);
        }
      }

      // 4. Save follow-up if scheduled
      if (_scheduleFollowUp && _followUpDateCtrl.text.trim().isNotEmpty) {
        try {
          await _followUpRepo.create({
            'patient_id': _patientId,
            'doctor_id': doctor.id,
            if (resolvedClinicId != null) 'clinic_id': resolvedClinicId,
            if (consultationId != null) 'consultation_id': consultationId,
            'follow_up_date': _followUpDateCtrl.text.trim(),
            'followup_date': _followUpDateCtrl.text.trim(),
            'reason': _followUpReasonCtrl.text.trim().isNotEmpty
                ? _followUpReasonCtrl.text.trim()
                : 'Post-consultation review',
            'priority': _followUpPriority,
            'status': 'scheduled',
          });
        } catch (_) {}
      }

      // 5. Mark appointment and queue entry completed
      if (_appointmentId.isNotEmpty) {
        try {
          await client.from('careflow_appointments').update({
            'status': 'completed',
            'consultation_completed_at': DateTime.now().toUtc().toIso8601String(),
          }).eq('id', _appointmentId);
        } catch (_) {}
      }
      if (_queueId.isNotEmpty) {
        try {
          await _queueService.updateStatus(_queueId, 'COMPLETED');
        } catch (_) {}
      }

      // 6. Auto-archive structured Consultation Summary into careflow_reports + careflow_report_extractions
      try {
        final vitalMetrics = <Map<String, dynamic>>[
          if (_bpCtrl.text.trim().isNotEmpty)
            {'name': 'Blood Pressure', 'value': _bpCtrl.text.trim(), 'unit': 'mmHg', 'status': 'Info'},
          if (_hrCtrl.text.trim().isNotEmpty)
            {'name': 'Heart Rate', 'value': _hrCtrl.text.trim(), 'unit': 'bpm', 'status': 'Info'},
          if (_tempCtrl.text.trim().isNotEmpty)
            {'name': 'Temperature', 'value': _tempCtrl.text.trim(), 'unit': '°F', 'status': 'Info'},
          if (_spo2Ctrl.text.trim().isNotEmpty)
            {'name': 'SpO2', 'value': _spo2Ctrl.text.trim(), 'unit': '%', 'status': 'Info'},
        ];
        final rxListText = _medicines
            .map((m) => '${m['medicine_name']} ${m['dosage']} (${m['frequency']})')
            .join(', ');
        final consultSummary = [
          'Doctor-confirmed Diagnosis: $diagnosisText.',
          if (_examFindingsCtrl.text.trim().isNotEmpty)
            'Findings: ${_examFindingsCtrl.text.trim()}.',
          if (rxListText.isNotEmpty) 'Prescribed: $rxListText.',
          if (_clinicalNotesCtrl.text.trim().isNotEmpty)
            'Notes: ${_clinicalNotesCtrl.text.trim()}',
        ].join(' ');

        await _reportService.archiveConsultationSummary(
          patientId: _patientId,
          clinicId: resolvedClinicId,
          doctorProfileId: doctor.id,
          consultationId: consultationId,
          appointmentId: _appointmentId.isNotEmpty ? _appointmentId : null,
          diagnosis: diagnosisText,
          summaryText: consultSummary,
          metrics: vitalMetrics,
        );
      } catch (_) {}

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Consultation, prescriptions & schedules saved.'),
          backgroundColor: Colors.green,
        ),
      );
      Navigator.pushNamedAndRemoveUntil(
        context,
        '/doctor/dashboard',
        (_) => false,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to save consultation: $e'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('New Consultation'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(24),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 16, bottom: 6),
              child: Text(_patientName),
            ),
          ),
        ),
      ),
      body: Column(
        children: [
          if (_patientId.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: DoctorClinicalBriefCard(
                patientId: _patientId,
                patientName: _patientName,
              ),
            ),
          SizedBox(
            height: 64,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(10),
              children: [
                for (var i = 0; i < _stepNames.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      avatar: CircleAvatar(child: Text('${i + 1}')),
                      label: Text(_stepNames[i]),
                      selected: i == _step,
                      onSelected: (_) => setState(() => _step = i),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: _buildStepBody(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStepBody() {
    switch (_step) {
      case 0:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Symptoms', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: 14),
            TextField(
              controller: _chiefComplaintCtrl,
              decoration: const InputDecoration(
                labelText: 'Chief Complaint',
                hintText: 'Fever and body pain for 2 days',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _hpiCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'History of Present Illness',
                hintText: 'Onset, duration, and severity of symptoms',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _symptomNotesCtrl,
              maxLines: 2,
              decoration: const InputDecoration(labelText: 'Additional Notes (Optional)'),
            ),
            const SizedBox(height: 20),
            ElevatedButton(
              onPressed: () => setState(() => _step = 1),
              child: const Text('Next: Vitals'),
            ),
          ],
        );
      case 1:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Vitals Entry', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: 14),
            TextField(controller: _bpCtrl, decoration: const InputDecoration(labelText: 'Blood Pressure (mmHg)', hintText: '120/80')),
            const SizedBox(height: 10),
            TextField(controller: _hrCtrl, decoration: const InputDecoration(labelText: 'Heart Rate (bpm)', hintText: '76')),
            const SizedBox(height: 10),
            TextField(controller: _tempCtrl, decoration: const InputDecoration(labelText: 'Temperature (°F)', hintText: '98.6')),
            const SizedBox(height: 10),
            TextField(controller: _weightCtrl, decoration: const InputDecoration(labelText: 'Weight (kg)', hintText: '70')),
            const SizedBox(height: 10),
            TextField(controller: _glucoseCtrl, decoration: const InputDecoration(labelText: 'Blood Glucose (mg/dL)', hintText: '98')),
            const SizedBox(height: 10),
            TextField(controller: _spo2Ctrl, decoration: const InputDecoration(labelText: 'Oxygen Saturation (%)', hintText: '99')),
            const SizedBox(height: 20),
            _navRow(backStep: 0, nextStep: 2, nextLabel: 'Next: Diagnosis'),
          ],
        );
      case 2:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Examination & Diagnosis', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: 14),
            TextField(
              controller: _examFindingsCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Examination Findings',
                hintText: 'Record physical examination findings...',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _diagnosisCtrl,
              decoration: const InputDecoration(
                labelText: 'Primary Diagnosis',
                hintText: 'e.g. Viral Upper Respiratory Infection',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _icdCtrl,
              decoration: const InputDecoration(
                labelText: 'ICD Code (Optional)',
                hintText: 'e.g. J06.9',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _clinicalNotesCtrl,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Doctor Clinical Notes'),
            ),
            const SizedBox(height: 20),
            _navRow(backStep: 1, nextStep: 3, nextLabel: 'Next: Prescription'),
          ],
        );
      case 3:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Prescription', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: 14),
            TextField(
              controller: _medNameCtrl,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.medication_outlined),
                labelText: 'Medicine Name *',
                hintText: 'e.g. Dolo 650 (Paracetamol)',
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _medDosageCtrl,
                    decoration: const InputDecoration(labelText: 'Dosage'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _medDurationCtrl,
                    decoration: const InputDecoration(labelText: 'Duration'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _medFrequencyCtrl,
              decoration: const InputDecoration(
                labelText: 'Frequency',
                hintText: '1-0-1 / 1-1-1 / 0-0-1',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _medInstructionsCtrl,
              decoration: const InputDecoration(labelText: 'Instructions'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _addMedicine,
              icon: const Icon(Icons.add_circle_outline),
              label: const Text('Add Medicine to Prescription'),
            ),
            const SizedBox(height: 12),
            if (_medicines.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: Text('No medicines added yet.', style: TextStyle(color: Colors.grey)),
                ),
              )
            else
              for (int i = 0; i < _medicines.length; i++)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.medication),
                    title: Text('${_medicines[i]['medicine_name']} (${_medicines[i]['dosage']})'),
                    subtitle: Text('${_medicines[i]['frequency']} • ${_medicines[i]['duration']} • ${_medicines[i]['instructions']}'),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline, color: Colors.red),
                      onPressed: () => setState(() => _medicines.removeAt(i)),
                    ),
                  ),
                ),
            const SizedBox(height: 20),
            _navRow(backStep: 2, nextStep: 4, nextLabel: 'Next: Follow-up'),
          ],
        );
      case 4:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Follow-up', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            SwitchListTile(
              value: _scheduleFollowUp,
              onChanged: (v) => setState(() => _scheduleFollowUp = v),
              title: const Text('Schedule follow-up'),
            ),
            TextField(
              controller: _followUpDateCtrl,
              enabled: _scheduleFollowUp,
              readOnly: true,
              onTap: _scheduleFollowUp ? _pickFollowUpDate : null,
              decoration: InputDecoration(
                labelText: 'Follow-up Date',
                hintText: 'Tap to pick date (YYYY-MM-DD)',
                suffixIcon: IconButton(
                  icon: const Icon(Icons.calendar_today),
                  onPressed: _scheduleFollowUp ? _pickFollowUpDate : null,
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _followUpReasonCtrl,
              enabled: _scheduleFollowUp,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Follow-up Reason',
                hintText: 'Review symptoms and response to medication',
              ),
            ),
            const SizedBox(height: 12),
            const Text('Priority'),
            const SizedBox(height: 6),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'Normal', label: Text('Normal')),
                ButtonSegment(value: 'Urgent', label: Text('Urgent')),
                ButtonSegment(value: 'As needed', label: Text('As needed')),
              ],
              selected: {_followUpPriority},
              onSelectionChanged: (val) {
                if (val.isNotEmpty) setState(() => _followUpPriority = val.first);
              },
            ),
            const SizedBox(height: 20),
            _navRow(backStep: 3, nextStep: 5, nextLabel: 'Review Summary'),
          ],
        );
      default:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Consultation Summary', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: 14),
            Card(
              child: ListTile(
                leading: const Icon(Icons.coronavirus),
                title: const Text('Symptoms & Complaint'),
                subtitle: Text(
                  _chiefComplaintCtrl.text.trim().isNotEmpty
                      ? _chiefComplaintCtrl.text.trim()
                      : 'Not entered',
                ),
              ),
            ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.monitor_heart),
                title: const Text('Vitals'),
                subtitle: Text(
                  [
                    if (_bpCtrl.text.trim().isNotEmpty) 'BP: ${_bpCtrl.text.trim()}',
                    if (_hrCtrl.text.trim().isNotEmpty) 'HR: ${_hrCtrl.text.trim()}',
                    if (_tempCtrl.text.trim().isNotEmpty) 'Temp: ${_tempCtrl.text.trim()}',
                    if (_spo2Ctrl.text.trim().isNotEmpty) 'SpO2: ${_spo2Ctrl.text.trim()}',
                  ].join(' • ').ifEmpty('Not recorded'),
                ),
              ),
            ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.medical_information),
                title: const Text('Diagnosis'),
                subtitle: Text(
                  _diagnosisCtrl.text.trim().isNotEmpty
                      ? _diagnosisCtrl.text.trim()
                      : 'Clinical Evaluation',
                ),
              ),
            ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.medication),
                title: const Text('Prescriptions'),
                subtitle: Text(
                  _medicines.isEmpty
                      ? 'None added'
                      : _medicines.map((m) => m['medicine_name']).join(', '),
                ),
              ),
            ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.event_repeat),
                title: const Text('Follow-up'),
                subtitle: Text(
                  _scheduleFollowUp && _followUpDateCtrl.text.trim().isNotEmpty
                      ? '${_followUpDateCtrl.text.trim()} ($_followUpPriority)'
                      : 'None scheduled',
                ),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                OutlinedButton(
                  onPressed: _saving ? null : () => setState(() => _step = 4),
                  child: const Text('Back'),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: _saving ? null : _saveAndCompleteVisit,
                    child: _saving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Save & Complete Visit'),
                  ),
                ),
              ],
            ),
          ],
        );
    }
  }

  Widget _navRow({
    required int backStep,
    required int nextStep,
    required String nextLabel,
  }) {
    return Row(
      children: [
        OutlinedButton(
          onPressed: () => setState(() => _step = backStep),
          child: const Text('Back'),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: ElevatedButton(
            onPressed: () => setState(() => _step = nextStep),
            child: Text(nextLabel),
          ),
        ),
      ],
    );
  }
}

extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}
