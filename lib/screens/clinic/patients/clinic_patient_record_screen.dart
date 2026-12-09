import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/color_tokens.dart';
import '../../../models/report.dart';
import '../../../repositories/clinic_repository.dart';
import '../../../repositories/doctor_repository.dart';
import '../../../repositories/report_repository.dart';
import '../reports/upload_report_screen.dart';
import 'patient_action_helper.dart';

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

  SupabaseClient? get _safeClient {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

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
      final client = _safeClient;
      if (client == null) {
        if (mounted) setState(() => _loading = false);
        return;
      }

      final user = client.auth.currentUser;
      final clinicId = await _clinicRepo.getCurrentUserClinicId() ?? user?.id;
      _clinicId = clinicId;

      if (_patientName == 'Patient' || _patientPhone.isEmpty) {
        try {
          final p = await client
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
        final rawVisits = await client
            .from('careflow_consultations')
            .select()
            .eq('patient_id', widget.patientId)
            .order('created_at', ascending: false);
        _visits = List<Map<String, dynamic>>.from(rawVisits);
      } catch (_) {
        _visits = [];
      }

      try {
        final rawMeds = await client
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

  Future<void> _openPlusMenu() async {
    await showPatientPlusActionMenu(
      context: context,
      patientId: widget.patientId,
      patientName: _patientName,
      clinicId: _clinicId,
      clinicDoctors: _clinicDoctors,
      onSaved: _loadAll,
    );
  }

  Future<void> _openAddVisitDialog() async {
    final saved = await showAddPatientNotesDialog(
      context: context,
      patientId: widget.patientId,
      clinicId: _clinicId,
      clinicDoctors: _clinicDoctors,
    );
    if (saved) await _loadAll();
  }

  Future<void> _openAddMedicationDialog() async {
    final saved = await showAddPrescriptionDialog(
      context: context,
      patientId: widget.patientId,
      clinicId: _clinicId,
      clinicDoctors: _clinicDoctors,
    );
    if (saved) await _loadAll();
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
            tooltip: 'Add Report, Prescription or Notes',
            onPressed: _openPlusMenu,
            icon: const Icon(Icons.add_circle_outline_rounded),
          ),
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
      floatingActionButton: FloatingActionButton(
        onPressed: _openPlusMenu,
        backgroundColor: ColorTokens.primaryBlue,
        foregroundColor: Colors.white,
        tooltip: 'Add Report, Prescription or Notes',
        child: const Icon(Icons.add_rounded),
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
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Add Notes', style: TextStyle(fontSize: 12)),
                    ),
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
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Add Rx', style: TextStyle(fontSize: 12)),
                    ),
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
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Add Report', style: TextStyle(fontSize: 12)),
                    ),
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
          'No visit records yet. Tap "+" to add patient info or notes.',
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
              child: Icon(
                Icons.medical_information_outlined,
                color: ColorTokens.primaryBlue,
              ),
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
          'No medications recorded yet. Tap "+" to add a prescription.',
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
          'No lab or photo reports uploaded yet. Tap "+" to upload.',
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
              child: Icon(
                Icons.description_outlined,
                color: ColorTokens.primaryBlue,
              ),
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
