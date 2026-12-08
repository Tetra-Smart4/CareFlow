import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/app_colors.dart';
import '../../../repositories/medication_adherence_repository.dart';
import '../../../repositories/medication_repository.dart';
import '../../../services/medication_reminder_service.dart';

class MedicationReminderScreen extends StatefulWidget {
  const MedicationReminderScreen({super.key});

  @override
  State<MedicationReminderScreen> createState() =>
      _MedicationReminderScreenState();
}

class _MedicationReminderScreenState extends State<MedicationReminderScreen> {
  final MedicationRepository _repo = MedicationRepository();
  final MedicationAdherenceRepository _adherenceRepo =
      MedicationAdherenceRepository();
  final MedicationReminderService _reminderService = MedicationReminderService();

  bool _loading = true;
  List<Map<String, dynamic>> _doses = [];
  Map<String, dynamic>? _selectedDose;

  // In-app alert banner state
  String? _bannerMessage;
  String? _bannerType; // 'success' | 'escalation' | 'warning'

  @override
  void initState() {
    super.initState();
    _fetchDoses();
  }

  Future<void> _fetchDoses() async {
    setState(() => _loading = true);
    final user = Supabase.instance.client.auth.currentUser;
    if (user != null) {
      final adherenceModels = await _adherenceRepo.getTodayDoses(user.id);
      final adherenceHistory = adherenceModels.isNotEmpty
          ? adherenceModels
          : await _adherenceRepo.getDoseHistory(user.id, limit: 30);
      final scheduled = await _repo.listScheduledDoses(patientId: user.id);

      final merged = <Map<String, dynamic>>[];
      final seenIds = <String>{};

      for (final a in adherenceHistory) {
        if (a.id.isNotEmpty) seenIds.add(a.id);
        merged.add({
          'id': a.id,
          'patient_id': a.patientId,
          'medicine_name': a.medicineName,
          'dosage': a.dosage ?? 'As prescribed',
          'instructions': a.instructions ?? 'Take with water after meals.',
          'scheduled_time': a.scheduledTime?.toIso8601String(),
          'status': a.status.name == 'notTaken' ? 'not_taken' : a.status.name,
          '_source': 'adherence',
        });
      }

      for (final s in scheduled) {
        final sid = s['id']?.toString() ?? '';
        if (sid.isNotEmpty && seenIds.contains(sid)) continue;
        merged.add({
          ...s,
          '_source': 'scheduled',
        });
      }

      if (mounted) {
        setState(() {
          _doses = merged;
          final pending = merged.where((d) {
            final s = (d['status'] ?? '').toString().toLowerCase();
            return s == 'pending' || s == 'scheduled';
          }).toList();
          _selectedDose =
              pending.isNotEmpty ? pending.first : (merged.isNotEmpty ? merged.first : null);
          _loading = false;
        });
      }
    } else {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _markTaken(Map<String, dynamic> dose) async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return;

    final doseId = dose['id'].toString();
    final medName = dose['medicine_name'] ?? dose['name'] ?? 'Prescribed Medicine';
    final dosage = dose['dosage']?.toString();
    final source = dose['_source']?.toString() ?? 'adherence';

    setState(() => _loading = true);
    try {
      await _reminderService.markTaken(
        doseId: doseId,
        patientId: user.id,
        medicineName: medName,
        dosage: dosage,
        source: source,
      );

      if (mounted) {
        setState(() {
          _bannerType = 'success';
          _bannerMessage = '✅ Dose Confirmed: You took $medName ($dosage). Medical adherence logged.';
        });
        await _fetchDoses();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error updating dose: $e')),
        );
      }
    }
  }

  Future<void> _markSkipped(Map<String, dynamic> dose) async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Skip This Dose?'),
        content: const Text(
          'Skipping or missing a critical scheduled medication will be recorded in your adherence history. If you have an emergency contact configured, an automated escalation alert will be flagged for check-in.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm Skip'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final doseId = dose['id'].toString();
    final medName = dose['medicine_name'] ?? dose['name'] ?? 'Prescribed Medicine';
    final dosage = dose['dosage']?.toString();
    final scheduledTime = dose['scheduled_time']?.toString();
    final source = dose['_source']?.toString() ?? 'adherence';

    setState(() => _loading = true);
    try {
      final contact = await _reminderService.markSkipped(
        doseId: doseId,
        patientId: user.id,
        medicineName: medName,
        dosage: dosage,
        scheduledTime: scheduledTime,
        reason: 'Skipped by patient from reminders',
        source: source,
      );

      if (mounted) {
        setState(() {
          if (contact != null) {
            final contactName = contact['name'] ?? 'Emergency Contact';
            final contactPhone = contact['phone'] ?? '';
            _bannerType = 'escalation';
            _bannerMessage =
                '⚠️ Dose Skipped & Escalated: $medName was marked missed. Automated alert flagged for $contactName ($contactPhone).';
          } else {
            _bannerType = 'warning';
            _bannerMessage =
                '⚠️ Dose Skipped: $medName marked missed. No emergency contact registered for automated check-in escalation.';
          }
        });
        await _fetchDoses();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error updating dose: $e')),
        );
      }
    }
  }

  Widget _buildBanner() {
    if (_bannerMessage == null) return const SizedBox.shrink();

    Color bgColor;
    Color borderColor;
    Color iconColor;
    IconData icon;

    if (_bannerType == 'success') {
      bgColor = const Color(0xFFF0FDF4);
      borderColor = const Color(0xFFBBF7D0);
      iconColor = AppColors.primaryGreen;
      icon = Icons.check_circle_rounded;
    } else if (_bannerType == 'escalation') {
      bgColor = const Color(0xFFFEF2F2);
      borderColor = const Color(0xFFFECACA);
      iconColor = AppColors.error;
      icon = Icons.warning_rounded;
    } else {
      bgColor = const Color(0xFFFFFBEB);
      borderColor = const Color(0xFFFDE68A);
      iconColor = Colors.amber.shade800;
      icon = Icons.info_rounded;
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: iconColor, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _bannerMessage!,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: _bannerType == 'success'
                        ? const Color(0xFF166534)
                        : _bannerType == 'escalation'
                            ? const Color(0xFF991B1B)
                            : const Color(0xFF92400E),
                    height: 1.35,
                  ),
                ),
                if (_bannerType == 'warning') ...[
                  const SizedBox(height: 6),
                  InkWell(
                    onTap: () => Navigator.pushNamed(context, '/patient/emergency'),
                    child: const Text(
                      'Tap here to add an Emergency Contact →',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: AppColors.primaryBlue,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 16),
            color: Colors.grey.shade600,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            onPressed: () => setState(() => _bannerMessage = null),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Medication Reminders'),
        actions: [
          IconButton(
            tooltip: 'Emergency Contacts',
            icon: const Icon(Icons.emergency_outlined, color: AppColors.error),
            onPressed: () => Navigator.pushNamed(context, '/patient/emergency'),
          ),
          IconButton(
            tooltip: 'Medication History',
            icon: const Icon(Icons.history_rounded),
            onPressed: () =>
                Navigator.pushNamed(context, '/patient/medications/history'),
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _fetchDoses,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _fetchDoses,
              child: ListView(
                padding: const EdgeInsets.only(bottom: 30),
                children: [
                  _buildBanner(),
                  if (_doses.isEmpty)
                    _buildEmptyState()
                  else ...[
                    if (_selectedDose != null) _buildHeroDoseCard(_selectedDose!),
                    _buildAllDosesSection(),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 60),
        child: Column(
          children: [
            Container(
              width: 70,
              height: 70,
              decoration: const BoxDecoration(
                color: Color(0xFFDCFCE7),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.check_circle_outline,
                size: 38,
                color: AppColors.primaryGreen,
              ),
            ),
            const SizedBox(height: 18),
            const Text(
              'All Doses Confirmed',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text(
              'You have no pending scheduled medication reminders at this time. Keep up the good work staying on track!',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.4),
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: () =>
                      Navigator.pushNamed(context, '/patient/medications/history'),
                  icon: const Icon(Icons.history, size: 16),
                  label: const Text('View History'),
                ),
                const SizedBox(width: 12),
                ElevatedButton.icon(
                  onPressed: () =>
                      Navigator.pushNamed(context, '/patient/health/adherence'),
                  icon: const Icon(Icons.analytics_outlined, size: 16),
                  label: const Text('Adherence Rate'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeroDoseCard(Map<String, dynamic> dose) {
    final sTime = dose['scheduled_time']?.toString() ?? '';
    final timeStr = sTime.contains('T')
        ? sTime.split('T').last.substring(0, 5)
        : (sTime.isNotEmpty ? sTime : '08:00 AM');
    final dateStr = sTime.contains('T') ? sTime.split('T').first : 'Today';
    final medName = dose['medicine_name'] ?? dose['name'] ?? 'Prescribed Medicine';
    final dosage = dose['dosage'] ?? 'As prescribed';
    final instructions = dose['instructions'] ?? 'Take with water after meals.';
    final status = (dose['status'] ?? 'pending').toString().toLowerCase();
    final isDone = status == 'taken' ||
        status == 'skipped' ||
        status == 'missed' ||
        status == 'not_taken';

    return Container(
      margin: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0F766E), Color(0xFF0D9488)],
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F766E).withValues(alpha: 0.25),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.access_time_filled, color: Colors.white, size: 14),
                    const SizedBox(width: 5),
                    Text(
                      dateStr,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              _buildStatusBadge(status),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            timeStr,
            style: const TextStyle(
              fontSize: 42,
              fontWeight: FontWeight.w900,
              color: Colors.white,
              letterSpacing: -1,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            medName,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Dosage: $dosage',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: Colors.white.withValues(alpha: 0.9),
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Icon(Icons.info_outline, color: Colors.white70, size: 16),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    instructions,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Colors.white,
                      height: 1.3,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          if (isDone)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Center(
                child: Text(
                  status == 'taken' ? '✓ Marked as Taken' : '✕ Marked as Skipped',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ),
            )
          else
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white70),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () => _markSkipped(dose),
                    child: const Text('Skip Dose', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: const Color(0xFF0F766E),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      elevation: 0,
                    ),
                    onPressed: () => _markTaken(dose),
                    icon: const Icon(Icons.check_circle, size: 18),
                    label: const Text('Mark as Taken', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildStatusBadge(String status) {
    Color bg;
    Color fg;
    String text;

    switch (status) {
      case 'taken':
        bg = const Color(0xFFDCFCE7);
        fg = const Color(0xFF166534);
        text = 'TAKEN';
        break;
      case 'skipped':
      case 'missed':
      case 'not_taken':
      case 'unconfirmed':
        bg = const Color(0xFFFEE2E2);
        fg = const Color(0xFF991B1B);
        text = 'SKIPPED';
        break;
      default:
        bg = const Color(0xFFFEF3C7);
        fg = const Color(0xFF92400E);
        text = 'PENDING';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: fg,
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  Widget _buildAllDosesSection() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Today’s Schedule',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              Text(
                '${_doses.length} dose${_doses.length == 1 ? '' : 's'}',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ..._doses.map((d) {
            final med = d['medicine_name'] ?? d['name'] ?? 'Medicine';
            final dosage = d['dosage'] ?? '';
            final sTime = d['scheduled_time']?.toString() ?? '';
            final timeStr = sTime.contains('T')
                ? sTime.split('T').last.substring(0, 5)
                : (sTime.isNotEmpty ? sTime : '08:00');
            final status = (d['status'] ?? 'pending').toString().toLowerCase();
            final isCurrent = _selectedDose != null && _selectedDose!['id'] == d['id'];

            final isSkippedLike = status == 'skipped' ||
                status == 'missed' ||
                status == 'not_taken' ||
                status == 'unconfirmed';

            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isCurrent ? AppColors.primaryBlue : AppColors.border,
                  width: isCurrent ? 1.5 : 1,
                ),
              ),
              child: ListTile(
                onTap: () => setState(() => _selectedDose = d),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: status == 'taken'
                        ? const Color(0xFFF0FDF4)
                        : isSkippedLike
                            ? const Color(0xFFFEF2F2)
                            : AppColors.lightBlue,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    status == 'taken'
                        ? Icons.check_circle_outline
                        : isSkippedLike
                            ? Icons.cancel_outlined
                            : Icons.medication_outlined,
                    color: status == 'taken'
                        ? AppColors.primaryGreen
                        : isSkippedLike
                            ? AppColors.error
                            : AppColors.primaryBlue,
                    size: 22,
                  ),
                ),
                title: Text(
                  med,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                subtitle: Text(
                  '$timeStr • $dosage',
                  style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildStatusBadge(status),
                    if (status != 'taken' && !isSkippedLike) ...[
                      const SizedBox(width: 8),
                      IconButton(
                        icon: const Icon(Icons.check, color: AppColors.primaryGreen),
                        tooltip: 'Mark Taken',
                        onPressed: () => _markTaken(d),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}
