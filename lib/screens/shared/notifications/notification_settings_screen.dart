import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../models/careflow_notification.dart';
import '../../../repositories/notifications_repository.dart';

/// User notification settings backed by `public.notification_preferences`.
/// Security alerts are always enabled and cannot be muted.
class NotificationSettingsScreen extends StatefulWidget {
  final bool? initialLoadingForTesting;
  final NotificationPreferences? initialPreferencesForTesting;

  const NotificationSettingsScreen({
    super.key,
    this.initialLoadingForTesting,
    this.initialPreferencesForTesting,
  });

  @override
  State<NotificationSettingsScreen> createState() =>
      _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState
    extends State<NotificationSettingsScreen> {
  final NotificationsRepository _repo = NotificationsRepository();

  bool _loading = true;
  bool _saving = false;
  late NotificationPreferences _prefs;

  @override
  void initState() {
    super.initState();
    _prefs = widget.initialPreferencesForTesting ??
        const NotificationPreferences(userId: '');
    if (widget.initialLoadingForTesting == false) {
      _loading = false;
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final loaded = await _repo.loadPreferences();
    if (mounted) {
      setState(() {
        _prefs = loaded;
        _loading = false;
      });
    }
  }

  Future<void> _update(NotificationPreferences updated) async {
    setState(() {
      _prefs = updated;
      _saving = true;
    });
    try {
      await _repo.savePreferences(updated);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save settings: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickQuietTime({required bool isStart}) async {
    final raw = isStart ? _prefs.quietStart : _prefs.quietEnd;
    final parts = raw.split(':');
    final initial = TimeOfDay(
      hour: int.tryParse(parts.first) ?? (isStart ? 22 : 7),
      minute: parts.length > 1 ? (int.tryParse(parts[1]) ?? (isStart ? 0 : 30)) : 0,
    );

    final picked = await showTimePicker(context: context, initialTime: initial);
    if (picked == null) return;
    final formatted =
        '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
    await _update(
      isStart
          ? _prefs.copyWith(quietStart: formatted)
          : _prefs.copyWith(quietEnd: formatted),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Notification Settings'),
        actions: [
          if (_saving)
            const Padding(
              padding: EdgeInsets.only(right: 16),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      const Text(
                        'Categories',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Card(
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: const BorderSide(color: AppColors.border),
                        ),
                        child: Column(
                          children: [
                            SwitchListTile(
                              key: const Key('pref_medicine_reminders'),
                              value: _prefs.medicineReminders,
                              onChanged: (v) => _update(
                                _prefs.copyWith(medicineReminders: v),
                              ),
                              secondary: const Icon(
                                Icons.medication_outlined,
                                color: AppColors.primaryBlue,
                              ),
                              title: const Text(
                                'Medicine Reminders',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                              subtitle: const Text(
                                'Pausing mutes missed-dose pushes. Offline local alarms are managed per reminder.',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                            const Divider(height: 1),
                            SwitchListTile(
                              key: const Key('pref_appointments_queue'),
                              value: _prefs.appointmentsQueue,
                              onChanged: (v) => _update(
                                _prefs.copyWith(appointmentsQueue: v),
                              ),
                              secondary: const Icon(
                                Icons.calendar_month_outlined,
                                color: Color(0xFF0F766E),
                              ),
                              title: const Text(
                                'Appointments & Queue',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                              subtitle: const Text(
                                'Bookings, reschedules, QR check-in, and your turn alerts.',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                            const Divider(height: 1),
                            SwitchListTile(
                              key: const Key('pref_reports_records'),
                              value: _prefs.reportsRecords,
                              onChanged: (v) => _update(
                                _prefs.copyWith(reportsRecords: v),
                              ),
                              secondary: const Icon(
                                Icons.description_outlined,
                                color: Color(0xFF4F46E5),
                              ),
                              title: const Text(
                                'Lab Reports & AI Summaries',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                              subtitle: const Text(
                                'Upload confirmations and plain-language AI explanations.',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                            const Divider(height: 1),
                            SwitchListTile(
                              key: const Key('pref_clinic_updates'),
                              value: _prefs.clinicUpdates,
                              onChanged: (v) => _update(
                                _prefs.copyWith(clinicUpdates: v),
                              ),
                              secondary: const Icon(
                                Icons.local_hospital_outlined,
                                color: Color(0xFFD97706),
                              ),
                              title: const Text(
                                'Doctor & Clinic Updates',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                              subtitle: const Text(
                                'When your doctor is available now or OPD is running late.',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                            const Divider(height: 1),
                            SwitchListTile(
                              key: const Key('pref_follow_ups'),
                              value: _prefs.followUps,
                              onChanged: (v) => _update(
                                _prefs.copyWith(followUps: v),
                              ),
                              secondary: const Icon(
                                Icons.event_repeat_rounded,
                                color: Color(0xFF2563EB),
                              ),
                              title: const Text(
                                'Follow-Up Reminders',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                              subtitle: const Text(
                                'Gentle reminders for follow-up visits and preventive checkups.',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      const Text(
                        'Quiet Hours (IST)',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Card(
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: const BorderSide(color: AppColors.border),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Column(
                            children: [
                              SwitchListTile(
                                key: const Key('pref_quiet_hours_toggle'),
                                value: _prefs.quietHoursEnabled,
                                onChanged: (v) => _update(
                                  _prefs.copyWith(quietHoursEnabled: v),
                                ),
                                secondary: const Icon(
                                  Icons.bedtime_outlined,
                                  color: Color(0xFF334155),
                                ),
                                title: const Text(
                                  'Quiet Hours',
                                  style: TextStyle(fontWeight: FontWeight.w700),
                                ),
                                subtitle: const Text(
                                  'Non-urgent lab reports wait until morning. Medicine alarms, queue turns, and security alerts still arrive on time.',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                              if (_prefs.quietHoursEnabled)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: OutlinedButton.icon(
                                          key: const Key('quiet_start_btn'),
                                          onPressed: () =>
                                              _pickQuietTime(isStart: true),
                                          icon: const Icon(
                                            Icons.nights_stay_outlined,
                                            size: 17,
                                          ),
                                          label: Text(
                                            'From ${_prefs.quietStart}',
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: OutlinedButton.icon(
                                          key: const Key('quiet_end_btn'),
                                          onPressed: () =>
                                              _pickQuietTime(isStart: false),
                                          icon: const Icon(
                                            Icons.wb_sunny_outlined,
                                            size: 17,
                                          ),
                                          label: Text(
                                            'To ${_prefs.quietEnd}',
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      const Text(
                        'Security',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Card(
                        key: const Key('security_alerts_always_on_card'),
                        elevation: 0,
                        color: const Color(0xFFF0FDF4),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: const BorderSide(color: Color(0xFFBBF7D0)),
                        ),
                        child: const ListTile(
                          leading: Icon(
                            Icons.shield_rounded,
                            color: Color(0xFF15803D),
                          ),
                          title: Text(
                            'Security Alerts',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF14532D),
                            ),
                          ),
                          subtitle: Text(
                            'New device logins and record deletions always alert you to protect your account.',
                            style: TextStyle(
                              fontSize: 12,
                              color: Color(0xFF166534),
                            ),
                          ),
                          trailing: Chip(
                            label: Text(
                              'Always on',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF166534),
                              ),
                            ),
                            backgroundColor: Color(0xFFDCFCE7),
                            side: BorderSide.none,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}
