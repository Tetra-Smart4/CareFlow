import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/utils/phone_utils.dart';
import '../../../models/careflow_notification.dart';
import '../../../repositories/notifications_repository.dart';
import '../../../services/notification_service.dart';
import '../../../widgets/medication/caretaker_missed_dose_alert_card.dart';

/// Unified CareFlow Notifications Inbox (WhatsApp/Instagram-style Bell inbox).
/// Reused across Patient, Doctor, Clinic, and Admin roles with `Today`/`Earlier`
/// grouping, category filter chips, unread dots, `Mark all read`, and deep-links.
class PatientNotificationsScreen extends StatefulWidget {
  final bool? initialLoadingForTesting;
  final List<Map<String, dynamic>>? initialNotificationsForTesting;
  final String userRole;
  final CallLauncher? onCallForTesting;

  const PatientNotificationsScreen({
    super.key,
    this.initialLoadingForTesting,
    this.initialNotificationsForTesting,
    this.userRole = 'patient',
    this.onCallForTesting,
  });

  @override
  State<PatientNotificationsScreen> createState() =>
      _PatientNotificationsScreenState();
}

class _PatientNotificationsScreenState
    extends State<PatientNotificationsScreen> {
  static const List<String> _filters = [
    'All',
    'Medicines',
    'Visits & Queue',
    'Reports',
    'Updates',
  ];

  final NotificationsRepository _repo = NotificationsRepository();

  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  String _selectedFilter = 'All';
  List<CareFlowNotification> _items = [];

  @override
  void initState() {
    super.initState();
    if (widget.initialNotificationsForTesting != null) {
      _items = widget.initialNotificationsForTesting!
          .map(CareFlowNotification.fromJson)
          .toList();
    }
    if (widget.initialLoadingForTesting == false) {
      _loading = false;
    } else {
      _fetch();
    }
  }

  Future<void> _fetch({bool loadMore = false}) async {
    if (loadMore) {
      if (_loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    } else {
      setState(() => _loading = true);
    }

    try {
      final offset = loadMore ? _items.length : 0;
      final fetched = await _repo.fetchInbox(limit: 40, offset: offset);
      if (mounted) {
        setState(() {
          if (loadMore) {
            _items = [..._items, ...fetched];
          } else {
            _items = fetched;
          }
          _hasMore = fetched.length >= 40;
          _loading = false;
          _loadingMore = false;
        });
      }
      NotificationService.instance.refreshUnreadCount();
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  Future<void> _markAllRead() async {
    setState(() {
      _items = _items
          .map((n) => n.copyWith(isRead: true, readAt: DateTime.now()))
          .toList();
    });
    NotificationService.instance.unreadCountNotifier.value = 0;
    if (widget.initialLoadingForTesting == null) {
      await _repo.markAllRead();
      NotificationService.instance.refreshUnreadCount();
    }
  }

  Future<void> _onTapItem(CareFlowNotification item) async {
    if (!item.isRead) {
      setState(() {
        _items = _items
            .map(
              (n) => n.id == item.id
                  ? n.copyWith(isRead: true, readAt: DateTime.now())
                  : n,
            )
            .toList();
      });
      if (widget.initialLoadingForTesting == null) {
        await _repo.markRead(item.id);
        NotificationService.instance.refreshUnreadCount();
      }
    }

    String resolvedRole = widget.userRole;
    try {
      final uid = Supabase.instance.client.auth.currentUser?.id;
      if (uid != null && widget.userRole == 'patient') {
        final prof = await Supabase.instance.client
            .from('profiles')
            .select('role')
            .eq('id', uid)
            .maybeSingle();
        final dbRole = prof?['role']?.toString().trim().toLowerCase();
        if (dbRole != null && dbRole.isNotEmpty) {
          resolvedRole = dbRole;
        }
      }
    } catch (_) {}

    final route = CareFlowNotification.resolveDeepLinkRoute(
      targetScreen: item.targetScreen,
      type: item.type,
      role: resolvedRole,
    );

    if (!mounted) return;
    if (route == '/patient/notifications' ||
        route == '/doctor/notifications' ||
        route == '/clinic/notifications') {
      return;
    }

    Navigator.pushNamed(
      context,
      route,
      arguments: {
        if (item.targetId != null && item.targetId!.isNotEmpty)
          'target_id': item.targetId,
        if (item.dependentPatientId != null &&
            item.dependentPatientId!.isNotEmpty)
          'dependent_patient_id': item.dependentPatientId,
        ...item.dataPayload,
      },
    );
  }

  ({IconData icon, Color fg, Color bg}) _styleForCategory(String category) {
    switch (category) {
      case 'medicine_reminders':
        return (
          icon: Icons.medication_rounded,
          fg: const Color(0xFF15803D),
          bg: const Color(0xFFDCFCE7),
        );
      case 'appointments_queue':
        return (
          icon: Icons.calendar_month_rounded,
          fg: const Color(0xFF1D4ED8),
          bg: const Color(0xFFDBEAFE),
        );
      case 'reports_records':
        return (
          icon: Icons.description_rounded,
          fg: const Color(0xFF4F46E5),
          bg: const Color(0xFFE0E7FF),
        );
      case 'security_alerts':
        return (
          icon: Icons.shield_rounded,
          fg: const Color(0xFFDC2626),
          bg: const Color(0xFFFEE2E2),
        );
      case 'clinic_updates':
      default:
        return (
          icon: Icons.local_hospital_rounded,
          fg: const Color(0xFFB45309),
          bg: const Color(0xFFFEF3C7),
        );
    }
  }

  Widget _buildFilterChips() {
    return SizedBox(
      height: 46,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        scrollDirection: Axis.horizontal,
        itemCount: _filters.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, idx) {
          final label = _filters[idx];
          final selected = _selectedFilter == label;
          return ChoiceChip(
            key: Key('notif_filter_$label'),
            label: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: selected ? Colors.white : const Color(0xFF334155),
              ),
            ),
            selected: selected,
            selectedColor: AppColors.primaryBlue,
            backgroundColor: Colors.white,
            side: BorderSide(
              color: selected ? AppColors.primaryBlue : AppColors.border,
            ),
            visualDensity: VisualDensity.compact,
            onSelected: (_) => setState(() => _selectedFilter = label),
          );
        },
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w800,
          color: AppColors.textSecondary,
          letterSpacing: 0.3,
        ),
      ),
    );
  }

  bool _isMissedDoseCallAlert(CareFlowNotification item) {
    final actionType =
        (item.dataPayload['action_type'] ?? '').toString().trim().toLowerCase();
    return actionType == NotificationService.actionTypeMissedDoseCall ||
        item.type == 'medicine_emergency';
  }

  Future<void> _markItemRead(CareFlowNotification item) async {
    if (item.isRead) return;
    setState(() {
      _items = _items
          .map(
            (n) => n.id == item.id
                ? n.copyWith(isRead: true, readAt: DateTime.now())
                : n,
          )
          .toList();
    });
    if (widget.initialLoadingForTesting == null) {
      await _repo.markRead(item.id);
      NotificationService.instance.refreshUnreadCount();
    }
  }

  Widget _buildNotificationCard(CareFlowNotification item) {
    final timeAgo = CareFlowNotification.relativeTimeLabel(item.createdAt);

    if (_isMissedDoseCallAlert(item)) {
      final patientName = (item.dataPayload['patient_name'] ??
              item.dataPayload['patient_first_name'] ??
              'Family member')
          .toString();
      final patientPhone = (item.dataPayload['patient_phone'] ?? '').toString();
      final scheduledTime =
          (item.dataPayload['scheduled_time'] ?? '').toString();
      final relMessage = (item.dataPayload['relationship_message'] ?? item.body)
          .toString();

      return Padding(
        key: Key('notif_item_${item.id}'),
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () {
            _markItemRead(item);
            showCaretakerMissedDoseAlertSheet(
              context,
              patientName: patientName,
              patientPhone: patientPhone,
              scheduledTimeLabel: scheduledTime,
              relationshipMessage: relMessage,
              onCallForTesting: widget.onCallForTesting,
            );
          },
          child: CaretakerMissedDoseAlertCard(
            patientName: patientName,
            patientPhone: patientPhone,
            scheduledTimeLabel: scheduledTime,
            relationshipMessage: relMessage.isNotEmpty
                ? relMessage
                : PhoneUtils.formatMissedDoseRelationshipCopy(
                    patientName: patientName,
                    scheduledTimeLabel: scheduledTime,
                  ),
            isUnread: !item.isRead,
            timeAgoLabel: timeAgo,
            callButtonKey: Key('notif_call_btn_${item.id}'),
            openButtonKey: Key('notif_open_btn_${item.id}'),
            onCallForTesting: widget.onCallForTesting,
            onMarkRead: () => _markItemRead(item),
            onOpenCareFlow: () {
              _markItemRead(item);
              showCaretakerMissedDoseAlertSheet(
                context,
                patientName: patientName,
                patientPhone: patientPhone,
                scheduledTimeLabel: scheduledTime,
                relationshipMessage: relMessage,
                onCallForTesting: widget.onCallForTesting,
              );
            },
          ),
        ),
      );
    }

    final style = _styleForCategory(item.category);

    return Container(
      key: Key('notif_item_${item.id}'),
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      decoration: BoxDecoration(
        color: item.isRead ? Colors.white : const Color(0xFFF0F9FF),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: item.isRead ? AppColors.border : const Color(0xFFBAE6FD),
        ),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _onTapItem(item),
          child: Padding(
            padding: const EdgeInsets.all(13),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: style.bg,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(style.icon, color: style.fg, size: 21),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: item.isRead
                                    ? FontWeight.w700
                                    : FontWeight.w900,
                                color: const Color(0xFF0F172A),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            timeAgo,
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.textSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        item.body,
                        style: const TextStyle(
                          fontSize: 12.8,
                          color: Color(0xFF334155),
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!item.isRead) ...[
                  const SizedBox(width: 8),
                  Container(
                    key: Key('notif_unread_dot_${item.id}'),
                    width: 9,
                    height: 9,
                    margin: const EdgeInsets.only(top: 5),
                    decoration: const BoxDecoration(
                      color: AppColors.primaryBlue,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered =
        _items.where((n) => n.matchesFilter(_selectedFilter)).toList();
    final todayItems = filtered.where((n) => n.isToday).toList();
    final earlierItems = filtered.where((n) => !n.isToday).toList();
    final hasUnread = _items.any((n) => !n.isRead);

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          if (hasUnread)
            TextButton(
              key: const Key('notif_mark_all_read_btn'),
              onPressed: _markAllRead,
              child: const Text(
                'Mark all read',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          IconButton(
            key: const Key('notif_settings_gear_btn'),
            tooltip: 'Notification Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () =>
                Navigator.pushNamed(context, '/notifications/settings'),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: Column(
              children: [
                Container(
                  color: Colors.white,
                  child: _buildFilterChips(),
                ),
                const Divider(height: 1, color: AppColors.border),
                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : RefreshIndicator(
                          onRefresh: () => _fetch(),
                          child: filtered.isEmpty
                              ? ListView(
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 28,
                                        vertical: 72,
                                      ),
                                      child: Column(
                                        children: [
                                          Container(
                                            width: 64,
                                            height: 64,
                                            decoration: const BoxDecoration(
                                              color: Color(0xFFEFF6FF),
                                              shape: BoxShape.circle,
                                            ),
                                            child: const Icon(
                                              Icons.notifications_none_rounded,
                                              size: 32,
                                              color: AppColors.primaryBlue,
                                            ),
                                          ),
                                          const SizedBox(height: 14),
                                          Text(
                                            _selectedFilter == 'All'
                                                ? 'You\'re all caught up'
                                                : 'No $_selectedFilter alerts yet',
                                            style: const TextStyle(
                                              fontSize: 17,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          const Text(
                                            'Medicine reminders, visit updates, queue turns, and report alerts will show up here.',
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                              fontSize: 13,
                                              color: AppColors.textSecondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                )
                              : ListView(
                                  padding: const EdgeInsets.only(bottom: 24),
                                  children: [
                                    if (todayItems.isNotEmpty) ...[
                                      _buildSectionHeader('Today'),
                                      ...todayItems.map(_buildNotificationCard),
                                    ],
                                    if (earlierItems.isNotEmpty) ...[
                                      _buildSectionHeader('Earlier'),
                                      ...earlierItems
                                          .map(_buildNotificationCard),
                                    ],
                                    if (_hasMore)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 16,
                                          vertical: 8,
                                        ),
                                        child: OutlinedButton(
                                          onPressed: _loadingMore
                                              ? null
                                              : () => _fetch(loadMore: true),
                                          child: _loadingMore
                                              ? const SizedBox(
                                                  width: 18,
                                                  height: 18,
                                                  child:
                                                      CircularProgressIndicator(
                                                    strokeWidth: 2,
                                                  ),
                                                )
                                              : const Text('Load earlier'),
                                        ),
                                      ),
                                  ],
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
