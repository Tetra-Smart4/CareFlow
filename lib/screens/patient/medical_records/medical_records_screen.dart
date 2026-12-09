import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/constants/app_constants.dart';
import '../../../repositories/encounter_repository.dart';
import '../../../repositories/medical_record_repository.dart';
import '../../../repositories/prescription_repository.dart';
import '../../../services/ai_health_service.dart';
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

class _MedicalRecordsScreenState extends State<MedicalRecordsScreen>
    with SingleTickerProviderStateMixin {
  final MedicalRecordRepository _recordRepo = MedicalRecordRepository();
  final EncounterRepository _encounterRepo = EncounterRepository();
  final PrescriptionRepository _rxRepo = PrescriptionRepository();
  final AiHealthService _aiService = AiHealthService();
  final ReportAnalysisService _reportService = ReportAnalysisService();
  final TextEditingController _searchCtrl = TextEditingController();

  late TabController _tabController;
  bool _loading = true;
  bool _uploading = false;
  String _searchQuery = '';
  DateTime? _filterDate;

  List<Map<String, dynamic>> _reports = [];
  List<Map<String, dynamic>> _encounters = [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    if (widget.initialReportsForTesting != null) {
      _reports = List<Map<String, dynamic>>.from(widget.initialReportsForTesting!);
    }
    if (widget.initialEncountersForTesting != null) {
      _encounters = List<Map<String, dynamic>>.from(widget.initialEncountersForTesting!);
    }
    if (widget.initialLoadingForTesting == false) {
      _loading = false;
    } else {
      _loadData();
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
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

  List<Map<String, dynamic>> get _filteredEncounters {
    final q = _searchQuery.trim().toLowerCase();
    final d = _filterDateStr;
    return _encounters.where((e) {
      final date = (e['date'] ?? e['created_at'] ?? '').toString();
      if (d != null && !date.startsWith(d)) return false;
      if (q.isEmpty) return true;
      final hay = [
        e['title'],
        e['diagnosis'],
        e['notes'],
        e['source'],
      ].map((v) => (v ?? '').toString().toLowerCase()).join(' ');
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
        _encounterRepo
            .list(patientId: user.id)
            .catchError((_) => <Map<String, dynamic>>[]),
        _aiService
            .loadLogs(patientId: user.id)
            .catchError((_) => <Map<String, dynamic>>[]),
        _recordRepo
            .list(patientId: user.id)
            .catchError((_) => <Map<String, dynamic>>[]),
        _rxRepo
            .list(patientId: user.id)
            .catchError((_) => <Map<String, dynamic>>[]),
      ]);

      final rxList = results[4];
      final timeline = <Map<String, dynamic>>[];
      for (final c in results[1]) {
        final cid = c['id']?.toString() ?? '';
        final linkedRx = rxList
            .where((rx) => rx['consultation_id']?.toString() == cid)
            .toList();
        timeline.add({
          ...c,
          'source': 'Doctor Consultation',
          'date': (c['consultation_date'] ?? c['created_at'] ?? '')
              .toString()
              .split('T')
              .first,
          'title': c['diagnosis'] ?? c['chief_complaint'] ?? 'Consultation',
          if (linkedRx.isNotEmpty) 'prescriptions': linkedRx,
        });
      }
      for (final l in results[2]) {
        timeline.add({
          ...l,
          'source': 'Patient Health Log',
          'date': (l['log_date'] ?? l['created_at'] ?? '')
              .toString()
              .split('T')
              .first,
          'title': l['raw_message'] ?? 'Daily Check-in',
          'notes': l['ai_reply'] ?? '',
        });
      }
      for (final mh in results[3]) {
        timeline.add({
          ...mh,
          'source': 'Medical Profile',
          'date': (mh['last_reviewed_at'] ?? mh['created_at'] ?? '')
              .toString()
              .split('T')
              .first,
          'title': 'Structured Medical History',
        });
      }
      timeline.sort(
        (a, b) => (b['date'] ?? '').toString().compareTo((a['date'] ?? '').toString()),
      );

      if (mounted) {
        setState(() {
          _reports = results[0];
          _encounters = timeline;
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

  void _showExtractionDialog(Map<String, dynamic> report) {
    final title = report['report_type'] ?? 'Report Analysis';
    final date = report['report_date'] ?? '';
    final summary = report['plain_summary'] ?? 'Report extracted successfully.';
    final metrics = report['extracted_metrics'] is List
        ? List<Map<String, dynamic>>.from(report['extracted_metrics'])
        : <Map<String, dynamic>>[];
    final flagged = report['flagged_findings'] is List
        ? List<String>.from(report['flagged_findings'])
        : <String>[];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.7,
          minChildSize: 0.4,
          maxChildSize: 0.92,
          expand: false,
          builder: (_, controller) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              child: ListView(
                controller: controller,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade300,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF3E8FF),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.auto_awesome_rounded,
                          color: Color(0xFF7C3AED),
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            if (date.isNotEmpty)
                              Text(
                                'Report Date: $date',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Plain-Language Summary',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryBlue,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Text(
                      summary,
                      style: const TextStyle(fontSize: 13.5, height: 1.4),
                    ),
                  ),
                  if (flagged.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    const Text(
                      'Flagged Values to Discuss',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.error,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF0F2),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppColors.error.withValues(alpha: 0.2),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: flagged
                            .map(
                              (f) => Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('• ',
                                        style: TextStyle(
                                            color: AppColors.error,
                                            fontWeight: FontWeight.bold)),
                                    Expanded(
                                      child: Text(
                                        f,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    ),
                  ],
                  if (metrics.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    const Text(
                      'Extracted Test Metrics',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ...metrics.map((m) {
                      final status = (m['status'] ?? 'Normal').toString();
                      final isAbnormal =
                          status == 'High' || status == 'Low';

                      return Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isAbnormal
                                ? Colors.orange.withValues(alpha: 0.5)
                                : AppColors.border,
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                m['name']?.toString() ?? 'Test',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            Text(
                              '${m['value'] ?? ''} ${m['unit'] ?? ''}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(width: 8),
                            _statusChip(status),
                          ],
                        ),
                      );
                    }),
                  ],
                  if ((report['signed_url'] ?? '').toString().startsWith('http')) ...[
                    const SizedBox(height: 18),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          Navigator.pushNamed(
                            context,
                            '/shared/pdf',
                            arguments: {
                              'url': report['signed_url'],
                              'title': report['file_name'] ?? title,
                              'summary': summary,
                              'mime_type': report['mime_type'],
                            },
                          );
                        },
                        icon: const Icon(Icons.open_in_new_rounded, size: 18),
                        label: const Text('View Original File'),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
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
        title: const Text('Health History & Reports'),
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
        bottom: TabBar(
          controller: _tabController,
          labelColor: AppColors.primaryBlue,
          unselectedLabelColor: AppColors.textSecondary,
          indicatorColor: AppColors.primaryBlue,
          tabs: [
            Tab(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.timeline_rounded, size: 17),
                    const SizedBox(width: 6),
                    Text('Reports (${_filteredReports.length})'),
                  ],
                ),
              ),
            ),
            Tab(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.medical_information_outlined, size: 17),
                    const SizedBox(width: 6),
                    Text('Date History (${_filteredEncounters.length})'),
                  ],
                ),
              ),
            ),
          ],
        ),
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
                    : TabBarView(
                        controller: _tabController,
                        children: [
                          _buildReportTimelineTab(),
                          _buildEncountersTab(),
                        ],
                      ),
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
    final type = report['report_type'] ?? 'Medical Report';
    final date = report['report_date'] ?? '';
    final fileName = report['file_name'] ?? 'Report';
    final summary = report['plain_summary'] ?? '';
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
                    Icons.chevron_right_rounded,
                    color: AppColors.textSecondary,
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
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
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
                    final status = (m['status'] ?? 'Normal').toString();
                    return _statusChip('${m['name']}: ${m['value']} ($status)');
                  }).toList(),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEncountersTab() {
    final visibleTimeline = _filteredEncounters;
    if (visibleTimeline.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.folder_open_outlined, size: 56, color: Colors.grey),
              SizedBox(height: 16),
              Text(
                'No Matching Timeline Entries',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              SizedBox(height: 8),
              Text(
                'Consultations, clinical notes, and AI health check-ins will appear here in chronological order.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
      itemCount: visibleTimeline.length,
      itemBuilder: (context, index) {
        final item = visibleTimeline[index];
        final date = (item['date'] ??
                item['created_at']?.toString().split('T').first ??
                '')
            .toString();
        final title = (item['title'] ?? item['diagnosis'] ?? 'Clinical Event')
            .toString();
        final source = (item['source'] ?? 'Record').toString();
        final doctorName = (item['doctor_name'] ?? '').toString().trim();
        final followUpDate = (item['follow_up_date'] ?? '').toString().trim();
        final subParts = [
          if (date.isNotEmpty) date,
          source,
          if (doctorName.isNotEmpty)
            doctorName.toLowerCase().startsWith('dr.')
                ? doctorName
                : 'Dr. $doctorName',
          if (followUpDate.isNotEmpty) 'Follow-up: $followUpDate',
        ];

        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            leading: CircleAvatar(
              child: Icon(
                source.contains('Consultation')
                    ? Icons.medical_services_outlined
                    : Icons.timeline_rounded,
              ),
            ),
            title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(subParts.join(' • ')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.pushNamed(
              context,
              '/patient/records/detail',
              arguments: item,
            ),
          ),
        );
      },
    );
  }
}
