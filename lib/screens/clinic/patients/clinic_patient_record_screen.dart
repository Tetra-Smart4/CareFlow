import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/color_tokens.dart';
import '../../../models/report.dart';
import '../../../repositories/clinic_repository.dart';
import '../../../repositories/doctor_repository.dart';
import '../../../repositories/report_repository.dart';
import '../reports/upload_report_screen.dart';

class ClinicPatientRecordScreen extends StatefulWidget {
  final String patientId;
  final String? initialPatientName;
  final String? initialPatientPhone;

  const ClinicPatientRecordScreen({
    super.key,
    required this.patientId,
    this.initialPatientName,
    this.initialPatientPhone,
  });

  @override
  State<ClinicPatientRecordScreen> createState() =>
      _ClinicPatientRecordScreenState();
}

class _ClinicPatientRecordScreenState extends State<ClinicPatientRecordScreen>
    with SingleTickerProviderStateMixin {
  final _clinicRepo = ClinicRepository();
  final _doctorRepo = DoctorRepository();
  final _reportRepo = ReportRepository();

  late TabController _tabController;
  bool _loading = true;
  String? _clinicId;
  String _patientName = 'Patient';
  String _patientPhone = '';

  List<Map<String, dynamic>> _clinicDoctors = [];
  List<Map<String, dynamic>> _visits = [];
  List<Map<String, dynamic>> _medications = [];
  List<Report> _reports = [];

  SupabaseClient get _client => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    if (widget.initialPatientName != null &&
        widget.initialPatientName!.trim().isNotEmpty) {
      _patientName = widget.initialPatientName!.trim();
    }
    if (widget.initialPatientPhone != null &&
        widget.initialPatientPhone!.trim().isNotEmpty) {
      _patientPhone = widget.initialPatientPhone!.trim();
    }
    _loadAll();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() => _loading = true);
    try {
      final user = _client.auth.currentUser;
      final clinicId = await _clinicRepo.getCurrentUserClinicId() ?? user?.id;
      _clinicId = clinicId;

      if (_patientName == 'Patient' || _patientPhone.isEmpty) {
        try {
          final p = await _client
              .from('profiles')
              .select('full_name, phone')
              .eq('id', widget.patientId)
              .maybeSingle();
          if (p != null) {
            final name = (p['full_name'] ?? '').toString().trim();
            final phone = (p['phone'] ?? '').toString().trim();
            if (name.isNotEmpty) _patientName = name;
            if (phone.isNotEmpty) _patientPhone = phone;
          }
        } catch (_) {}
      }

      if (clinicId != null) {
        try {
          _clinicDoctors = await _doctorRepo.getByClinic(clinicId);
        } catch (_) {}
      }

      try {
        final rawVisits = await _client
            .from('careflow_consultations')
            .select()
            .eq('patient_id', widget.patientId)
            .order('created_at', ascending: false);
        _visits = List<Map<String, dynamic>>.from(rawVisits);
      } catch (_) {
        _visits = [];
      }

      try {
        final rawMeds = await _client
            .from('careflow_prescriptions')
            .select()
            .eq('patient_id', widget.patientId)
            .order('created_at', ascending: false);
        _medications = List<Map<String, dynamic>>.from(rawMeds);
      } catch (_) {
        _medications = [];
      }

      try {
        _reports = await _reportRepo.listForPatient(widget.patientId);
      } catch (_) {
        _reports = [];
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openAddVisitDialog() async {
    final diagnosisCtrl = TextEditingController();
    final symptomsCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    final bpCtrl = TextEditingController();
    final hrCtrl = TextEditingController();
    final spo2Ctrl = TextEditingController();
    String? selectedDoctorId =
        _clinicDoctors.isNotEmpty ? _clinicDoctors.first['id']?.toString() : null;
    bool saving = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Add Visit Record'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_clinicDoctors.isNotEmpty) ...[
                  DropdownButtonFormField<String>(
                    initialValue: selectedDoctorId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Attending Doctor',
                      border: OutlineInputBorder(),
                    ),
                    items: _clinicDoctors.map((d) {
                      final dName = d['full_name'] ?? d['name'] ?? 'Doctor';
                      final spec = d['specialization'] ?? 'General';
                      return DropdownMenuItem<String>(
                        value: d['id'].toString(),
                        child: Text('Dr. $dName ($spec)'),
                      );
                    }).toList(),
                    onChanged: (val) =>
                        setDialogState(() => selectedDoctorId = val),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: diagnosisCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Diagnosis / Assessment *',
                    hintText: 'e.g., Acute Viral Upper Respiratory Infection',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: symptomsCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Chief Complaint / Symptoms',
                    hintText: 'e.g., Fever, sore throat for 2 days',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: notesCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Visit Notes & Advice',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: bpCtrl,
                        decoration: const InputDecoration(
                          labelText: 'BP',
                          hintText: '120/80',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: hrCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Pulse',
                          hintText: '76',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: spo2Ctrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'SpO2 %',
                          hintText: '98',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: saving
                  ? null
                  : () async {
                      final diag = diagnosisCtrl.text.trim();
                      if (diag.isEmpty) {
                        ScaffoldMessenger.of(this.context).showSnackBar(
                          const SnackBar(
                            content: Text('Please enter a diagnosis.'),
                          ),
                        );
                        return;
                      }
                      setDialogState(() => saving = true);
                      try {
                        final todayStr =
                            DateTime.now().toIso8601String().split('T').first;
                        final payload = <String, dynamic>{
                          'patient_id': widget.patientId,
                          if (_clinicId != null) 'clinic_id': _clinicId,
                          if (selectedDoctorId != null &&
                              selectedDoctorId!.isNotEmpty)
                            'doctor_id': selectedDoctorId,
                          'consultation_date': todayStr,
                          'diagnosis': diag,
                          if (symptomsCtrl.text.trim().isNotEmpty)
                            'symptoms': symptomsCtrl.text.trim(),
                          if (notesCtrl.text.trim().isNotEmpty)
                            'notes': notesCtrl.text.trim(),
                        };

                        final created = await _client
                            .from('careflow_consultations')
                            .insert(payload)
                            .select()
                            .single();
                        final consultationId = created['id']?.toString();

                        if (bpCtrl.text.trim().isNotEmpty ||
                            hrCtrl.text.trim().isNotEmpty ||
                            spo2Ctrl.text.trim().isNotEmpty) {
                          try {
                            await _client
                                .from('careflow_consultation_vitals')
                                .insert({
                              if (consultationId != null)
                                'consultation_id': consultationId,
                              'patient_id': widget.patientId,
                              if (_clinicId != null) 'clinic_id': _clinicId,
                              if (selectedDoctorId != null)
                                'doctor_id': selectedDoctorId,
                              if (bpCtrl.text.trim().isNotEmpty)
                                'blood_pressure': bpCtrl.text.trim(),
                              if (hrCtrl.text.trim().isNotEmpty)
                                'heart_rate': hrCtrl.text.trim(),
                              if (spo2Ctrl.text.trim().isNotEmpty)
                                'oxygen_saturation': spo2Ctrl.text.trim(),
                            });
                          } catch (_) {}
                        }

                        try {
                          await _client.from('careflow_notifications').insert({
                            'user_id': widget.patientId,
                            'title': 'New Visit Record Added',
                            'body':
                                'A clinic visit record ("$diag") has been saved to your permanent health records.',
                            'type': 'consultation',
                            'is_read': false,
                          });
                        } catch (_) {}

                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            const SnackBar(
                              backgroundColor: ColorTokens.careGreen,
                              content: Text('Visit record saved permanently.'),
                            ),
                          );
                          await _loadAll();
                        }
                      } catch (e) {
                        setDialogState(() => saving = false);
                        if (mounted) {
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            SnackBar(
                              backgroundColor: ColorTokens.error,
                              content: Text('Failed to save visit: $e'),
                            ),
                          );
                        }
                      }
                    },
              child: saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Save Visit'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openAddMedicationDialog() async {
    final medCtrl = TextEditingController();
    final dosageCtrl = TextEditingController();
    final durationCtrl = TextEditingController(text: '5 days');
    final instructionsCtrl = TextEditingController();
    String frequency = 'Twice Daily';
    String? selectedDoctorId =
        _clinicDoctors.isNotEmpty ? _clinicDoctors.first['id']?.toString() : null;
    bool saving = false;

    List<String> timesForFrequency(String freq) {
      switch (freq) {
        case 'Once Daily':
          return ['08:00'];
        case 'Three Times Daily':
          return ['08:00', '14:00', '20:00'];
        case 'Twice Daily':
        default:
          return ['08:00', '20:00'];
      }
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Add Medication / Prescription'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_clinicDoctors.isNotEmpty) ...[
                  DropdownButtonFormField<String>(
                    initialValue: selectedDoctorId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Prescribing Doctor',
                      border: OutlineInputBorder(),
                    ),
                    items: _clinicDoctors.map((d) {
                      final dName = d['full_name'] ?? d['name'] ?? 'Doctor';
                      return DropdownMenuItem<String>(
                        value: d['id'].toString(),
                        child: Text('Dr. $dName'),
                      );
                    }).toList(),
                    onChanged: (val) =>
                        setDialogState(() => selectedDoctorId = val),
                  ),
                  const SizedBox(height: 10),
                ],
                TextField(
                  controller: medCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Medicine Name *',
                    hintText: 'e.g., Paracetamol 500mg',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: dosageCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Dosage *',
                    hintText: 'e.g., 1 tablet',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: frequency,
                  decoration: const InputDecoration(
                    labelText: 'Frequency',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'Once Daily', child: Text('Once Daily')),
                    DropdownMenuItem(value: 'Twice Daily', child: Text('Twice Daily')),
                    DropdownMenuItem(
                        value: 'Three Times Daily',
                        child: Text('Three Times Daily')),
                  ],
                  onChanged: (val) {
                    if (val != null) setDialogState(() => frequency = val);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: durationCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Duration',
                    hintText: 'e.g., 5 days',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: instructionsCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Instructions',
                    hintText: 'e.g., After food',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: saving
                  ? null
                  : () async {
                      final med = medCtrl.text.trim();
                      final dose = dosageCtrl.text.trim();
                      if (med.isEmpty || dose.isEmpty) {
                        ScaffoldMessenger.of(this.context).showSnackBar(
                          const SnackBar(
                            content:
                                Text('Please enter medicine name and dosage.'),
                          ),
                        );
                        return;
                      }
                      setDialogState(() => saving = true);
                      try {
                        final todayStr =
                            DateTime.now().toIso8601String().split('T').first;
                        final times = timesForFrequency(frequency);
                        final createdRx = await _client
                            .from('careflow_prescriptions')
                            .insert({
                              'patient_id': widget.patientId,
                              if (_clinicId != null) 'clinic_id': _clinicId,
                              if (selectedDoctorId != null &&
                                  selectedDoctorId!.isNotEmpty)
                                'doctor_id': selectedDoctorId,
                              'medicine_name': med,
                              'dosage': dose,
                              'frequency': frequency,
                              'duration': durationCtrl.text.trim(),
                              'instructions': instructionsCtrl.text.trim(),
                              'start_date': todayStr,
                              'administration_times': times,
                              'status': 'active',
                            })
                            .select()
                            .single();

                        final rxId = createdRx['id']?.toString();
                        if (rxId != null && rxId.isNotEmpty) {
                          try {
                            await _client.rpc(
                              'careflow_generate_doses_for_prescription',
                              params: {'p_prescription_id': rxId},
                            );
                          } catch (_) {}
                        }

                        try {
                          await _client.from('careflow_notifications').insert({
                            'user_id': widget.patientId,
                            'title': 'New Medication Prescribed',
                            'body':
                                '$med ($dose, $frequency) has been added to your CareFlow Medications.',
                            'type': 'prescription',
                            'is_read': false,
                          });
                        } catch (_) {}

                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            const SnackBar(
                              backgroundColor: ColorTokens.careGreen,
                              content: Text(
                                'Medication added & dose reminders generated.',
                              ),
                            ),
                          );
                          await _loadAll();
                        }
                      } catch (e) {
                        setDialogState(() => saving = false);
                        if (mounted) {
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            SnackBar(
                              backgroundColor: ColorTokens.error,
                              content: Text('Failed to add medication: $e'),
                            ),
                          );
                        }
                      }
                    },
              child: saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Save Medication'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openUploadReport() async {
    final uploaded = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => UploadReportScreen(
          initialPatientId: widget.patientId,
          initialPatientName: _patientName,
        ),
      ),
    );
    if (uploaded == true) {
      await _loadAll();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _patientName,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            if (_patientPhone.isNotEmpty)
              Text(
                _patientPhone,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: ColorTokens.textSecondary,
                ),
              ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: _loading ? null : _loadAll,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          tabs: [
            Tab(text: 'Visits (${_visits.length})'),
            Tab(text: 'Medications (${_medications.length})'),
            Tab(text: 'Reports (${_reports.length})'),
          ],
        ),
      ),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            color: Colors.white,
            child: Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _openAddVisitDialog,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: ColorTokens.primaryBlue,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                    icon: const Icon(Icons.note_add_outlined, size: 17),
                    label: const Text('Add Visit', style: TextStyle(fontSize: 12)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _openAddMedicationDialog,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: ColorTokens.careGreen,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                    icon: const Icon(Icons.medication_outlined, size: 17),
                    label: const Text('Add Rx', style: TextStyle(fontSize: 12)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _openUploadReport,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                    icon: const Icon(Icons.upload_file_rounded, size: 17),
                    label: const Text('Upload', style: TextStyle(fontSize: 12)),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : TabBarView(
                    controller: _tabController,
                    children: [
                      _buildVisitsTab(),
                      _buildMedicationsTab(),
                      _buildReportsTab(),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildVisitsTab() {
    if (_visits.isEmpty) {
      return const Center(
        child: Text(
          'No visit records yet. Tap "Add Visit" above to record one.',
          style: TextStyle(color: ColorTokens.textSecondary),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(14),
      itemCount: _visits.length,
      itemBuilder: (ctx, i) {
        final v = _visits[i];
        final date = (v['consultation_date'] ?? v['created_at'] ?? '')
            .toString()
            .split('T')
            .first;
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            leading: const CircleAvatar(
              backgroundColor: ColorTokens.lightBlue,
              child: Icon(Icons.medical_information_outlined,
                  color: ColorTokens.primaryBlue),
            ),
            title: Text(
              (v['diagnosis'] ?? 'Visit Consultation').toString(),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              [
                if (date.isNotEmpty) date,
                if ((v['symptoms'] ?? '').toString().trim().isNotEmpty)
                  v['symptoms'].toString(),
                if ((v['notes'] ?? '').toString().trim().isNotEmpty)
                  v['notes'].toString(),
              ].join(' • '),
            ),
          ),
        );
      },
    );
  }

  Widget _buildMedicationsTab() {
    if (_medications.isEmpty) {
      return const Center(
        child: Text(
          'No medications recorded yet. Tap "Add Rx" above to prescribe.',
          style: TextStyle(color: ColorTokens.textSecondary),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(14),
      itemCount: _medications.length,
      itemBuilder: (ctx, i) {
        final m = _medications[i];
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            leading: const CircleAvatar(
              backgroundColor: ColorTokens.lightGreen,
              child: Icon(Icons.medication_rounded, color: ColorTokens.careGreen),
            ),
            title: Text(
              '${m['medicine_name'] ?? 'Medication'} (${m['dosage'] ?? ''})',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              [
                m['frequency'],
                m['duration'],
                m['instructions'],
              ]
                  .where((e) => e != null && e.toString().trim().isNotEmpty)
                  .join(' • '),
            ),
          ),
        );
      },
    );
  }

  Widget _buildReportsTab() {
    if (_reports.isEmpty) {
      return const Center(
        child: Text(
          'No lab or photo reports uploaded yet. Tap "Upload" above.',
          style: TextStyle(color: ColorTokens.textSecondary),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(14),
      itemCount: _reports.length,
      itemBuilder: (ctx, i) {
        final r = _reports[i];
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            leading: const CircleAvatar(
              backgroundColor: ColorTokens.lightBlue,
              child: Icon(Icons.description_outlined,
                  color: ColorTokens.primaryBlue),
            ),
            title: Text(
              r.title,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text('${r.reportType} • ${r.reportDate}'),
            onTap: () {
              showDialog<void>(
                context: context,
                builder: (dCtx) => AlertDialog(
                  title: Text(r.title),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Type: ${r.reportType}'),
                      Text('Date: ${r.reportDate}'),
                      if (r.description != null && r.description!.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(r.description!),
                        ),
                      if ((r.fileName ?? '').isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            'File: ${r.fileName} (${r.fileSize ?? ''})',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      if (r.fileUrl.isNotEmpty &&
                          ((r.fileName ?? '').toLowerCase().endsWith('.png') ||
                              (r.fileName ?? '').toLowerCase().endsWith('.jpg') ||
                              (r.fileName ?? '').toLowerCase().endsWith('.jpeg')))
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.network(
                              r.fileUrl,
                              height: 180,
                              fit: BoxFit.contain,
                              errorBuilder: (_, _, _) => const Text(
                                'Image preview unavailable offline.',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dCtx),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }
}
