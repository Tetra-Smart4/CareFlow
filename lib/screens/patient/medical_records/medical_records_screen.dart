import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/constants/app_constants.dart';
import '../../../data/local/careflow_local_db.dart';
import '../../../models/report.dart';
import '../../../repositories/report_repository.dart';
import '../../../services/careflow_ai_preferences.dart';
import '../../../services/offline_file_cache_service.dart';
import '../../../services/offline_sync_service.dart';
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
  String _uploadStage = 'Uploading file...';
  String _searchQuery = '';
  DateTime? _filterDate;

  List<Map<String, dynamic>> _reports = [];
  final Set<String> _offlineAvailablePaths = <String>{};
  final Set<String> _savingOfflinePaths = <String>{};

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

  Future<void> _refreshOfflineAvailability(
    String userId,
    List<Map<String, dynamic>> reports,
  ) async {
    final found = <String>{};
    for (final r in reports) {
      final path = (r['storage_path'] ?? '').toString().trim();
      if (path.isEmpty) continue;
      final ok = await OfflineFileCacheService.instance.isAvailableOffline(
        userId: userId,
        storagePath: path,
        mimeType: r['mime_type']?.toString(),
      );
      if (ok) found.add(path);
    }
    if (mounted) {
      setState(() {
        _offlineAvailablePaths
          ..clear()
          ..addAll(found);
      });
    }
  }

  Future<void> _saveReportForOffline(Map<String, dynamic> report) async {
    final path = (report['storage_path'] ?? '').toString().trim();
    if (path.isEmpty || _savingOfflinePaths.contains(path)) return;
    User? user;
    try {
      user = Supabase.instance.client.auth.currentUser;
    } catch (_) {
      user = null;
    }
    if (user == null) return;
    if (!OfflineSyncService.instance.isOnline.value) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Connect to the internet once to save this report offline.'),
          ),
        );
      }
      return;
    }

    setState(() => _savingOfflinePaths.add(path));
    final bytes = await OfflineFileCacheService.instance.downloadAndCache(
      userId: user.id,
      storagePath: path,
      signedUrl: (report['signed_url'] ?? report['file_url'])?.toString(),
      mimeType: report['mime_type']?.toString(),
    );
    if (mounted) {
      setState(() {
        _savingOfflinePaths.remove(path);
        if (bytes != null && bytes.isNotEmpty) {
          _offlineAvailablePaths.add(path);
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            bytes != null && bytes.isNotEmpty
                ? 'Report saved for offline viewing.'
                : 'Could not save report offline right now.',
          ),
        ),
      );
    }
  }

  Future<void> _loadData() async {
    User? user;
    try {
      user = Supabase.instance.client.auth.currentUser;
    } catch (_) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    if (user == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    // 1. Stale-while-revalidate: render cached Drift reports & extractions first.
    try {
      final db = await CareFlowLocalDb.getInstance();
      final cachedExtractions = await db.getReportExtractions(user.id);
      final cachedReports = await db.getReports(user.id);
      if (cachedExtractions.isNotEmpty || cachedReports.isNotEmpty) {
        final mergedCached = _mergeReportsAndExtractions(
          rawReportMaps: cachedReports,
          extractions: cachedExtractions,
        );
        if (mounted) {
          setState(() {
            _reports = mergedCached;
            _loading = false;
          });
        }
        unawaited(_refreshOfflineAvailability(user.id, mergedCached));
      }
    } catch (_) {}

    if (_reports.isEmpty && mounted) {
      setState(() => _loading = true);
    }

    // 2. Pull-after-push refresh from Supabase when online.
    if (OfflineSyncService.instance.isOnline.value) {
      try {
        await OfflineSyncService.instance.drainOutbox(
          userId: user.id,
          entityType: 'report_extractions',
        );
        final results = await Future.wait([
          _reportService
              .loadPatientReports(patientId: user.id)
              .timeout(OfflineSyncService.networkTimeout)
              .catchError((_) => <Map<String, dynamic>>[]),
          _reportRepo
              .listForPatient(user.id)
              .timeout(OfflineSyncService.networkTimeout)
              .catchError((_) => <Report>[]),
        ]);

        final extractions = List<Map<String, dynamic>>.from(results[0] as List);
        final rawReports = results[1] as List<Report>;
        final rawReportMaps = rawReports.map((r) => r.toJson()).toList();
        final mergedReports = _mergeReportsAndExtractions(
          rawReportMaps: rawReportMaps,
          extractions: extractions,
        );

        try {
          final db = await CareFlowLocalDb.getInstance();
          if (rawReportMaps.isNotEmpty) {
            await db.upsertReports(user.id, rawReportMaps);
          }
          if (extractions.isNotEmpty) {
            await db.upsertReportExtractions(user.id, extractions);
          }
        } catch (_) {}

        if (mergedReports.isNotEmpty && mounted) {
          setState(() {
            _reports = mergedReports;
            _loading = false;
          });
          unawaited(_refreshOfflineAvailability(user.id, mergedReports));
        }
      } catch (_) {}
    }

    if (mounted) setState(() => _loading = false);
  }

  List<Map<String, dynamic>> _mergeReportsAndExtractions({
    required List<Map<String, dynamic>> rawReportMaps,
    required List<Map<String, dynamic>> extractions,
  }) {
    final byReportId = <String, Map<String, dynamic>>{};
    for (final ex in extractions) {
      final rid = (ex['report_id'] ?? ex['id'] ?? '').toString();
      if (rid.isNotEmpty) byReportId[rid] = Map<String, dynamic>.from(ex);
    }

    final mergedReports = <Map<String, dynamic>>[];
    final seenIds = <String>{};
    for (final rMap in rawReportMaps) {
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
    return mergedReports;
  }

  Future<void> _pickAndUploadReport() async {
    try {
      final PlatformFile? file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png', 'webp', 'heic', 'heif'],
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

      final language = await CareFlowAiPreferences.loadLanguage();
      final detailLevel = await CareFlowAiPreferences.loadDetailLevel();
      final extraction = await _reportService.uploadAndAnalyze(
        patientId: user.id,
        fileName: file.name,
        bytes: bytes,
        mimeType: mimeType,
        language: language,
        detailLevel: detailLevel,
        onStageChanged: (stage) {
          if (mounted) setState(() => _uploadStage = stage);
        },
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
        Navigator.pushNamed(
          context,
          '/patient/reports/summary',
          arguments: {'report': extraction},
        );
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
      } catch (e) {
        debugPrint('[MedicalRecordsScreen] editPatientReport failed: $e');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not update report: $e')),
          );
        }
      }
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
    } catch (e) {
      debugPrint('[MedicalRecordsScreen] deletePatientReport failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not delete report: $e')),
        );
      }
    }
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
        bg = const Color(0xFFFFFBEB);
        fg = const Color(0xFFB45309);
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
        leading: IconButton(
          key: const Key('records_back_btn'),
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
          onPressed: () => Navigator.maybePop(context),
        ),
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
                      Text(
                        _uploadStage,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Powered by $kAiAssistantName',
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
        final yearReports = grouped[year]!
          ..sort((a, b) {
            final db = (b['report_date'] ?? b['created_at'] ?? '').toString();
            final da = (a['report_date'] ?? a['created_at'] ?? '').toString();
            return db.compareTo(da);
          });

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

            for (int i = 0; i < yearReports.length; i++) ...[
              Builder(
                builder: (_) {
                  final currDate = (yearReports[i]['report_date'] ??
                          yearReports[i]['created_at'] ??
                          '')
                      .toString()
                      .split('T')
                      .first;
                  final prevDate = i > 0
                      ? (yearReports[i - 1]['report_date'] ??
                              yearReports[i - 1]['created_at'] ??
                              '')
                          .toString()
                          .split('T')
                          .first
                      : '';
                  final parsed = DateTime.tryParse(currDate);
                  const months = [
                    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
                    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
                  ];
                  final dateLabel = parsed != null
                      ? '${parsed.day} ${months[parsed.month - 1]} ${parsed.year}'
                      : currDate;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (currDate.isNotEmpty && currDate != prevDate)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6, left: 2),
                          child: Text(
                            dateLabel,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF334155),
                            ),
                          ),
                        ),
                      _buildReportTimelineCard(yearReports[i]),
                    ],
                  );
                },
              ),
            ],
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
        onTap: () => Navigator.pushNamed(
          context,
          '/patient/reports/summary',
          arguments: {'report': report},
        ),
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
                  Builder(
                    builder: (_) {
                      final storagePath =
                          (report['storage_path'] ?? '').toString().trim();
                      if (storagePath.isEmpty) return const SizedBox.shrink();
                      final isSaved =
                          _offlineAvailablePaths.contains(storagePath);
                      final isSaving =
                          _savingOfflinePaths.contains(storagePath);
                      if (isSaved) {
                        return Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFECFDF5),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: const Color(0xFF10B981),
                              width: 0.6,
                            ),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.offline_pin_rounded,
                                  size: 12, color: Color(0xFF059669)),
                              SizedBox(width: 4),
                              Text(
                                'Available Offline',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF047857),
                                ),
                              ),
                            ],
                          ),
                        );
                      }
                      if (!OfflineFileCacheService
                          .instance.supportsPersistentFiles) {
                        return const SizedBox.shrink();
                      }
                      return InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: isSaving
                            ? null
                            : () => _saveReportForOffline(report),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: const Color(0xFFCBD5E1),
                              width: 0.6,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isSaving)
                                const SizedBox(
                                  width: 11,
                                  height: 11,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.5,
                                  ),
                                )
                              else
                                const Icon(
                                  Icons.download_for_offline_outlined,
                                  size: 12,
                                  color: Color(0xFF334155),
                                ),
                              const SizedBox(width: 4),
                              Text(
                                isSaving ? 'Saving...' : 'Save Offline',
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF334155),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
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
