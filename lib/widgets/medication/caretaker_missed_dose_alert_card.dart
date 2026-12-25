import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/utils/phone_utils.dart';

typedef CallLauncher = Future<bool> Function(Uri telUri);

/// Launches the phone's pre-filled dialer (`ACTION_DIAL` — no restricted
/// `CALL_PHONE` permission required).
Future<bool> launchCaretakerPhoneCall({
  BuildContext? context,
  required String phone,
  CallLauncher? onLaunchForTesting,
}) async {
  final cleaned = PhoneUtils.sanitizeForDialer(phone);
  if (cleaned.isEmpty) {
    if (context != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No phone number saved for this patient yet.'),
        ),
      );
    }
    return false;
  }

  final uri = Uri(scheme: 'tel', path: cleaned);
  bool launched = false;
  try {
    if (onLaunchForTesting != null) {
      launched = await onLaunchForTesting(uri);
    } else {
      launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  } catch (_) {
    launched = false;
  }

  if (!launched && context != null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Could not open dialer automatically. Please call ${PhoneUtils.formatPhoneDisplay(cleaned)}.',
        ),
      ),
    );
  }
  return launched;
}

/// High-contrast Caretaker Missed-Dose Alert card displayed both inside the
/// caretaker's Bell Inbox and as a bottom sheet when tapping a push alert.
///
/// Privacy-first: never shows medicine names, dosages, or diagnoses.
class CaretakerMissedDoseAlertCard extends StatelessWidget {
  final String patientName;
  final String patientPhone;
  final String scheduledTimeLabel;
  final String relationshipMessage;
  final bool isUnread;
  final String? timeAgoLabel;
  final VoidCallback? onOpenCareFlow;
  final CallLauncher? onCallForTesting;
  final VoidCallback? onMarkRead;
  final Key? callButtonKey;
  final Key? openButtonKey;

  const CaretakerMissedDoseAlertCard({
    super.key,
    required this.patientName,
    required this.patientPhone,
    required this.scheduledTimeLabel,
    required this.relationshipMessage,
    this.isUnread = false,
    this.timeAgoLabel,
    this.onOpenCareFlow,
    this.onCallForTesting,
    this.onMarkRead,
    this.callButtonKey,
    this.openButtonKey,
  });

  @override
  Widget build(BuildContext context) {
    final firstName = PhoneUtils.extractFirstName(
      patientName,
      fallback: 'Patient',
    );
    final displayPhone = PhoneUtils.formatPhoneDisplay(patientPhone);
    final hasPhone = PhoneUtils.sanitizeForDialer(patientPhone).isNotEmpty;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFFDC2626),
          width: isUnread ? 2 : 1.4,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFDC2626).withValues(alpha: 0.09),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEE2E2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.notification_important_rounded,
                    color: Color(0xFFDC2626),
                    size: 22,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Missed Dose Alert',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF991B1B),
                        ),
                      ),
                      if (scheduledTimeLabel.trim().isNotEmpty)
                        Text(
                          'Scheduled IST: ${scheduledTimeLabel.trim()}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF475569),
                          ),
                        ),
                    ],
                  ),
                ),
                if (timeAgoLabel != null && timeAgoLabel!.isNotEmpty)
                  Text(
                    timeAgoLabel!,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF64748B),
                    ),
                  ),
                if (isUnread) ...[
                  const SizedBox(width: 6),
                  Container(
                    width: 9,
                    height: 9,
                    decoration: const BoxDecoration(
                      color: Color(0xFFDC2626),
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),
            Text(
              relationshipMessage.trim().isNotEmpty
                  ? relationshipMessage.trim()
                  : '$firstName missed a daily dose ($scheduledTimeLabel).',
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: Color(0xFF0F172A),
                height: 1.35,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: hasPhone
                    ? const Color(0xFFF0FDF4)
                    : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: hasPhone
                      ? const Color(0xFF86EFAC)
                      : const Color(0xFFCBD5E1),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.phone_in_talk_rounded,
                    size: 24,
                    color: hasPhone
                        ? const Color(0xFF15803D)
                        : const Color(0xFF64748B),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "$firstName's Phone Number",
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF475569),
                          ),
                        ),
                        const SizedBox(height: 2),
                        SelectableText(
                          hasPhone ? displayPhone : 'Not added yet',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.4,
                            color: hasPhone
                                ? const Color(0xFF14532D)
                                : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                SizedBox(
                  height: 48,
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    key: callButtonKey ?? const Key('caretaker_call_patient_btn'),
                    onPressed: hasPhone
                        ? () {
                            onMarkRead?.call();
                            launchCaretakerPhoneCall(
                              context: context,
                              phone: patientPhone,
                              onLaunchForTesting: onCallForTesting,
                            );
                          }
                        : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF15803D),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0xFFCBD5E1),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      elevation: 0,
                    ),
                    icon: const Icon(Icons.call_rounded, size: 22),
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Call $firstName',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                ),
                if (onOpenCareFlow != null)
                  SizedBox(
                    height: 46,
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: openButtonKey ?? const Key('caretaker_open_careflow_btn'),
                      onPressed: () {
                        onMarkRead?.call();
                        onOpenCareFlow?.call();
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF1D4ED8),
                        side: const BorderSide(
                          color: Color(0xFF93C5FD),
                          width: 1.4,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(Icons.open_in_new_rounded, size: 18),
                      label: const Text(
                        'Open CareFlow',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'Privacy-first alert: medicine names and diagnoses are hidden.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11,
                color: Color(0xFF64748B),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Presents the high-contrast Caretaker Missed-Dose Alert sheet cleanly over
/// the active navigator screen.
Future<void> showCaretakerMissedDoseAlertSheet(
  BuildContext context, {
  required String patientName,
  required String patientPhone,
  required String scheduledTimeLabel,
  required String relationshipMessage,
  CallLauncher? onCallForTesting,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetCtx) => SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          16 + MediaQuery.of(sheetCtx).viewInsets.bottom,
        ),
        child: SingleChildScrollView(
          child: CaretakerMissedDoseAlertCard(
            patientName: patientName,
            patientPhone: patientPhone,
            scheduledTimeLabel: scheduledTimeLabel,
            relationshipMessage: relationshipMessage,
            onCallForTesting: onCallForTesting,
            onOpenCareFlow: () => Navigator.of(sheetCtx).pop(),
          ),
        ),
      ),
    ),
  );
}
