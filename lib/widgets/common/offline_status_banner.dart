import 'package:flutter/material.dart';

import '../../services/offline_sync_service.dart';

/// Subtle WhatsApp / Instagram-style slim non-blocking status banner shown
/// when offline or while queued offline changes are syncing.
class OfflineStatusBanner extends StatelessWidget {
  const OfflineStatusBanner({
    super.key,
    this.syncService,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
  });

  final OfflineSyncService? syncService;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final service = syncService ?? OfflineSyncService.instance;
    return ValueListenableBuilder<bool>(
      valueListenable: service.isOnline,
      builder: (context, isOnline, _) {
        return ValueListenableBuilder<int>(
          valueListenable: service.pendingCount,
          builder: (context, pending, _) {
            return ValueListenableBuilder<bool>(
              valueListenable: service.isSyncing,
              builder: (context, syncing, _) {
                if (isOnline && pending == 0 && !syncing) {
                  return const SizedBox.shrink();
                }

                final bgColor = !isOnline
                    ? const Color(0xFF1E293B)
                    : (syncing
                        ? const Color(0xFF0F766E)
                        : const Color(0xFF1D4ED8));
                final icon = !isOnline
                    ? Icons.cloud_off_rounded
                    : (syncing
                        ? Icons.sync_rounded
                        : Icons.schedule_rounded);
                final text = !isOnline
                    ? (pending > 0
                        ? 'Offline — showing saved data. $pending change${pending == 1 ? '' : 's'} queued.'
                        : 'Offline — showing saved data. Changes will sync automatically.')
                    : (syncing
                        ? 'Syncing saved changes...'
                        : '$pending change${pending == 1 ? '' : 's'} waiting to sync');

                return Material(
                  color: bgColor,
                  child: SafeArea(
                    bottom: false,
                    top: false,
                    child: InkWell(
                      onTap: !isOnline
                          ? null
                          : () => service.checkConnectivityAndSync(),
                      child: Padding(
                        padding: padding,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(icon, size: 15, color: Colors.white),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                text,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            if (!isOnline && pending > 0) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.2),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  '$pending',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

/// Compact inline clock badge rendered on unsynced offline rows (doses,
/// reminders, drafts, or queued chat messages).
class PendingSyncBadge extends StatelessWidget {
  const PendingSyncBadge({
    super.key,
    this.label = 'Waiting to sync',
    this.compact = false,
  });

  final String label;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 8,
        vertical: compact ? 2 : 3,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF3C7),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFF59E0B), width: 0.6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.schedule_rounded,
            size: 12,
            color: Color(0xFFB45309),
          ),
          if (!compact) ...[
            const SizedBox(width: 4),
            Text(
              label,
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: Color(0xFF92400E),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
