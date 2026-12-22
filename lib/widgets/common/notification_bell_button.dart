import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../services/notification_service.dart';

/// Reusable top-bar notification bell showing a live unread count badge
/// capped at `9+`. Safe to render in tests without Supabase initialization.
class NotificationBellButton extends StatelessWidget {
  final VoidCallback onPressed;
  final int? unreadCountOverride;
  final Color? iconColor;
  final double iconSize;
  final bool boxed;
  final String tooltip;

  const NotificationBellButton({
    super.key,
    required this.onPressed,
    this.unreadCountOverride,
    this.iconColor,
    this.iconSize = 23,
    this.boxed = false,
    this.tooltip = 'Notifications',
  });

  static String formatBadgeCount(int count) {
    if (count <= 0) return '';
    return count > 9 ? '9+' : '$count';
  }

  Widget _buildBellStack(int count) {
    final badgeText = formatBadgeCount(count);
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        Icon(
          count > 0
              ? Icons.notifications_active_outlined
              : Icons.notifications_none_rounded,
          color: iconColor ?? AppColors.textPrimary,
          size: iconSize,
        ),
        if (badgeText.isNotEmpty)
          Positioned(
            right: -6,
            top: -5,
            child: Container(
              key: const Key('notification_bell_badge'),
              constraints: const BoxConstraints(minWidth: 17, minHeight: 17),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(
                color: const Color(0xFFDC2626),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white, width: 1.5),
              ),
              alignment: Alignment.center,
              child: Text(
                badgeText,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 9.5,
                  fontWeight: FontWeight.w900,
                  height: 1.0,
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget content(int count) {
      if (boxed) {
        return Tooltip(
          message: tooltip,
          child: Material(
            color: AppColors.background,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onPressed,
              child: SizedBox(
                width: 42,
                height: 42,
                child: Center(child: _buildBellStack(count)),
              ),
            ),
          ),
        );
      }

      return IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: _buildBellStack(count),
      );
    }

    if (unreadCountOverride != null) {
      return content(unreadCountOverride!);
    }

    return ValueListenableBuilder<int>(
      valueListenable: NotificationService.instance.unreadCountNotifier,
      builder: (_, count, _) => content(count),
    );
  }
}
