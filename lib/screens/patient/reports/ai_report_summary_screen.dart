import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_colors.dart';
import '../../../data/local/careflow_local_db.dart';
import '../../../repositories/report_extraction_repository.dart';
import '../../../services/careflow_ai_preferences.dart';
import '../../../services/offline_file_cache_service.dart';
import '../../../services/offline_sync_service.dart';
import '../../../services/pdf_service.dart';
import '../../../services/report_analysis_service.dart';
import '../../../repositories/ai_daily_log_repository.dart';
import '../../../widgets/ai/careflow_ai_controls.dart';
import '../../../widgets/common/careflow_brand_title.dart';
import '../../../widgets/common/careflow_motion.dart';
import '../ai_assistant/careflow_ai_widgets.dart';

/// Dedicated, plain-language AI Report Summary screen designed for children,
/// young adults, and elderly users. Renders:
/// - Green / Amber / Red traffic-light verdict banner (with 108/112 + nearby clinics if red)
/// - Read Aloud (TTS) button & Language (`EN`/`TE`/`HI`) + `Simple`/`Detailed` chips
/// - Formatted summary & `numbered_steps` via `CareFlowFormattedMessageBody`
/// - Draft review & Confirm/Reject bar (`review_status == 'draft'`)
/// - Structured lab numbers (with amber/orange for `LOW`, confidence badges, trends)
/// - Medicine draft cards with pre-filled "Add to Medicine Reminders" sheet
/// - Bill items, document metadata (IST-formatted date), and real PDF/image viewer link
class AiReportSummaryScreen extends StatefulWidget {
  const AiReportSummaryScreen({
    super.key,
    this.initialReport,
    this.initialLanguageForTesting,
    this.initialDetailLevelForTesting,
    this.onReviewStatusChangedForTesting,
    this.onAddReminderTapForTesting,
    this.onOpenClinicTapForTesting,
    this.onOpenMedicineTapForTesting,
    this.launchUrlForTesting,
  });

  final Map<String, dynamic>? initialReport;
  final String? initialLanguageForTesting;
  final String? initialDetailLevelForTesting;
  final Future<void> Function(String extractionId, String newStatus)?
      onReviewStatusChangedForTesting;
  final Future<void> Function(Map<String, dynamic> medicineDraft)?
      onAddReminderTapForTesting;
  final void Function(String clinicQuery)? onOpenClinicTapForTesting;
  final void Function(String medicineName)? onOpenMedicineTapForTesting;
  final Future<bool> Function(Uri uri)? launchUrlForTesting;

  @override
  State<AiReportSummaryScreen> createState() => _AiReportSummaryScreenState();
}

class _AiReportSummaryScreenState extends State<AiReportSummaryScreen> {
  final ReportExtractionRepository _extractionRepo = ReportExtractionRepository();
  final ReportAnalysisService _analysisService = ReportAnalysisService();
  final GlobalKey _reportPdfBoundaryKey = GlobalKey();

  Map<String, dynamic>? _report;
  bool _argsHandled = false;
  bool _loadingRemote = false;
  bool _updatingStatus = false;
  bool _reanalyzing = false;
  String? _loadError;
  String _language = 'en';
  String _detailLevel = 'simple';

  @override
  void initState() {
    super.initState();
    _report = widget.initialReport != null
        ? Map<String, dynamic>.from(widget.initialReport!)
        : null;
    if (widget.initialLanguageForTesting != null) {
      _language = CareFlowAiPreferences.normalizeLanguage(
        widget.initialLanguageForTesting,
      );
    } else {
      CareFlowAiPreferences.loadLanguage().then((val) {
        if (mounted) setState(() => _language = val);
      });
    }
    if (widget.initialDetailLevelForTesting != null) {
      _detailLevel = CareFlowAiPreferences.normalizeDetailLevel(
        widget.initialDetailLevelForTesting,
      );
    } else {
      CareFlowAiPreferences.loadDetailLevel().then((val) {
        if (mounted) setState(() => _detailLevel = val);
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_argsHandled) return;
    _argsHandled = true;
    if (_report != null) {
      _cacheCurrentReportFileInBackground();
      return;
    }

    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is Map) {
      final mapArgs = Map<String, dynamic>.from(args);
      if (mapArgs['report'] is Map) {
        _report = Map<String, dynamic>.from(mapArgs['report'] as Map);
        _cacheCurrentReportFileInBackground();
      } else if (mapArgs.containsKey('extracted_metrics') ||
          mapArgs.containsKey('plain_summary') ||
          mapArgs.containsKey('structured_data')) {
        _report = mapArgs;
        _cacheCurrentReportFileInBackground();
      } else {
        final reportId = (mapArgs['target_id'] ??
                mapArgs['report_id'] ??
                mapArgs['id'] ??
                '')
            .toString()
            .trim();
        if (reportId.isNotEmpty) {
          _fetchReportById(reportId);
        }
      }
    } else if (args is String && args.trim().isNotEmpty) {
      _fetchReportById(args.trim());
    }
  }

  void _cacheCurrentReportFileInBackground() {
    final r = _report;
    if (r == null || widget.onReviewStatusChangedForTesting != null) return;
    final storagePath = (r['storage_path'] ?? '').toString().trim();
    if (storagePath.isEmpty) return;
    try {
      final uid = Supabase.instance.client.auth.currentUser?.id;
      if (uid != null && OfflineSyncService.instance.isOnline.value) {
        unawaited(
          OfflineFileCacheService.instance.downloadAndCache(
            userId: uid,
            storagePath: storagePath,
            signedUrl: (r['signed_url'] ?? r['file_url'])?.toString(),
            mimeType: r['mime_type']?.toString(),
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _fetchReportById(String reportId) async {
    User? user;
    try {
      user = Supabase.instance.client.auth.currentUser;
    } catch (_) {
      user = null;
    }
    if (user == null) {
      if (mounted) {
        setState(() {
          _loadingRemote = false;
          _loadError = 'Please sign in to view this report summary.';
        });
      }
      return;
    }

    // 1. Stale-while-revalidate from local Drift cache.
    try {
      final db = await CareFlowLocalDb.getInstance();
      final cached = await db.getReportExtractions(user.id);
      final cachedMatch = cached.where((r) {
        final rid = (r['report_id'] ?? '').toString();
        final id = (r['id'] ?? '').toString();
        return rid == reportId || id == reportId;
      }).toList();
      if (cachedMatch.isNotEmpty && mounted) {
        setState(() {
          _report = Map<String, dynamic>.from(cachedMatch.first);
          _loadingRemote = false;
          _loadError = null;
        });
      }
    } catch (_) {}

    if (_report == null && mounted) {
      setState(() {
        _loadingRemote = true;
        _loadError = null;
      });
    }

    // 2. Pull-after-push background refresh when online.
    if (!OfflineSyncService.instance.isOnline.value) {
      if (_report == null && mounted) {
        setState(() {
          _loadingRemote = false;
          _loadError =
              'You are offline and this report summary is not saved locally yet.';
        });
      }
      return;
    }

    try {
      await OfflineSyncService.instance.drainOutbox(
        userId: user.id,
        entityType: 'report_extractions',
      );
      final list = await _analysisService
          .loadPatientReports(patientId: user.id)
          .timeout(OfflineSyncService.networkTimeout);
      if (list.isNotEmpty) {
        try {
          final db = await CareFlowLocalDb.getInstance();
          await db.upsertReportExtractions(user.id, list);
        } catch (_) {}
      }
      final match = list.where((r) {
        final rid = (r['report_id'] ?? '').toString();
        final id = (r['id'] ?? '').toString();
        return rid == reportId || id == reportId;
      }).toList();
      if (mounted) {
        setState(() {
          _loadingRemote = false;
          if (match.isNotEmpty) {
            _report = Map<String, dynamic>.from(match.first);
            _loadError = null;
          } else if (_report == null) {
            _loadError = 'Could not find that report summary.';
          }
        });
        _cacheCurrentReportFileInBackground();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadingRemote = false;
          if (_report == null) {
            _loadError = OfflineSyncService.isNetworkError(e)
                ? 'Offline — this report summary is not saved on this device yet.'
                : 'Failed to load report: $e';
          }
        });
      }
    }
  }

  Map<String, dynamic> get _structured {
    final r = _report;
    if (r == null) return const {};
    final raw = r['structured_data'] ?? r['extracted_data'];
    return raw is Map ? Map<String, dynamic>.from(raw) : const {};
  }

  String _formatIstDate(String rawDate) {
    final clean = rawDate.trim();
    if (clean.isEmpty) return '';
    final parsed = DateTime.tryParse(clean);
    if (parsed == null) return clean;
    final ist = parsed.toUtc().add(const Duration(hours: 5, minutes: 30));
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${ist.day} ${months[ist.month - 1]} ${ist.year}';
  }

  String _resolveOverallStatus(List<Map<String, dynamic>> metrics, String diagnosis) {
    final explicit =
        (_report?['overall_status'] ?? _structured['overall_status'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
    if (explicit == 'green' || explicit == 'amber' || explicit == 'red') {
      return explicit;
    }
    final abnormalCount = metrics.where((m) {
      final st = (m['status'] ?? m['flag'] ?? '').toString().trim().toLowerCase();
      return st == 'high' || st == 'low';
    }).length;
    if (abnormalCount >= 3) return 'red';
    if (abnormalCount >= 1 || diagnosis.isNotEmpty) return 'amber';
    return 'green';
  }

  Future<void> _updateReviewStatus(String newStatus) async {
    final extractionId =
        (_report?['extraction_id'] ?? _report?['id'] ?? '').toString().trim();
    if (extractionId.isEmpty || _updatingStatus) return;

    setState(() => _updatingStatus = true);
    var queuedOffline = false;
    try {
      if (widget.onReviewStatusChangedForTesting != null) {
        await widget.onReviewStatusChangedForTesting!(extractionId, newStatus);
      } else {
        final uid = Supabase.instance.client.auth.currentUser?.id;
        if (!OfflineSyncService.instance.isOnline.value && uid != null) {
          await OfflineSyncService.instance.queueExtractionReviewStatus(
            userId: uid,
            extractionId: extractionId,
            status: newStatus,
          );
          queuedOffline = true;
        } else {
          try {
            await _extractionRepo
                .updateReviewStatus(
                  extractionId: extractionId,
                  status: newStatus,
                )
                .timeout(OfflineSyncService.networkTimeout);
            if (uid != null) {
              try {
                final db = await CareFlowLocalDb.getInstance();
                await db.updateLocalExtractionReviewStatus(
                  userId: uid,
                  extractionId: extractionId,
                  status: newStatus,
                );
              } catch (_) {}
            }
          } catch (e) {
            if (OfflineSyncService.isNetworkError(e) && uid != null) {
              await OfflineSyncService.instance.queueExtractionReviewStatus(
                userId: uid,
                extractionId: extractionId,
                status: newStatus,
              );
              queuedOffline = true;
            } else {
              rethrow;
            }
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _updatingStatus = false;
        _report = {
          ...?_report,
          'review_status': newStatus,
          if (queuedOffline) '_pending_sync': true,
          if (_structured.isNotEmpty)
            'structured_data': {..._structured, 'review_status': newStatus},
        };
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            queuedOffline
                ? 'Saved offline — status will sync automatically.'
                : (newStatus == 'confirmed'
                    ? 'Report values confirmed and saved.'
                    : 'Report draft flagged as rejected.'),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _updatingStatus = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update status: $e')),
      );
    }
  }

  Future<void> _reanalyzeWithPreferences() async {
    final storagePath =
        (_report?['storage_path'] ?? _structured['storage_path'] ?? '')
            .toString()
            .trim();
    if (storagePath.isEmpty || _reanalyzing) return;

    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return;

    setState(() => _reanalyzing = true);
    try {
      final updated = await _analysisService.uploadAndAnalyze(
        patientId: user.id,
        fileName: (_report?['file_name'] ?? 'report.pdf').toString(),
        bytes: const <int>[] as dynamic,
        mimeType: (_report?['mime_type'] ?? 'application/pdf').toString(),
        existingStoragePath: storagePath,
        retryReportId: (_report?['report_id'] ?? _report?['id'] ?? '').toString(),
        retryExtractionId: (_report?['extraction_id'] ?? _report?['id'] ?? '').toString(),
        language: _language,
        detailLevel: _detailLevel,
      );
      if (mounted) {
        setState(() {
          _report = updated;
          _reanalyzing = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _reanalyzing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not refresh summary: $e')),
        );
      }
    }
  }

  void _handleMedicineTap(String medicineName) {
    if (widget.onOpenMedicineTapForTesting != null) {
      widget.onOpenMedicineTapForTesting!(medicineName);
      return;
    }
    Navigator.pushNamed(context, '/patient/doctors/search');
  }

  void _handleClinicTap(String query) {
    if (widget.onOpenClinicTapForTesting != null) {
      widget.onOpenClinicTapForTesting!(query);
      return;
    }
    Navigator.pushNamed(context, '/patient/doctors/search');
  }

  void _openOriginalDocument() {
    final r = _report;
    if (r == null) return;
    final storagePath =
        (r['storage_path'] ?? _structured['storage_path'] ?? '').toString().trim();
    final url = (r['signed_url'] ?? r['file_url'] ?? _structured['file_url'] ?? '')
        .toString()
        .trim();
    final title = (r['title'] ?? r['file_name'] ?? 'Medical Report').toString();
    final mime = (r['mime_type'] ?? _structured['mime_type'] ?? '').toString();
    final summary = (r['plain_summary'] ?? r['summary'] ?? '').toString();

    Navigator.pushNamed(
      context,
      '/shared/pdf',
      arguments: {
        'url': url,
        'storage_path': storagePath,
        'title': title,
        'mime_type': mime,
        'summary': summary,
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = (_report?['title'] ??
            _report?['file_name'] ??
            _report?['report_type'] ??
            'AI Report Summary')
        .toString();

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: Text(title, overflow: TextOverflow.ellipsis),
        actions: [
          if (_report != null)
            IconButton(
              key: const Key('summary_view_original_btn'),
              tooltip: 'View Original File',
              icon: const Icon(Icons.description_outlined),
              onPressed: _openOriginalDocument,
            ),
        ],
      ),
      body: _loadingRemote
          ? const Center(child: CircularProgressIndicator())
          : _report == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _loadError ?? 'No report selected.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.textSecondary),
                    ),
                  ),
                )
              : _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final r = _report!;
    final s = _structured;
    final title = (r['title'] ??
            r['file_name'] ??
            r['report_type'] ??
            'Medical Report')
        .toString();

    final reportDateRaw = (r['report_date'] ?? s['report_date'] ?? '').toString();
    final reportDateIst = _formatIstDate(reportDateRaw);
    final reportTime = (r['report_time'] ?? s['report_time'] ?? '').toString().trim();
    final reportCategory = (r['report_category'] ?? s['report_category'] ?? r['report_type'] ?? 'report')
        .toString()
        .toUpperCase();
    final doctorName = (r['doctor_name'] ?? s['doctor_name'] ?? '').toString().trim();
    final patientAge = (r['patient_age_at_report'] ?? s['patient_age_at_report'] ?? '').toString().trim();
    final doctorNotesVerbatim = (r['doctor_notes_verbatim'] ?? s['doctor_notes_verbatim'] ?? '').toString().trim();
    final summary = (r['plain_summary'] ??
            s['plain_summary'] ??
            r['summary'] ??
            r['description'] ??
            '')
        .toString()
        .trim();
    final autoLang = AiDailyLogRepository.detectMessageLanguage(
      summary,
      fallback: _language,
    );
    final diagnosis = (r['diagnosis'] ?? s['diagnosis'] ?? '').toString().trim();
    final labName = (r['lab_name'] ?? s['lab_name'] ?? '').toString().trim();
    final totalAmount = (r['total_amount'] ?? s['total_amount'] ?? '').toString().trim();
    final reviewStatus =
        (r['review_status'] ?? s['review_status'] ?? 'confirmed').toString().toLowerCase();
    final overallConfidence =
        (r['extraction_confidence'] ?? r['confidence'] ?? s['confidence'] ?? '')
            .toString()
            .toLowerCase();

    final docMeta = s['document_meta'] is Map
        ? Map<String, dynamic>.from(s['document_meta'] as Map)
        : (r['document_meta'] is Map
            ? Map<String, dynamic>.from(r['document_meta'] as Map)
            : <String, dynamic>{});

    final rawMetrics = r['extracted_metrics'] ?? s['extracted_metrics'];
    final metrics = rawMetrics is List
        ? rawMetrics.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];

    final rawMeds = r['medicine_drafts'] ??
        s['medicine_drafts'] ??
        r['medicines'] ??
        s['medicines'];
    final medicines = rawMeds is List
        ? rawMeds.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];

    final rawBills = r['bill_items'] ?? s['bill_items'];
    final billItems = rawBills is List
        ? rawBills.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];

    final rawSteps = r['numbered_steps'] ?? s['numbered_steps'];
    final steps = rawSteps is List
        ? rawSteps.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
        : <String>[];

    final rawTrends = r['biomarker_trends'] ?? s['biomarker_trends'];
    final trends = rawTrends is List
        ? rawTrends.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];
    final trendByKey = <String, Map<String, dynamic>>{
      for (final t in trends)
        if ((t['canonical_test_key'] ?? '').toString().isNotEmpty)
          t['canonical_test_key'].toString(): t,
    };

    final overallStatus = _resolveOverallStatus(metrics, diagnosis);
    final speechText = [
      summary,
      if (steps.isNotEmpty) 'Next steps: ${steps.join('. ')}',
    ].where((p) => p.isNotEmpty).join('\n');

    final warnings = <String>[];
    if (s['truncation_detected'] == true || r['truncation_detected'] == true) {
      warnings.add('This report was very long and may be incomplete. Check against the paper copy.');
    }
    if (s['safety_blocked'] == true || r['safety_blocked'] == true) {
      warnings.add('AI safety filter skipped part of this document.');
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        // 1. Traffic-light Verdict Banner
        CareFlowAnimatedSwap(
          child: KeyedSubtree(
            key: ValueKey('traffic_light_swap_$overallStatus'),
            child: _buildTrafficLightBanner(overallStatus, overallConfidence),
          ),
        ),
        const SizedBox(height: 12),

        // 2. Always-visible Report Actions: Listen & Continue with CareFlow AI (+ Download PDF)
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            CareFlowListenButton(
              key: const Key('report_always_listen_btn'),
              utteranceId: 'summary_${r['id'] ?? 'active'}',
              text: speechText,
              languageCode: autoLang,
              compact: false,
            ),
            FilledButton.icon(
              key: const Key('report_continue_ai_btn'),
              onPressed: () {
                Navigator.pushNamed(
                  context,
                  '/patient/ai-chat',
                  arguments: {
                    'initial_prompt':
                        'Please explain my report "$title" in simple words.',
                  },
                );
              },
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF4F46E5),
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 44),
              ),
              icon: const CareFlowAiLogo(size: 20, showContainer: false),
              label: const Text('Continue with CareFlow AI'),
            ),
            OutlinedButton.icon(
              key: const Key('report_download_pdf_btn'),
              onPressed: () async {
                final saved = await PdfService().downloadReportFromBoundary(
                  boundaryKey: _reportPdfBoundaryKey,
                  fallbackReport: r,
                );
                if (!mounted || !context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      saved != null
                          ? 'PDF report saved: $saved'
                          : 'PDF generated for viewing.',
                    ),
                  ),
                );
              },
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 44),
              ),
              icon: const Icon(Icons.download_rounded, size: 18),
              label: const Text('Download PDF'),
            ),
          ],
        ),
        if (_reanalyzing)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: LinearProgressIndicator(),
          ),
        const SizedBox(height: 12),

        // 3. Draft Confirmation Bar
        if (reviewStatus == 'draft') _buildDraftReviewBanner(),
        if (reviewStatus == 'rejected') _buildRejectedBanner(),
        for (final w in warnings) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFBEB),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFFCD34D)),
            ),
            child: Row(
              children: [
                const Icon(Icons.info_outline_rounded, size: 18, color: Color(0xFFB45309)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    w,
                    style: const TextStyle(fontSize: 12, color: Color(0xFF92400E)),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),

        // 4. Crisp White PDF-Style Document Page (RepaintBoundary enables pixel-accurate Telugu/Hindi PDF export)
        RepaintBoundary(
          key: _reportPdfBoundaryKey,
          child: Container(
            key: const Key('pdf_style_report_page'),
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFCBD5E1)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.05),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const CareFlowAiLogo(size: 32),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'CareFlow Medical Report',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          [
                            reportCategory,
                            if (reportDateIst.isNotEmpty) reportDateIst,
                            if (reportTime.isNotEmpty) reportTime,
                          ].join(' • '),
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (patientAge.isNotEmpty || labName.isNotEmpty || doctorName.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    if (patientAge.isNotEmpty)
                      Text('Patient: $patientAge', style: const TextStyle(fontSize: 11.5, color: Color(0xFF334155))),
                    if (labName.isNotEmpty)
                      Text('Lab/Clinic: $labName', style: const TextStyle(fontSize: 11.5, color: Color(0xFF334155))),
                    if (doctorName.isNotEmpty)
                      Text('Doctor: $doctorName', style: const TextStyle(fontSize: 11.5, color: Color(0xFF334155))),
                  ],
                ),
              ],
              const Divider(height: 22),
              const Text(
                'Simple Summary',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 8),
              CareFlowFormattedMessageBody(
                text: summary.isNotEmpty
                    ? summary
                    : 'Your report is saved. Tap View Original File below to inspect it.',
                onMedicineTap: _handleMedicineTap,
                onClinicTap: _handleClinicTap,
              ),
              if (doctorNotesVerbatim.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text(
                  'Doctor / Patient Notes',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  doctorNotesVerbatim,
                  style: const TextStyle(fontSize: 13, color: Color(0xFF334155), height: 1.4),
                ),
              ],
              if (steps.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text(
                  'Simple Next Steps',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF047857),
                  ),
                ),
                const SizedBox(height: 8),
                for (int i = 0; i < steps.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 22,
                          height: 22,
                          margin: const EdgeInsets.only(right: 8, top: 1),
                          decoration: BoxDecoration(
                            color: const Color(0xFFECFDF5),
                            borderRadius: BorderRadius.circular(7),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            '${i + 1}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF047857),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            steps[i],
                            style: const TextStyle(fontSize: 13.5, height: 1.4),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
        ),

        // 5. Key Lab Numbers
        if (metrics.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text(
            'Key Lab Numbers',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          for (final m in metrics) _buildMetricCard(m, trendByKey),
        ],

        // 6. Extracted Medicine Drafts (never auto-saved!)
        if (medicines.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text(
            'Medicines Found (Drafts)',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          const Text(
            'CareFlow never auto-adds medicines. Check each draft against your prescription before setting a reminder.',
            style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 8),
          for (int i = 0; i < medicines.length; i++)
            _buildMedicineDraftCard(i, medicines[i]),
        ],

        // 7. Bill Items & Document Meta
        if (billItems.isNotEmpty || totalAmount.isNotEmpty || labName.isNotEmpty || reportDateIst.isNotEmpty) ...[
          const SizedBox(height: 16),
          _buildMetaAndBillCard(
            labName: labName,
            reportDateIst: reportDateIst,
            docMeta: docMeta,
            billItems: billItems,
            totalAmount: totalAmount,
          ),
        ],

        // 8. Action Buttons
        const SizedBox(height: 18),
        FilledButton.icon(
          key: const Key('summary_open_original_file_btn'),
          onPressed: _openOriginalDocument,
          icon: const Icon(Icons.picture_as_pdf_rounded),
          label: const Text('View Original File'),
        ),
        const SizedBox(height: 10),
        if ((r['storage_path'] ?? s['storage_path'] ?? '').toString().isNotEmpty)
          OutlinedButton.icon(
            onPressed: _reanalyzing ? null : _reanalyzeWithPreferences,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Re-analyze Report'),
          ),
      ],
    );
  }

  Widget _buildTrafficLightBanner(String status, String confidence) {
    final Color bg;
    final Color border;
    final Color accent;
    final IconData icon;
    final String headline;
    final String subline;

    switch (status) {
      case 'red':
        bg = const Color(0xFFFEF2F2);
        border = const Color(0xFFEF4444);
        accent = const Color(0xFF991B1B);
        icon = Icons.error_rounded;
        headline = 'Please Visit a Doctor Soon';
        subline =
            'Several values or urgent signs need a doctor to check this report in person.';
        break;
      case 'amber':
        bg = const Color(0xFFFFFBEB);
        border = const Color(0xFFF59E0B);
        accent = const Color(0xFF92400E);
        icon = Icons.warning_amber_rounded;
        headline = 'Worth Watching';
        subline =
            'One or more items are slightly outside the normal range. Keep an eye on them and ask a doctor.';
        break;
      default:
        bg = const Color(0xFFECFDF5);
        border = const Color(0xFF10B981);
        accent = const Color(0xFF065F46);
        icon = Icons.check_circle_rounded;
        headline = 'Looks Normal';
        subline = 'Checked values look within the printed normal range.';
    }

    return Container(
      key: Key('traffic_light_banner_$status'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border, width: 1.4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: border, size: 26),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      headline,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: accent,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subline,
                      style: TextStyle(fontSize: 12.5, color: accent),
                    ),
                  ],
                ),
              ),
              if (confidence == 'low')
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: border),
                  ),
                  child: Text(
                    'Low confidence',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: accent,
                    ),
                  ),
                ),
            ],
          ),
          if (status == 'red') ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilledButton.icon(
                  onPressed: () => CareFlowAiEmergencyHelper.launchTel(
                    '108',
                    context: context,
                    launchUrlCallback: widget.launchUrlForTesting,
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFDC2626),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    minimumSize: Size.zero,
                  ),
                  icon: const Icon(Icons.call_rounded, size: 15),
                  label: const Text('Call 108', style: TextStyle(fontSize: 12)),
                ),
                OutlinedButton.icon(
                  onPressed: () => CareFlowAiEmergencyHelper.launchTel(
                    '112',
                    context: context,
                    launchUrlCallback: widget.launchUrlForTesting,
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF991B1B),
                    side: const BorderSide(color: Color(0xFFDC2626)),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    minimumSize: Size.zero,
                  ),
                  icon: const Icon(Icons.phone_in_talk_rounded, size: 15),
                  label: const Text('Helpline 112', style: TextStyle(fontSize: 12)),
                ),
                OutlinedButton.icon(
                  onPressed: () => _handleClinicTap('search'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    minimumSize: Size.zero,
                  ),
                  icon: const Icon(Icons.local_hospital_rounded, size: 15),
                  label: const Text('Nearby Clinics', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDraftReviewBanner() {
    return Container(
      key: const Key('ai_draft_review_banner'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFF59E0B)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.fact_check_outlined, color: Color(0xFFB45309), size: 20),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'AI Draft — please check against your paper report before confirming.',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF92400E),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  key: const Key('confirm_save_extraction_btn'),
                  onPressed: _updatingStatus ? null : () => _updateReviewStatus('confirmed'),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF047857),
                  ),
                  icon: const Icon(Icons.check_circle_outline_rounded, size: 17),
                  label: const Text('Confirm & Save'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                key: const Key('reject_extraction_btn'),
                onPressed: _updatingStatus ? null : () => _updateReviewStatus('rejected'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFB91C1C),
                  side: const BorderSide(color: Color(0xFFFCA5A5)),
                ),
                icon: const Icon(Icons.flag_outlined, size: 17),
                label: const Text('Flag / Reject'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRejectedBanner() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFCA5A5)),
      ),
      child: Row(
        children: [
          const Icon(Icons.flag_rounded, color: Color(0xFFB91C1C), size: 18),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Flagged as rejected. These numbers are excluded from AI trends.',
              style: TextStyle(fontSize: 12, color: Color(0xFF991B1B), fontWeight: FontWeight.w600),
            ),
          ),
          TextButton(
            onPressed: _updatingStatus ? null : () => _updateReviewStatus('confirmed'),
            child: const Text('Undo'),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricCard(
    Map<String, dynamic> m,
    Map<String, Map<String, dynamic>> trendByKey,
  ) {
    final name = (m['name'] ?? m['test_name'] ?? 'Test').toString();
    final value = (m['value'] ?? m['result'] ?? '-').toString();
    final unit = (m['unit'] ?? '').toString();
    final range = (m['normal_range'] ?? m['reference_range'] ?? '').toString();
    final status = (m['status'] ?? m['flag'] ?? 'Normal').toString().trim();
    final statusLower = status.toLowerCase();
    final confidence = (m['confidence'] ?? '').toString().toLowerCase();
    final meaning = (m['simple_meaning'] ?? '').toString().trim();
    final canonicalKey = (m['canonical_test_key'] ?? '').toString();
    final trend = trendByKey[canonicalKey];

    // Traffic-light status colors: HIGH = red, LOW = amber/orange (NOT blue), Normal = green
    final Color chipBg;
    final Color chipFg;
    if (statusLower == 'high') {
      chipBg = const Color(0xFFFEE2E2);
      chipFg = const Color(0xFFB91C1C);
    } else if (statusLower == 'low') {
      chipBg = const Color(0xFFFFFBEB);
      chipFg = const Color(0xFFB45309);
    } else {
      chipBg = const Color(0xFFECFDF5);
      chipFg = const Color(0xFF047857);
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
              ),
              Text(
                '$value $unit'.trim(),
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 13.5,
                  color: chipFg,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                key: Key('metric_status_chip_${name}_${status.toUpperCase()}'),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: chipBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  status,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: chipFg,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (range.isNotEmpty)
                Text(
                  'Ref: $range',
                  style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                ),
              if (confidence == 'low')
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0xFFFCD34D)),
                  ),
                  child: const Text(
                    'Check this number',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFB45309),
                    ),
                  ),
                ),
              if (trend != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEEF2FF),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${trend['direction'] == 'up' ? '↑' : trend['direction'] == 'down' ? '↓' : '→'} ${trend['pct_change']}% vs ${trend['previous_date']}',
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF4338CA),
                    ),
                  ),
                ),
            ],
          ),
          if (meaning.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              meaning,
              style: const TextStyle(fontSize: 12, color: Color(0xFF334155)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMedicineDraftCard(int index, Map<String, dynamic> med) {
    final name = (med['name'] ?? 'Medicine').toString();
    final dosage = (med['dosage'] ?? '').toString().trim();
    final food = (med['food_timing'] ?? med['timing'] ?? '').toString().trim();
    final duration = (med['duration'] ?? '').toString().trim();
    final purpose = (med['simple_purpose'] ?? '').toString().trim();
    final conf = (med['confidence'] ?? '').toString().toLowerCase();

    return Container(
      key: Key('medicine_draft_card_$index'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF0FDF4),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF86EFAC)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.medication_rounded, color: Color(0xFF047857), size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  name,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    color: Color(0xFF065F46),
                  ),
                ),
              ),
              if (conf == 'low')
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0xFFFCD34D)),
                  ),
                  child: const Text(
                    'Verify spelling',
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFFB45309)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            [
              if (dosage.isNotEmpty) dosage,
              if (food.isNotEmpty) food,
              if (duration.isNotEmpty) duration,
            ].join(' • '),
            style: const TextStyle(fontSize: 12, color: Color(0xFF065F46)),
          ),
          if (purpose.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(purpose, style: const TextStyle(fontSize: 12, color: Color(0xFF334155))),
          ],
          const SizedBox(height: 8),
          FilledButton.icon(
            key: Key('add_medicine_reminder_btn_$index'),
            onPressed: () async {
              if (widget.onAddReminderTapForTesting != null) {
                await widget.onAddReminderTapForTesting!(med);
                return;
              }
              final saved = await showAddMedicineDraftReminderSheet(
                context,
                medicineDraft: med,
              );
              if (saved && mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Reminder saved for $name.')),
                );
              }
            },
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF047857),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              minimumSize: Size.zero,
            ),
            icon: const Icon(Icons.alarm_add_rounded, size: 16),
            label: const Text(
              'Add to Medicine Reminders',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetaAndBillCard({
    required String labName,
    required String reportDateIst,
    required Map<String, dynamic> docMeta,
    required List<Map<String, dynamic>> billItems,
    required String totalAmount,
  }) {
    final metaLines = <String>[
      if (labName.isNotEmpty) 'Lab / Clinic: $labName',
      if (reportDateIst.isNotEmpty) 'Report Date (IST): $reportDateIst',
      if ((docMeta['referred_by'] ?? '').toString().trim().isNotEmpty)
        'Referred By: ${docMeta['referred_by']}',
      if ((docMeta['lab_number'] ?? '').toString().trim().isNotEmpty)
        'Lab No: ${docMeta['lab_number']}',
      if ((docMeta['bill_no'] ?? '').toString().trim().isNotEmpty)
        'Bill No: ${docMeta['bill_no']}',
    ];

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Document Details',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          for (final line in metaLines)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(line, style: const TextStyle(fontSize: 12.5, color: Color(0xFF334155))),
            ),
          if (billItems.isNotEmpty) ...[
            const Divider(height: 16),
            const Text(
              'Bill Items',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            for (final item in billItems)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        (item['description'] ?? item['name'] ?? 'Charge').toString(),
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                    Text(
                      (item['amount'] ?? '').toString().startsWith('₹')
                          ? (item['amount'] ?? '').toString()
                          : '₹${item['amount'] ?? ''}',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
          ],
          if (totalAmount.isNotEmpty) ...[
            const Divider(height: 14),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Total Paid',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                  ),
                ),
                Text(
                  totalAmount.startsWith('₹') ? totalAmount : '₹$totalAmount',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                    color: AppColors.primaryBlue,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
