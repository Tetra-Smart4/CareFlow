import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';

/// Clean onboarding / first-login card asking for notification permission so
/// exact-time offline medicine reminders can fire reliably.
class NotificationPermissionCard extends StatelessWidget {
  final bool requesting;
  final bool permissionDenied;
  final bool exactAlarmsDisabled;
  final VoidCallback onAllow;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onDismiss;

  const NotificationPermissionCard({
    super.key,
    required this.onAllow,
    this.requesting = false,
    this.permissionDenied = false,
    this.exactAlarmsDisabled = false,
    this.onOpenSettings,
    this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final showSettingsAction =
        (permissionDenied || exactAlarmsDisabled) && onOpenSettings != null;

    return Container(
      key: const Key('notification_permission_card'),
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFEFF6FF), Color(0xFFF0FDF4)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: (permissionDenied || exactAlarmsDisabled)
              ? const Color(0xFFFCD34D)
              : const Color(0xFFBFDBFE),
          width: 1.2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppColors.primaryBlue.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  (permissionDenied || exactAlarmsDisabled)
                      ? Icons.notifications_off_outlined
                      : Icons.notifications_active_rounded,
                  color: (permissionDenied || exactAlarmsDisabled)
                      ? const Color(0xFFB45309)
                      : AppColors.primaryBlue,
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      permissionDenied
                          ? 'Notifications are turned off for CareFlow'
                          : exactAlarmsDisabled
                              ? 'Enable exact alarms for on-time reminders'
                              : 'Never miss a tablet—get timely reminders even when offline',
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      permissionDenied
                          ? 'Open Android notification settings to allow medicine alarms and missed-dose alerts.'
                          : exactAlarmsDisabled
                              ? 'Without exact alarms permission, daily medicine reminders may arrive late.'
                              : 'CareFlow sends exact-time local alarms and private missed-dose alerts.',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFF475569),
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              if (onDismiss != null)
                IconButton(
                  tooltip: 'Not now',
                  icon: const Icon(Icons.close_rounded, size: 18),
                  color: const Color(0xFF64748B),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  onPressed: onDismiss,
                ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: ElevatedButton.icon(
              key: showSettingsAction
                  ? const Key('open_notification_settings_btn')
                  : const Key('allow_reminders_btn'),
              onPressed: requesting
                  ? null
                  : (showSettingsAction ? onOpenSettings : onAllow),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryBlue,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: requesting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Icon(
                      showSettingsAction
                          ? Icons.settings_outlined
                          : Icons.alarm_on_rounded,
                      size: 20,
                    ),
              label: Text(
                showSettingsAction
                    ? 'Open Notification Settings'
                    : 'Allow Reminders',
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          if (onDismiss != null) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: const Key('snooze_reminders_btn'),
                onPressed: onDismiss,
                child: const Text(
                  'Not now',
                  style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
