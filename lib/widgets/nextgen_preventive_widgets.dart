import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/theme/color_tokens.dart';
import '../repositories/ai_daily_log_repository.dart';
import '../services/nextgen_preventive_service.dart';

/// Displays active Early Risk Alerts at the top of Patient/Family Dashboard
/// and in the Doctor's QR Check-In Risk View.
class EarlyRiskRadarCard extends StatelessWidget {
  final List<Map<String, dynamic>> alerts;
  final bool isDoctorView;
  final VoidCallback? onBookSpecialist;
  final ValueChanged<String>? onMarkReviewed;
  final ValueChanged<String>? onMarkResolved;

  const EarlyRiskRadarCard({
    super.key,
    required this.alerts,
    this.isDoctorView = false,
    this.onBookSpecialist,
    this.onMarkReviewed,
    this.onMarkResolved,
  });

  /// Returns true when "Book now / Book Nearby ..." should be hidden for [alert].
  static bool shouldHideBookAction(Map<String, dynamic> alert) {
    final status = (alert['status'] ?? 'active').toString().trim().toLowerCase();
    if (status == 'booked' || status == 'resolved' || status == 'dismissed') {
      return true;
    }
    if (alert['doctor_reviewed'] == true && !alert.containsKey('status')) {
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    if (alerts.isEmpty) return const SizedBox.shrink();

    final alert = alerts.first;
    final alertId = (alert['id'] ?? '').toString();
    final status = (alert['status'] ?? 'active').toString().trim().toLowerCase();
    final hideBookAction = shouldHideBookAction(alert);
    final isBooked = status == 'booked';
    final isResolved = status == 'resolved' || status == 'dismissed';
    final category = (alert['risk_category'] ?? 'General').toString();
    final level = (alert['risk_level'] ?? 'moderate').toString().toLowerCase();
    final specialty =
        (alert['recommended_specialty'] ?? 'General Physician').toString();
    final summary = (alert['plain_summary'] ?? '').toString().trim();
    final resolutionNote = (alert['resolution_note'] ?? '').toString().trim();
    final rawActions = alert['numbered_actions'] is List
        ? List<String>.from(
            (alert['numbered_actions'] as List).map((e) => e.toString()),
          )
        : const <String>[];
    final comparisons = alert['marker_comparison'] is List
        ? (alert['marker_comparison'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : const <Map<String, dynamic>>[];

    final isHigh = level == 'high' && !isResolved;
    final accentColor = isResolved
        ? ColorTokens.careGreen
        : (isBooked
            ? ColorTokens.primaryBlue
            : (isHigh ? ColorTokens.error : ColorTokens.warning));
    final bgColor = isResolved
        ? const Color(0xFFF0FDF4)
        : (isBooked
            ? const Color(0xFFEFF6FF)
            : (isHigh ? const Color(0xFFFEF2F2) : const Color(0xFFFFFBEB)));

    return Container(
      key: const Key('early_risk_radar_card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accentColor.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isHigh ? Icons.warning_amber_rounded : Icons.monitor_heart_rounded,
                color: accentColor,
                size: 22,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isDoctorView
                      ? 'Early Risk Alert • $category'
                      : 'Early Risk Radar • $category',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: isHigh ? const Color(0xFF991B1B) : const Color(0xFF92400E),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: accentColor,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  isResolved
                      ? 'RESOLVED'
                      : (isBooked ? 'BOOKED' : level.toUpperCase()),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          if (summary.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              summary,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: ColorTokens.darkNavy,
              ),
            ),
          ],
          if (comparisons.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: comparisons.take(3).map((c) {
                final marker = (c['marker'] ?? '').toString();
                final prev = (c['previous_value'] ?? '').toString();
                final curr = (c['current_value'] ?? '').toString();
                final unit = (c['unit'] ?? '').toString();
                final text = prev.isNotEmpty && prev != 'Normal'
                    ? '$marker: $prev → $curr${unit.isNotEmpty ? ' $unit' : ''}'
                    : '$marker: $curr${unit.isNotEmpty ? ' $unit' : ''}';
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: accentColor.withValues(alpha: 0.25)),
                  ),
                  child: Text(
                    text,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: ColorTokens.darkNavy,
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
          if (rawActions.isNotEmpty) ...[
            const SizedBox(height: 10),
            ...rawActions.take(3).map(
                  (step) => Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      step,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: ColorTokens.darkNavy,
                        height: 1.35,
                      ),
                    ),
                  ),
                ),
          ],
          if (resolutionNote.isNotEmpty && (isBooked || isResolved)) ...[
            const SizedBox(height: 6),
            Text(
              resolutionNote,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: accentColor,
              ),
            ),
          ],
          const SizedBox(height: 10),
          if (!isDoctorView && !isResolved) ...[
            if (!hideBookAction && onBookSpecialist != null)
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const Key('early_risk_book_specialist_btn'),
                  onPressed: onBookSpecialist,
                  style: FilledButton.styleFrom(
                    backgroundColor: ColorTokens.primaryBlue,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  icon: const Icon(Icons.local_hospital_outlined, size: 18),
                  label: Text('Book Nearby $specialty'),
                ),
              ),
            if (isBooked)
              Container(
                key: const Key('early_risk_booked_badge'),
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: ColorTokens.primaryBlue.withValues(alpha: 0.3),
                  ),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.event_available_rounded,
                      size: 18,
                      color: ColorTokens.primaryBlue,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Appointment booked — no need to book again.',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: ColorTokens.primaryBlue,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (onMarkResolved != null && alertId.isNotEmpty) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const Key('early_risk_mark_resolved_btn'),
                  onPressed: () => onMarkResolved!(alertId),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: ColorTokens.careGreen,
                    side: BorderSide(
                      color: ColorTokens.careGreen.withValues(alpha: 0.5),
                    ),
                    minimumSize: const Size.fromHeight(48),
                  ),
                  icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
                  label: const Text("I'm better / Mark resolved"),
                ),
              ),
            ],
          ] else if (isDoctorView &&
              !isResolved &&
              alert['doctor_reviewed'] != true &&
              alertId.isNotEmpty &&
              onMarkReviewed != null)
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                onPressed: () => onMarkReviewed!(alertId),
                icon: const Icon(Icons.check_circle_outline, size: 17),
                label: const Text('Mark Reviewed'),
              ),
            ),
        ],
      ),
    );
  }
}

/// Interactive Pre-Visit Symptom Triage Flow (Body-area chips + Symptom input +
/// Red-flag emergency banner OR numbered care steps & nearby physical clinics).
class PreVisitSymptomTriageSheet extends StatefulWidget {
  final NextGenPreventiveService? serviceForTesting;
  final Future<void> Function(String emergencyMessage)? onEmergencyAlertForTesting;
  final void Function(Map<String, dynamic> clinic)? onBookClinic;
  final bool skipLocationLookupForTesting;

  const PreVisitSymptomTriageSheet({
    super.key,
    this.serviceForTesting,
    this.onEmergencyAlertForTesting,
    this.onBookClinic,
    this.skipLocationLookupForTesting = false,
  });

  @override
  State<PreVisitSymptomTriageSheet> createState() =>
      _PreVisitSymptomTriageSheetState();
}

class _PreVisitSymptomTriageSheetState
    extends State<PreVisitSymptomTriageSheet> {
  final TextEditingController _symptomsCtrl = TextEditingController();
  String _selectedBodyArea = 'General';
  bool _running = false;
  bool _alertSent = false;
  SymptomTriageResult? _result;

  static const _bodyAreas = [
    'General',
    'Chest / Heart',
    'Head / ENT',
    'Stomach',
    'Skin',
    'Joint / Back',
  ];

  NextGenPreventiveService get _service =>
      widget.serviceForTesting ?? NextGenPreventiveService();

  @override
  void dispose() {
    _symptomsCtrl.dispose();
    super.dispose();
  }

  Future<void> _analyzeSymptoms() async {
    final text = _symptomsCtrl.text.trim();
    if (text.isEmpty || _running) return;
    setState(() => _running = true);

    Map<String, dynamic>? location;
    if (!widget.skipLocationLookupForTesting) {
      try {
        final perm = await Geolocator.checkPermission()
            .timeout(const Duration(milliseconds: 500));
        if (perm == LocationPermission.whileInUse ||
            perm == LocationPermission.always) {
          final pos = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.low,
              timeLimit: Duration(seconds: 2),
            ),
          );
          location = {'latitude': pos.latitude, 'longitude': pos.longitude};
        }
      } catch (_) {}
    }

    final res = await _service.runSymptomTriage(
      symptoms: text,
      bodyArea: _selectedBodyArea,
      location: location,
    );
    if (!mounted) return;
    setState(() {
      _result = res;
      _running = false;
      _alertSent = false;
    });
  }

  Future<void> _triggerEmergencyAlert() async {
    final msg = _symptomsCtrl.text.trim();
    if (widget.onEmergencyAlertForTesting != null) {
      await widget.onEmergencyAlertForTesting!(msg);
    } else {
      await AiDailyLogRepository().notifyEmergencyContactIfConfigured(
        emergencyMessage: msg,
      );
    }
    if (mounted) {
      setState(() => _alertSent = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Emergency contact alert sent.'),
          backgroundColor: ColorTokens.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Check Symptoms Before Booking',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: ColorTokens.darkNavy,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Pick the body area and describe how you feel to find the right nearby clinic.',
              style: TextStyle(fontSize: 12.5, color: ColorTokens.textSecondary),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _bodyAreas.map((area) {
                final selected = _selectedBodyArea == area;
                return ChoiceChip(
                  key: Key('triage_area_$area'),
                  label: Text(area),
                  selected: selected,
                  selectedColor: ColorTokens.lightBlue,
                  onSelected: (_) => setState(() => _selectedBodyArea = area),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('triage_symptoms_field'),
              controller: _symptomsCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Describe your symptoms',
                hintText: 'E.g. fever and sore throat since yesterday',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('triage_check_btn'),
              onPressed: _running ? null : _analyzeSymptoms,
              style: FilledButton.styleFrom(
                backgroundColor: ColorTokens.primaryBlue,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
              icon: _running
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.health_and_safety_outlined),
              label: Text(_running ? 'Checking...' : 'Check Symptoms'),
            ),
            if (_result != null) ...[
              const SizedBox(height: 16),
              if (_result!.isRedFlag)
                Container(
                  key: const Key('triage_red_flag_banner'),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: ColorTokens.error),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.emergency_rounded, color: ColorTokens.error),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Emergency Warning — Seek Care Immediately',
                              style: TextStyle(
                                color: ColorTokens.error,
                                fontWeight: FontWeight.w800,
                                fontSize: 14.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ..._result!.triageSteps.map(
                        (s) => Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            s,
                            style: const TextStyle(fontSize: 13, height: 1.35),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              key: const Key('triage_emergency_alert_btn'),
                              onPressed: _alertSent ? null : _triggerEmergencyAlert,
                              style: FilledButton.styleFrom(
                                backgroundColor: ColorTokens.error,
                                foregroundColor: Colors.white,
                              ),
                              icon: const Icon(Icons.notifications_active_outlined, size: 18),
                              label: Text(
                                _alertSent ? 'Contact Alerted' : 'Alert Contact',
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: () => launchUrl(Uri.parse('tel:108')),
                            icon: const Icon(Icons.call, size: 18, color: ColorTokens.error),
                            label: const Text(
                              'Call 108',
                              style: TextStyle(color: ColorTokens.error),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                )
              else
                Container(
                  key: const Key('triage_guidance_card'),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: ColorTokens.lightGreen,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: ColorTokens.careGreen.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Recommended Clinic Specialty: ${_result!.recommendedSpecialty}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 14,
                          color: ColorTokens.darkNavy,
                        ),
                      ),
                      const SizedBox(height: 8),
                      ..._result!.triageSteps.map(
                        (s) => Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(s, style: const TextStyle(fontSize: 13)),
                        ),
                      ),
                      if (_result!.matchedClinics.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        const Text(
                          'Nearby Physical Clinics:',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                        ),
                        const SizedBox(height: 6),
                        ..._result!.matchedClinics.take(3).map(
                              (c) => Card(
                                margin: const EdgeInsets.only(bottom: 6),
                                child: ListTile(
                                  dense: true,
                                  title: Text(
                                    (c['name'] ?? 'Clinic').toString(),
                                    style: const TextStyle(fontWeight: FontWeight.w700),
                                  ),
                                  subtitle: Text(
                                    [
                                      c['city'],
                                      if (c['distance_km'] != null)
                                        '${c['distance_km']} km',
                                    ].where((e) => e != null && '$e'.isNotEmpty).join(' • '),
                                  ),
                                  trailing: TextButton(
                                    onPressed: () {
                                      if (widget.onBookClinic != null) {
                                        widget.onBookClinic!(c);
                                      } else {
                                        Navigator.pop(context);
                                        Navigator.pushNamed(
                                          context,
                                          '/patient/clinics/detail',
                                          arguments: c,
                                        );
                                      }
                                    },
                                    child: const Text('Visit'),
                                  ),
                                ),
                              ),
                            ),
                      ],
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Live Clinic & Admin Impact Analytics Panel showing real Supabase counts.
class ClinicImpactDashboardCard extends StatelessWidget {
  final ClinicImpactMetrics metrics;

  const ClinicImpactDashboardCard({
    super.key,
    required this.metrics,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('clinic_impact_dashboard_card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: ColorTokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.insights_rounded, color: ColorTokens.primaryBlue),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Live Clinic Impact & Preventive Outcomes',
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: ColorTokens.darkNavy,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _ImpactTile(
                value: '${metrics.totalQrCheckIns} (${metrics.receptionMinutesSaved}m)',
                label: 'QR Check-Ins & Time Saved',
                color: ColorTokens.primaryBlue,
                icon: Icons.qr_code_scanner_rounded,
              ),
              _ImpactTile(
                value: '${metrics.medicationAdherencePercent.toStringAsFixed(0)}%',
                label: 'Medicine Adherence Rate',
                color: ColorTokens.careGreen,
                icon: Icons.medication_rounded,
              ),
              _ImpactTile(
                value: '${metrics.earlyRiskAlertsFlagged}',
                label: 'Early Risk Alerts Flagged',
                color: ColorTokens.warning,
                icon: Icons.monitor_heart_outlined,
              ),
              _ImpactTile(
                value: '${metrics.waitlistSlotsRefilled}',
                label: 'Waitlist Slots Refilled',
                color: const Color(0xFF0F766E),
                icon: Icons.event_repeat_rounded,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ImpactTile extends StatelessWidget {
  final String value;
  final String label;
  final Color color;
  final IconData icon;

  const _ImpactTile({
    required this.value,
    required this.label,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 150,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 19),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w900,
              color: color,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: ColorTokens.darkNavy,
            ),
          ),
        ],
      ),
    );
  }
}
