import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/constants/app_constants.dart';
import '../../../models/report.dart';
import '../../../repositories/report_repository.dart';
import '../../../services/report_analysis_service.dart';

class MedicalRecordsScreen extends StatefulWidget {
  final bool? initialLoadingForTesting;
  final List<Map<String, dynamic>>? initialReportsForTesting;
  final List<Map<String, dynamic>>? initialEncountersForTesting;

  const MedicalRecordsScreen({
    super.key,
    this.initialLoadingForTesting,
    this.initialReportsForTesting,
    this.initialEncountersForTesting,
  });

  @override
  State<MedicalRecordsScreen> createState() => _MedicalRecordsScreenState();
}

class _MedicalRecordsScreenState extends State<MedicalRecordsScreen> {
  final ReportRepository _reportRepo = ReportRepository();
  final ReportAnalysisService _reportService = ReportAnalysisService();
  final TextEditingController _searchCtrl = TextEditingController();

  bool _loading = true;
  bool _uploading = false;
  String _searchQuery = '';
  DateTime? _filterDate;

  List<Map<String, dynamic>> _reports = [];

  @override
  void initState() {
    super.initState();
    if (widget.initialReportsForTesting != null) {
      _reports = List<Map<String, dynamic>>.from(widget.initialReportsForTesting!);
    }
    if (widget.initialLoadingForTesting == false) {
      _loading = false;
    } else {
      _loadData();
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  String? get _filterDateStr =>
      _filterDate?.toIso8601String().split('T').first;

  List<Map<String, dynamic>> get _filteredReports {
    final q = _searchQuery.trim().toLowerCase();
    final d = _filterDateStr;
    return _reports.where((r) {
      final date = (r['report_date'] ?? r['created_at'] ?? '').toString();
      if (d != null && !date.startsWith(d)) return false;
      if (q.isEmpty) return true;
      final hay = [
        r['report_type'],
        r['file_name'],
        r['title'],
        r['plain_summary'],
      ].map((e) => (e ?? '').toString().toLowerCase()).join(' ');
      return hay.contains(q);
    }).toList();
  }

  Future<void> _pickFilterDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _filterDate ?? now,
      firstDate: DateTime(2015),
      lastDate: now,
    );
    if (picked != null) {
      setState(() => _filterDate = picked);
    }
  }

  Future<void> _loadData() async {
    setState(() => _loading = true);
    User? user;
    try {
      user = Supabase.instance.client.auth.currentUser;
    } catch (_) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    if (user != null) {
      final results = await Future.wait([
        _reportService
            .loadPatientReports(patientId: user.id)
            .catchError((_) => <Map<String, dynamic>>[]),
        _reportRepo
            .listForPatient(user.id)
            .catchError((_) => <Report>[]),
      ]);

      final extractions = List<Map<String, dynamic>>.from(results[0] as List);
      final rawReports = results[1] as List;
      final byReportId = <String, Map<String, dynamic>>{};

      for (final ex in extractions) {
        final rid = (ex['report_id'] ?? ex['id'] ?? '').toString();
        if (rid.isNotEmpty) byReportId[rid] = Map<String, dynamic>.from(ex);
      }

      final mergedReports = <Map<String, dynamic>>[];
      final seenIds = <String>{};
      for (final r in rawReports) {
        final rMap = r.toJson() as Map<String, dynamic>;
        final rid = (rMap['id'] ?? '').toString();
        final ext = byReportId[rid];
        seenIds.add(rid);
        mergedReports.add({
          ...?ext,
          ...rMap,
          'report_id': rid,
          'signed_url': rMap['file_url'] ?? ext?['signed_url'],
          'plain_summary': ext?['plain_summary'] ??
              rMap['structured_data']?['plain_summary'] ??
              rMap['description'] ??
              '',
          'extracted_metrics': ext?['extracted_metrics'] ??
              rMap['structured_data']?['extracted_metrics'] ??
              const <Map<String, dynamic>>[],
          'flagged_findings': ext?['flagged_findings'] ??
              rMap['structured_data']?['flagged_findings'] ??
              const <String>[],
          'numbered_steps': rMap['structured_data']?['numbered_steps'] ??
              ext?['numbered_steps'] ??
              const <String>[],
        });
      }
      for (final ex in extractions) {
        final rid = (ex['report_id'] ?? ex['id'] ?? '').toString();
        if (!seenIds.contains(rid)) {
          mergedReports.add(ex);
        }
      }

      if (mounted) {
        setState(() {
          _reports = mergedReports;
          _loading = false;
        });
      }
    } else {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pickAndUploadReport() async {
    try {
      final PlatformFile? file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
      );

      if (file == null) return;

      final Uint8List bytes = await file.readAsBytes();

      if (bytes.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not read file data.')),
          );
        }
        return;
      }

      final user = Supabase.instance.client.auth.currentUser;
      if (user == null) return;

      setState(() => _uploading = true);

      // Determine mime type
      final ext = file.extension?.toLowerCase() ?? 'pdf';
      final mimeType = ext == 'pdf'
          ? 'application/pdf'
          : ext == 'png'
              ? 'image/png'
              : 'image/jpeg';

      final extraction = await _reportService.uploadAndAnalyze(
        patientId: user.id,
        fileName: file.name,
        bytes: bytes,
        mimeType: mimeType,
      );

      final persistence = extraction['persistence'] is Map
          ? Map<String, dynamic>.from(extraction['persistence'] as Map)
          : <String, dynamic>{};
      if (persistence['storage_saved'] != true ||
          persistence['db_saved'] != true) {
        throw Exception('Report persistence could not be verified.');
      }

      await _loadData();

      if (mounted) {
        setState(() => _uploading = false);
        _showExtractionDialog(extraction);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _uploading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Upload failed: $e')),
        );
      }
    }
  }

  bool _isDoctorUploadedReport(Map<String, dynamic> report) {
    final role = (report['uploaded_by_role'] ?? '').toString().toLowerCase();
    final docId =
        (report['uploaded_by_doctor_id'] ?? report['doctor_id'] ?? '')
            .toString()
            .trim();
    return role == 'doctor' || docId.isNotEmpty;
  }

  void _continueWithCareFlowAi(Map<String, dynamic> report) {
    final title = (report['title'] ??
            report['file_name'] ??
            report['report_type'] ??
            'Medical Report')
        .toString();
    final date = (report['report_date'] ?? '').toString();
    final summary = (report['plain_summary'] ??
            report['summary'] ??
            report['description'] ??
            '')
        .toString()
        .trim();
    final metrics = report['extracted_metrics'] is List
        ? List<Map<String, dynamic>>.from(report['extracted_metrics'])
        : <Map<String, dynamic>>[];
    final metricStr = metrics
        .take(6)
        .map((m) =>
            '${m['name'] ?? m['test_name']}: ${m['value'] ?? m['result']} ${m['unit'] ?? ''} (${m['status'] ?? m['flag'] ?? 'Normal'})')
        .join('; ');
    final prompt = [
      'Please explain my report "$title"${date.isNotEmpty ? ' ($date)' : ''} in very simple words.',
      if (summary.isNotEmpty) 'Report summary: $summary',
      if (metricStr.isNotEmpty) 'Key values: $metricStr',
    ].join('\n');

    Navigator.pushNamed(
      context,
      '/patient/ai-chat',
      arguments: {
        'initial_prompt': prompt,
        'report_context': report,
      },
    );
  }

  Future<void> _editPatientReport(Map<String, dynamic> report) async {
    final reportId = (report['report_id'] ?? report['id'] ?? '').toString();
    if (reportId.isEmpty || _isDoctorUploadedReport(report)) return;
    final titleCtrl = TextEditingController(
      text: (report['title'] ?? report['file_name'] ?? '').toString(),
    );
    final condCtrl = TextEditingController(
      text: (report['condition_tag'] ?? '').toString(),
    );
    final descCtrl = TextEditingController(
      text: (report['description'] ?? report['plain_summary'] ?? '').toString(),
    );

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Report Details'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleCtrl,
              decoration: const InputDecoration(labelText: 'Report Title'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: condCtrl,
              decoration: const InputDecoration(labelText: 'Condition Tag'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: descCtrl,
              maxLines: 2,
              decoration: const InputDecoration(labelText: 'Notes'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (ok == true) {
      try {
        await _reportRepo.updateReportMetadata(
          reportId: reportId,
          title: titleCtrl.text,
          conditionTag: condCtrl.text,
          description: descCtrl.text,
        );
        await _loadData();
      } catch (_) {}
    }
    titleCtrl.dispose();
    condCtrl.dispose();
    descCtrl.dispose();
  }

  Future<void> _deletePatientReport(Map<String, dynamic> report) async {
    final reportId = (report['report_id'] ?? report['id'] ?? '').toString();
    if (reportId.isEmpty || _isDoctorUploadedReport(report)) return;
    try {
      await _reportRepo.deleteReport(
        reportId: reportId,
        storagePath: report['storage_path']?.toString(),
      );
      if (mounted) {
        setState(() {
          _reports.removeWhere(
            (r) => (r['report_id'] ?? r['id'] ?? '').toString() == reportId,
          );
        });
      }
    } catch (_) {}
  }

  void _showExtractionDialog(Map<String, dynamic> report) {
    final title = (report['title'] ??
            report['file_name'] ??
            report['report_type'] ??
            'Report Summary')
        .toString();
    final summary = (report['plain_summary'] ??
            report['summary'] ??
            report['description'] ??
            'Uploaded medical report.')
        .toString();
    final date = (report['report_date'] ?? '').toString();
    final metrics = report['extracted_metrics'] is List
        ? List<Map<String, dynamic>>.from(report['extracted_metrics'])
        : <Map<String, dynamic>>[];
    final flagged = report['flagged_findings'] is List
        ? List<String>.from(report['flagged_findings'])
        : <String>[];
    final steps = report['numbered_steps'] is List
        ? List<String>.from(report['numbered_steps'].map((e) => e.toString()))
        : <String>[];
    final fileUrl =
        (report['signed_url'] ?? report['file_url'] ?? '').toString();
    final mime = (report['mime_type'] ?? '').toString().toLowerCase();
    final isImage = mime.startsWith('image/') ||
        RegExp(r'\.(png|jpe?g|webp)', caseSensitive: false).hasMatch(fileUrl);
    final zoomCtrl = TransformationController();

    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog.fullscreen(
        child: Scaffold(
          backgroundColor: const Color(0xFFF8FAFC),
          appBar: AppBar(
            title: Text(title, overflow: TextOverflow.ellipsis),
            leading: IconButton(
              icon: const Icon(Icons.close_rounded),
              onPressed: () => Navigator.pop(ctx),
            ),
            actions: [
              IconButton(
                key: const Key('report_zoom_in_btn'),
                tooltip: 'Zoom In',
                icon: const Icon(Icons.zoom_in_rounded),
                onPressed: () {
                  zoomCtrl.value = zoomCtrl.value.clone()
                    ..scaleByDouble(1.25, 1.25, 1.0, 1.0);
                },
              ),
              IconButton(
                key: const Key('report_zoom_out_btn'),
                tooltip: 'Zoom Out',
                icon: const Icon(Icons.zoom_out_rounded),
                onPressed: () {
                  zoomCtrl.value = zoomCtrl.value.clone()
                    ..scaleByDouble(0.8, 0.8, 1.0, 1.0);
                },
              ),
              IconButton(
                key: const Key('report_zoom_reset_btn'),
                tooltip: 'Reset Zoom',
                icon: const Icon(Icons.restart_alt_rounded),
                onPressed: () {
                  zoomCtrl.value = Matrix4.identity();
                },
              ),
            ],
          ),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (date.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      'Report Date: $date',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                if (fileUrl.startsWith('http') && isImage)
                  Container(
                    height: 260,
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InteractiveViewer(
                      key: const Key('report_interactive_viewer'),
                      transformationController: zoomCtrl,
                      minScale: 0.7,
                      maxScale: 4.5,
                      child: Image.network(
                        fileUrl,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => const Center(
                          child: Icon(Icons.broken_image_outlined,
                              color: Colors.white54, size: 42),
                        ),
                      ),
                    ),
                  ),
                const Text(
                  'Simple Summary',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primaryBlue,
                  ),
                ),
                const SizedBox(height: 6),
                InteractiveViewer(
                  minScale: 0.9,
                  maxScale: 3.0,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Text(
                      summary,
                      style: const TextStyle(fontSize: 13.5, height: 1.45),
                    ),
                  ),
                ),
                if (flagged.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  const Text(
                    'Values That Need Attention',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: AppColors.error,
                    ),
                  ),
                  const SizedBox(height: 6),
                  ...flagged.map(
                    (f) => Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text('• $f', style: const TextStyle(fontSize: 13)),
                    ),
                  ),
                ],
                if (metrics.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  const Text(
                    'Structured Test Values',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ...metrics.map((m) {
                    final status =
                        (m['status'] ?? m['flag'] ?? 'Normal').toString();
                    final range =
                        (m['reference_range'] ?? m['normal_range'] ?? '')
                            .toString();
                    return Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  (m['name'] ?? m['test_name'] ?? 'Test')
                                      .toString(),
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13),
                                ),
                                if (range.isNotEmpty)
                                  Text(
                                    'Normal: $range',
                                    style: const TextStyle(
                                        fontSize: 11,
                                        color: AppColors.textSecondary),
                                  ),
                              ],
                            ),
                          ),
                          Text(
                            '${m['value'] ?? m['result'] ?? ''} ${m['unit'] ?? ''}',
                            style: const TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 13),
                          ),
                          const SizedBox(width: 8),
                          _statusChip(status),
                        ],
                      ),
                    );
                  }),
                ],
                if (steps.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  const Text(
                    'Simple Next Steps',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: AppColors.primaryGreen,
                    ),
                  ),
                  const SizedBox(height: 6),
                  ...steps.asMap().entries.map(
                        (e) => Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text('${e.key + 1}. ${e.value}',
                              style: const TextStyle(fontSize: 13)),
                        ),
                      ),
                ],
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    key: const Key('viewer_continue_with_careflow_ai_btn'),
                    onPressed: () {
                      Navigator.pop(ctx);
                      _continueWithCareFlowAi(report);
                    },
                    icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                    label: const Text('Continue with CareFlow AI'),
                  ),
                ),
                if (fileUrl.startsWith('http') && !isImage) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        Navigator.pushNamed(
                          context,
                          '/shared/pdf',
                          arguments: {
                            'url': fileUrl,
                            'title': report['file_name'] ?? title,
                            'summary': summary,
                            'mime_type': report['mime_type'],
                          },
                        );
                      },
                      icon: const Icon(Icons.open_in_new_rounded, size: 18),
                      label: const Text('Open PDF Document'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _statusChip(String status) {
    Color bg;
    Color fg;
    switch (status.toLowerCase()) {
      case 'high':
        bg = const Color(0xFFFFECEE);
        fg = AppColors.error;
        break;
      case 'low':
        bg = const Color(0xFFEFF6FF);
        fg = AppColors.primaryBlue;
        break;
      case 'normal':
        bg = const Color(0xFFF0FDF4);
        fg = AppColors.primaryGreen;
        break;
      default:
        bg = const Color(0xFFF1F5F9);
        fg = AppColors.textSecondary;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        status,
        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: fg),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Reports'),
        actions: [
          IconButton(
            tooltip: 'Filter by Date',
            icon: Icon(
              _filterDate != null
                  ? Icons.event_available_rounded
                  : Icons.calendar_today_rounded,
              color: _filterDate != null ? AppColors.primaryBlue : null,
            ),
            onPressed: _pickFilterDate,
          ),
          IconButton(
            tooltip: 'Doctor Access & Consent',
            icon: const Icon(Icons.shield_outlined, color: AppColors.primaryBlue),
            onPressed: () => Navigator.pushNamed(context, '/patient/consent'),
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loadData,
          ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                child: Column(
                  children: [
                    TextField(
                      controller: _searchCtrl,
                      onChanged: (v) => setState(() => _searchQuery = v),
                      decoration: InputDecoration(
                        hintText: 'Search reports, diagnoses, medicines, or logs...',
                        prefixIcon: const Icon(Icons.search_rounded, size: 20),
                        suffixIcon: _searchQuery.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  _searchCtrl.clear();
                                  setState(() => _searchQuery = '');
                                },
                              )
                            : null,
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: AppColors.border),
                        ),
                      ),
                    ),
                    if (_filterDateStr != null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: InputChip(
                            label: Text('Date: $_filterDateStr'),
                            onDeleted: () => setState(() => _filterDate = null),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _buildReportTimelineTab(),
              ),
            ],
          ),
          if (_uploading)
            Container(
              color: Colors.black.withValues(alpha: 0.35),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 16),
                      const Text(
                        'Uploading & Analyzing Report...',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Powered by $kAiAssistantName & Gemini Flash',
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'upload_report_fab',
        onPressed: _uploading ? null : _pickAndUploadReport,
        icon: const Icon(Icons.upload_file_rounded),
        label: const Text(
          'Upload Report',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
    );
  }

  Widget _buildReportTimelineTab() {
    final visibleReports = _filteredReports;
    if (visibleReports.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 70,
                height: 70,
                decoration: BoxDecoration(
                  color: AppColors.lightBlue,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.description_outlined,
                  size: 34,
                  color: AppColors.primaryBlue,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'No Matching Reports Found',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                'Upload blood tests, radiology scans, or prescription photos. Verified summaries & extracted values appear chronologically.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 20),
              ElevatedButton.icon(
                onPressed: _pickAndUploadReport,
                icon: const Icon(Icons.add_photo_alternate_rounded, size: 18),
                label: const Text('Upload PDF or Photo'),
              ),
            ],
          ),
        ),
      );
    }

    // Group reports by year
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final r in visibleReports) {
      final date = (r['report_date'] ?? r['created_at'] ?? '').toString();
      final year = date.length >= 4 ? date.substring(0, 4) : 'Other';
      grouped.putIfAbsent(year, () => []).add(r);
    }

    final sortedYears = grouped.keys.toList()
      ..sort((a, b) => b.compareTo(a));

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
      itemCount: sortedYears.length,
      itemBuilder: (context, yIdx) {
        final year = sortedYears[yIdx];
        final yearReports = grouped[year]!;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Year Badge
            Container(
              margin: const EdgeInsets.only(top: 8, bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: AppColors.primaryBlue,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                year,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ),

            ...yearReports.map((report) => _buildReportTimelineCard(report)),
          ],
        );
      },
    );
  }

  Widget _buildReportTimelineCard(Map<String, dynamic> report) {
    final reportId = (report['report_id'] ?? report['id'] ?? '').toString();
    final type =
        (report['title'] ?? report['report_type'] ?? 'Medical Report')
            .toString();
    final date = (report['report_date'] ?? '').toString();
    final fileName = (report['file_name'] ?? 'Report').toString();
    final summary =
        (report['plain_summary'] ?? report['description'] ?? '').toString();
    final isDoctorUpload = _isDoctorUploadedReport(report);
    final doctorNameRaw = (report['doctor_name'] ?? '').toString().trim();
    final doctorBadgeLabel = doctorNameRaw.isNotEmpty
        ? 'Uploaded by ${doctorNameRaw.toLowerCase().startsWith('dr.') ? doctorNameRaw : 'Dr. $doctorNameRaw'}'
        : 'Uploaded by Doctor';
    final flagged = report['flagged_findings'] is List
        ? List<String>.from(report['flagged_findings'])
        : <String>[];
    final metrics = report['extracted_metrics'] is List
        ? List<Map<String, dynamic>>.from(report['extracted_metrics'])
        : <Map<String, dynamic>>[];

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _showExtractionDialog(report),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: AppColors.lightBlue,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.article_rounded,
                      color: AppColors.primaryBlue,
                      size: 21,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          type,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          '$date • $fileName',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(
                    Icons.zoom_in_rounded,
                    color: AppColors.primaryBlue,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (isDoctorUpload)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppColors.lightBlue,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        doctorBadgeLabel,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primaryBlue,
                        ),
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppColors.lightGreen,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(
                        'Uploaded by You',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primaryGreen,
                        ),
                      ),
                    ),
                ],
              ),
              if (summary.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  summary,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, height: 1.35),
                ),
              ],
              if (flagged.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF0F2),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.warning_amber_rounded,
                          size: 15, color: AppColors.error),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          flagged.first,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.error,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (metrics.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: metrics.take(3).map((m) {
                    final status =
                        (m['status'] ?? m['flag'] ?? 'Normal').toString();
                    return _statusChip(
                        '${m['name'] ?? m['test_name']}: ${m['value'] ?? m['result']} ($status)');
                  }).toList(),
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    key: Key('continue_with_careflow_ai_$reportId'),
                    onPressed: () => _continueWithCareFlowAi(report),
                    icon: const Icon(Icons.auto_awesome_rounded, size: 15),
                    label: const Text('Continue with CareFlow AI',
                        style: TextStyle(fontSize: 12)),
                  ),
                  if (!isDoctorUpload) ...[
                    TextButton.icon(
                      key: Key('edit_patient_report_$reportId'),
                      onPressed: () => _editPatientReport(report),
                      icon: const Icon(Icons.edit_outlined, size: 15),
                      label: const Text('Edit', style: TextStyle(fontSize: 12)),
                    ),
                    TextButton.icon(
                      key: Key('delete_patient_report_$reportId'),
                      onPressed: () => _deletePatientReport(report),
                      icon: const Icon(Icons.delete_outline_rounded,
                          size: 15, color: AppColors.error),
                      label: const Text('Delete',
                          style:
                              TextStyle(fontSize: 12, color: AppColors.error)),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

}
