import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/constants/app_constants.dart';
import '../../services/report_analysis_service.dart';

class DoctorClinicalBriefCard extends StatefulWidget {
  final String patientId;
  final String? patientName;

  const DoctorClinicalBriefCard({
    super.key,
    required this.patientId,
    this.patientName,
  });

  @override
  State<DoctorClinicalBriefCard> createState() => _DoctorClinicalBriefCardState();
}

class _DoctorClinicalBriefCardState extends State<DoctorClinicalBriefCard> {
  final ReportAnalysisService _service = ReportAnalysisService();

  bool _loading = true;
  bool _isExpanded = true;
  bool _consentRequired = false;
  String? _error;
  Map<String, dynamic>? _brief;

  @override
  void initState() {
    super.initState();
    _fetchBrief();
  }

  @override
  void didUpdateWidget(covariant DoctorClinicalBriefCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.patientId != widget.patientId) {
      _fetchBrief();
    }
  }

  Future<void> _fetchBrief() async {
    setState(() {
      _loading = true;
      _consentRequired = false;
      _error = null;
    });

    final res = await _service.fetchDoctorBrief(patientId: widget.patientId);

    if (!mounted) return;

    if (res['error'] == 'CONSENT_REQUIRED' ||
        res['code'] == 'CONSENT_REQUIRED' ||
        res['status'] == 403) {
      setState(() {
        _loading = false;
        _consentRequired = true;
      });
      return;
    }

    if (res['success'] == true && res['brief'] is Map) {
      setState(() {
        _loading = false;
        _brief = Map<String, dynamic>.from(res['brief']);
      });
    } else {
      setState(() {
        _loading = false;
        _brief = res['brief'] is Map
            ? Map<String, dynamic>.from(res['brief'])
            : null;
        if (_brief == null) {
          _error = res['error']?.toString() ?? 'Unable to load clinical brief.';
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_consentRequired) {
      return _buildConsentLockedCard();
    }

    if (_loading) {
      return Card(
        margin: const EdgeInsets.symmetric(vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    Text(
                      'Generating 30-Second Clinical Brief...',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                      ),
                    ),
                    Text(
                      'Synthesizing logs, reports & vitals via Gemini 2.5 Flash',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_error != null && _brief == null) {
      return Card(
        margin: const EdgeInsets.symmetric(vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              const Icon(Icons.info_outline_rounded,
                  color: AppColors.textSecondary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.refresh_rounded, size: 20),
                onPressed: _fetchBrief,
              ),
            ],
          ),
        ),
      );
    }

    final brief = _brief!;
    final overview = brief['overview']?.toString() ?? 'Patient records reviewed.';
    final symptoms = brief['recent_symptoms'] is List
        ? List<String>.from(brief['recent_symptoms'])
        : <String>[];
    final reportFindings = brief['key_report_findings'] is List
        ? List<String>.from(brief['key_report_findings'])
        : <String>[];
    final medications = brief['active_medications'] is List
        ? List<String>.from(brief['active_medications'])
        : <String>[];
    final questions = brief['suggested_questions'] is List
        ? List<String>.from(brief['suggested_questions'])
        : <String>[];

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFF7C3AED).withValues(alpha: 0.25),
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF7C3AED).withValues(alpha: 0.06),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => setState(() => _isExpanded = !_isExpanded),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF3E8FF),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.auto_awesome_rounded,
                      color: Color(0xFF7C3AED),
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "Doctor's 30-Second Clinical Brief",
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        Text(
                          'AI-synthesized from verified patient records',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: Color(0xFF7C3AED),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      _isExpanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      color: AppColors.textSecondary,
                    ),
                    onPressed: () =>
                        setState(() => _isExpanded = !_isExpanded),
                  ),
                ],
              ),
            ),
          ),

          if (_isExpanded) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Overview
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.speed_rounded,
                          size: 16,
                          color: AppColors.primaryBlue,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            overview,
                            style: const TextStyle(
                              fontSize: 12.5,
                              height: 1.35,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Key Report Findings
                  if (reportFindings.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    _sectionTitle('Key Report Findings (Dates & Abnormal Values)',
                        Icons.description_outlined, AppColors.error),
                    const SizedBox(height: 4),
                    ...reportFindings.map((rf) => _bulletItem(rf, AppColors.error)),
                  ],

                  // Recent Symptoms
                  if (symptoms.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    _sectionTitle('Recent Patient Logs & Symptoms',
                        Icons.healing_outlined, const Color(0xFFE08A26)),
                    const SizedBox(height: 4),
                    ...symptoms.map((s) => _bulletItem(s, const Color(0xFFE08A26))),
                  ],

                  // Active Medications
                  if (medications.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    _sectionTitle('Active Prescriptions',
                        Icons.medication_outlined, AppColors.primaryGreen),
                    const SizedBox(height: 4),
                    ...medications
                        .map((m) => _bulletItem(m, AppColors.primaryGreen)),
                  ],

                  // Suggested Questions
                  if (questions.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    _sectionTitle('Suggested High-Yield Questions',
                        Icons.help_outline_rounded, const Color(0xFF7C3AED)),
                    const SizedBox(height: 4),
                    ...questions
                        .map((q) => _bulletItem(q, const Color(0xFF7C3AED))),
                  ],

                  const SizedBox(height: 10),
                  const Text(
                    'Informational summary generated by $kAiAssistantName. Always exercise independent clinical judgment.',
                    style: TextStyle(
                      fontSize: 9.5,
                      fontStyle: FontStyle.italic,
                      color: AppColors.muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildConsentLockedCard() {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF3C7),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.lock_rounded,
              size: 20,
              color: Color(0xFFD97706),
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "AI Clinical Brief (Locked)",
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF92400E),
                  ),
                ),
                SizedBox(height: 3),
                Text(
                  "Patient consent required to view AI Clinical Brief. The patient must grant record access in their CareFlow app.",
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.35,
                    color: Color(0xFFB45309),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String title, IconData icon, Color color) {
    return Row(
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 5),
        Text(
          title,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      ],
    );
  }

  Widget _bulletItem(String text, Color bulletColor) {
    return Padding(
      padding: const EdgeInsets.only(left: 6, bottom: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '• ',
            style: TextStyle(
              color: bulletColor,
              fontWeight: FontWeight.bold,
              fontSize: 12,
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 12,
                height: 1.3,
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
