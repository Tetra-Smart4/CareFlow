import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:careflow/core/theme/color_tokens.dart';
import 'package:careflow/repositories/analytics_repository.dart';
import 'package:careflow/repositories/clinic_repository.dart';
import 'package:careflow/services/realtime_service.dart';
import 'package:careflow/widgets/common/careflow_brand_title.dart';
import 'package:careflow/widgets/common/notification_bell_button.dart';
import 'package:careflow/widgets/doctor/live_availability_status_card.dart';
import '../queue/clinic_queue_screen.dart';
import '../queue/qr_checkin_tab_screen.dart';
import '../patients/patient_management_screen.dart';
import '../more/more_menu_screen.dart';

class AdminDashboard extends StatefulWidget {
  const AdminDashboard({super.key});

  @override
  State<AdminDashboard> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends State<AdminDashboard> {
  int _currentIndex = 0;

  void _onTabSelected(int index) {
    setState(() => _currentIndex = index);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: [
          AdminHomeTab(onTabSelected: _onTabSelected),
          ClinicQrCheckInScreen(
            onViewQueue: () => _onTabSelected(2),
          ),
          const ClinicQueueScreen(),
          const PatientManagementScreen(),
          const MoreMenuScreen(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: _onTabSelected,
        backgroundColor: Colors.white,
        indicatorColor: ColorTokens.lightBlue,
        elevation: 3,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home, color: ColorTokens.primaryBlue),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.qr_code_scanner_outlined),
            selectedIcon: Icon(
              Icons.qr_code_scanner_rounded,
              color: ColorTokens.primaryBlue,
            ),
            label: 'QR',
          ),
          NavigationDestination(
            icon: Icon(Icons.people_alt_outlined),
            selectedIcon: Icon(Icons.people_alt, color: ColorTokens.primaryBlue),
            label: 'Queue',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_search_outlined),
            selectedIcon: Icon(
              Icons.person_search,
              color: ColorTokens.primaryBlue,
            ),
            label: 'Patients',
          ),
          NavigationDestination(
            icon: Icon(Icons.grid_view_rounded),
            selectedIcon: Icon(
              Icons.grid_view_rounded,
              color: ColorTokens.primaryBlue,
            ),
            label: 'More',
          ),
        ],
      ),
    );
  }
}

class AdminHomeTab extends StatefulWidget {
  final void Function(int) onTabSelected;
  final bool? initialLoadingForTesting;
  final Map<String, int>? initialStatsForTesting;
  final String? initialClinicNameForTesting;

  const AdminHomeTab({
    super.key,
    required this.onTabSelected,
    this.initialLoadingForTesting,
    this.initialStatsForTesting,
    this.initialClinicNameForTesting,
  });

  @override
  State<AdminHomeTab> createState() => _AdminHomeTabState();
}

class _AdminHomeTabState extends State<AdminHomeTab> {
  final _analyticsRepo = AnalyticsRepository();
  final _clinicRepo = ClinicRepository();
  final _realtimeService = RealtimeService();

  late bool _loading;
  String? _error;
  late String _clinicName;
  String _clinicStatus = 'approved';
  String _clinicMeta = '';
  String? _clinicId;
  late Map<String, int> _stats;
  StreamSubscription? _realtimeSub;

  @override
  void initState() {
    super.initState();
    _loading = widget.initialLoadingForTesting ?? true;
    _clinicName = widget.initialClinicNameForTesting ?? 'CareFlow Clinic';
    _stats = widget.initialStatsForTesting ??
        {
          'todayAppointments': 0,
          'todayScheduled': 0,
          'todayPending': 0,
          'todayCompleted': 0,
          'waitingPatients': 0,
          'completedConsultations': 0,
          'pendingRequests': 0,
        };
    if (widget.initialLoadingForTesting != false) {
      _loadData();
    }
  }

  @override
  void dispose() {
    _realtimeSub?.cancel();
    super.dispose();
  }

  String _greetingText() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning,';
    if (hour < 17) return 'Good afternoon,';
    return 'Good evening,';
  }

  String _formatCurrentDate() {
    final now = DateTime.now();
    const weekdays = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final weekday = weekdays[now.weekday - 1];
    final month = months[now.month - 1];
    return '$weekday, ${now.day} $month ${now.year}';
  }

  Future<void> _loadData() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      SupabaseClient? client;
      try {
        client = Supabase.instance.client;
      } catch (_) {
        if (mounted) setState(() => _loading = false);
        return;
      }

      final user = client.auth.currentUser;
      final clinicId = await _clinicRepo.getCurrentUserClinicId() ?? user?.id;
      _clinicId = clinicId;

      if (user != null) {
        final profile = await client
            .from('profiles')
            .select('clinic_name, full_name')
            .eq('id', user.id)
            .maybeSingle();
        if (profile != null) {
          final pClinicName = (profile['clinic_name'] ?? '').toString().trim();
          final pFullName = (profile['full_name'] ?? '').toString().trim();
          if (pClinicName.isNotEmpty) {
            _clinicName = pClinicName;
          } else if (pFullName.isNotEmpty) {
            _clinicName = pFullName;
          }
        }
      }

      if (clinicId != null) {
        final clinic = await _clinicRepo.getById(clinicId);
        if (clinic != null) {
          final clinicName = clinic['name']?.toString().trim() ?? '';
          if (clinicName.isNotEmpty) {
            _clinicName = clinicName;
          }
          _clinicStatus = clinic['is_approved'] == true
              ? 'approved'
              : (clinic['status'] ?? 'approved')
                  .toString()
                  .trim()
                  .toLowerCase();
          final metaParts = [
            if ((clinic['clinic_type'] ?? '').toString().trim().isNotEmpty)
              clinic['clinic_type'].toString().trim(),
            if ((clinic['city'] ?? '').toString().trim().isNotEmpty)
              clinic['city'].toString().trim(),
          ];
          _clinicMeta = metaParts.join(' • ');
        }

        final stats = await _analyticsRepo.getClinicStats(clinicId);

        if (mounted) {
          setState(() {
            _stats = stats;
            _loading = false;
          });
        }

        _realtimeSub?.cancel();
        _realtimeSub =
            _realtimeService.watchAppointments(clinicId: clinicId).listen((_) {
          _refreshStats();
        });
      } else {
        if (mounted) setState(() => _loading = false);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Unable to refresh dashboard metrics: $e';
        });
      }
    }
  }

  Future<void> _refreshStats() async {
    if (_clinicId == null) return;
    try {
      final stats = await _analyticsRepo.getClinicStats(_clinicId!);
      if (mounted) {
        setState(() => _stats = stats);
      }
    } catch (_) {}
  }

  int get _todayScheduled =>
      _stats['todayScheduled'] ?? _stats['todayAppointments'] ?? 0;

  int get _todayCompleted =>
      _stats['todayCompleted'] ?? _stats['completedConsultations'] ?? 0;

  int get _todayPending {
    if (_stats.containsKey('todayPending')) {
      return _stats['todayPending']!;
    }
    final fallback = _stats['waitingPatients'] ?? _stats['pendingRequests'] ?? 0;
    if (fallback > 0) return fallback;
    return math.max(0, _todayScheduled - _todayCompleted);
  }

  @override
  Widget build(BuildContext context) {
    final scheduled = _todayScheduled;
    final pending = _todayPending;
    final completed = _todayCompleted;

    return Scaffold(
      backgroundColor: ColorTokens.background,
      appBar: AppBar(
        title: const CareFlowBrandTitle(),
        actions: [
          NotificationBellButton(
            onPressed: () =>
                Navigator.pushNamed(context, '/clinic/notifications'),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: RefreshIndicator(
              onRefresh: _loadData,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                children: [
                  // Clinic Greeting Header
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _greetingText(),
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: ColorTokens.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _clinicName,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w900,
                                color: ColorTokens.navy,
                              ),
                            ),
                            if (_clinicMeta.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                _clinicMeta,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: ColorTokens.textSecondary,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                const Icon(
                                  Icons.calendar_today_rounded,
                                  size: 13,
                                  color: ColorTokens.muted,
                                ),
                                const SizedBox(width: 5),
                                Expanded(
                                  child: Text(
                                    _formatCurrentDate(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: ColorTokens.muted,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: _clinicStatus == 'approved'
                              ? ColorTokens.lightGreen
                              : ColorTokens.lightWarning,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _clinicStatus == 'approved'
                                  ? Icons.verified_rounded
                                  : Icons.pending_outlined,
                              size: 14,
                              color: _clinicStatus == 'approved'
                                  ? ColorTokens.careGreen
                                  : ColorTokens.warning,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _clinicStatus == 'approved'
                                  ? 'Verified Clinic'
                                  : _clinicStatus.toUpperCase(),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: _clinicStatus == 'approved'
                                    ? ColorTokens.careGreen
                                    : ColorTokens.warning,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),

                  // TOP CARD: Direct Scan Patient QR & Manual Entry
                  Container(
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF0D47A1), Color(0xFF1976D2)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: [
                        BoxShadow(
                          color: ColorTokens.primaryBlue.withValues(alpha: 0.25),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: const Icon(
                                  Icons.qr_code_scanner_rounded,
                                  color: Colors.white,
                                  size: 30,
                                ),
                              ),
                              const SizedBox(width: 14),
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Patient Check-In',
                                      style: TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w900,
                                        color: Colors.white,
                                      ),
                                    ),
                                    SizedBox(height: 2),
                                    Text(
                                      'Scan patient QR or enter phone, ID, or name directly',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Colors.white70,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                  LiveAvailabilityStatusCard(
                    isDoctor: false,
                    entityId: _clinicId,
                  ),
                  const SizedBox(height: 14),
                          Row(
                            children: [
                              Expanded(
                                flex: 3,
                                child: ElevatedButton.icon(
                                  onPressed: () => launchQrScannerAndCheckIn(
                                    context: context,
                                    clinicId: _clinicId,
                                    onCheckedIn: _refreshStats,
                                    onViewQueue: () => widget.onTabSelected(2),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: Colors.white,
                                    foregroundColor: ColorTokens.primaryBlue,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 12,
                                      horizontal: 10,
                                    ),
                                  ),
                                  icon: const Icon(
                                    Icons.camera_alt_outlined,
                                    size: 18,
                                  ),
                                  label: const FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      'Scan Patient QR',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                flex: 2,
                                child: OutlinedButton(
                                  onPressed: () => showManualCheckInSheet(
                                    context,
                                    clinicId: _clinicId,
                                    onCheckedIn: _refreshStats,
                                    onViewQueue: () => widget.onTabSelected(2),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white,
                                    side: const BorderSide(color: Colors.white60),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 12,
                                      horizontal: 10,
                                    ),
                                  ),
                                  child: const FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      'Manual Entry',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),

                  // TODAY'S OVERVIEW CHART
                  const Text(
                    "Today's Overview",
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: ColorTokens.darkNavy,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (_loading)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 28),
                        child: CircularProgressIndicator(),
                      ),
                    )
                  else if (_error != null)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: ColorTokens.lightWarning,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.info_outline,
                            color: ColorTokens.warning,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _error!,
                              style: const TextStyle(
                                fontSize: 12,
                                color: ColorTokens.darkNavy,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: _loadData,
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                    )
                  else
                    _TodayOverviewChartCard(
                      scheduled: scheduled,
                      pending: pending,
                      completed: completed,
                      onOpenQueue: () => widget.onTabSelected(2),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TodayOverviewChartCard extends StatelessWidget {
  final int scheduled;
  final int pending;
  final int completed;
  final VoidCallback onOpenQueue;

  const _TodayOverviewChartCard({
    required this.scheduled,
    required this.pending,
    required this.completed,
    required this.onOpenQueue,
  });

  @override
  Widget build(BuildContext context) {
    final totalForProgress = math.max(scheduled, pending + completed);
    final completionRate = totalForProgress > 0
        ? (completed / totalForProgress).clamp(0.0, 1.0)
        : 0.0;
    final completionPct = (completionRate * 100).round();
    final maxValue = [scheduled, pending, completed, 1].reduce(math.max);

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: ColorTokens.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Text(
                  'Appointment Progress',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: ColorTokens.darkNavy,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: ColorTokens.lightGreen,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '$completionPct% Completed',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: ColorTokens.careGreen,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Stacked Segmented Progress Bar
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              height: 10,
              child: totalForProgress == 0
                  ? Container(color: ColorTokens.divider)
                  : Row(
                      children: [
                        if (completed > 0)
                          Expanded(
                            flex: completed,
                            child: Container(color: ColorTokens.careGreen),
                          ),
                        if (pending > 0)
                          Expanded(
                            flex: pending,
                            child: Container(color: ColorTokens.warning),
                          ),
                        if (totalForProgress - completed - pending > 0)
                          Expanded(
                            flex: totalForProgress - completed - pending,
                            child: Container(
                              color: ColorTokens.primaryBlue.withValues(alpha: 0.25),
                            ),
                          ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 18),

          // Visual Vertical Bar Graph
          SizedBox(
            height: 136,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _BarColumn(
                  label: "Today's Scheduled",
                  shortLabel: 'Scheduled',
                  value: scheduled,
                  maxValue: maxValue,
                  color: ColorTokens.primaryBlue,
                  bgTint: ColorTokens.lightBlue,
                ),
                const SizedBox(width: 12),
                _BarColumn(
                  label: 'Pending',
                  shortLabel: 'Pending',
                  value: pending,
                  maxValue: maxValue,
                  color: ColorTokens.warning,
                  bgTint: ColorTokens.lightWarning,
                ),
                const SizedBox(width: 12),
                _BarColumn(
                  label: 'Completed',
                  shortLabel: 'Completed',
                  value: completed,
                  maxValue: maxValue,
                  color: ColorTokens.careGreen,
                  bgTint: ColorTokens.lightGreen,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          const Divider(height: 1, color: ColorTokens.border),
          const SizedBox(height: 12),

          // Summary Metric Pills
          Row(
            children: [
              _OverviewCountTile(
                value: '$scheduled',
                label: "Today's Scheduled",
                color: ColorTokens.primaryBlue,
                bgColor: ColorTokens.lightBlue,
                onTap: onOpenQueue,
              ),
              const SizedBox(width: 8),
              _OverviewCountTile(
                value: '$pending',
                label: 'Pending',
                color: ColorTokens.warning,
                bgColor: ColorTokens.lightWarning,
                onTap: onOpenQueue,
              ),
              const SizedBox(width: 8),
              _OverviewCountTile(
                value: '$completed',
                label: 'Completed',
                color: ColorTokens.careGreen,
                bgColor: ColorTokens.lightGreen,
                onTap: onOpenQueue,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BarColumn extends StatelessWidget {
  final String label;
  final String shortLabel;
  final int value;
  final int maxValue;
  final Color color;
  final Color bgTint;

  const _BarColumn({
    required this.label,
    required this.shortLabel,
    required this.value,
    required this.maxValue,
    required this.color,
    required this.bgTint,
  });

  @override
  Widget build(BuildContext context) {
    final fraction = maxValue > 0 ? (value / maxValue).clamp(0.08, 1.0) : 0.08;
    const maxBarHeight = 82.0;
    final barHeight = value == 0 ? 8.0 : math.max(14.0, maxBarHeight * fraction);

    return Expanded(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Text(
            '$value',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w900,
              color: color,
            ),
          ),
          const SizedBox(height: 4),
          Container(
            height: maxBarHeight,
            alignment: Alignment.bottomCenter,
            decoration: BoxDecoration(
              color: bgTint.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(10),
            ),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 350),
              curve: Curves.easeOutCubic,
              width: double.infinity,
              height: barHeight,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            shortLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: ColorTokens.darkNavy,
            ),
          ),
        ],
      ),
    );
  }
}

class _OverviewCountTile extends StatelessWidget {
  final String value;
  final String label;
  final Color color;
  final Color bgColor;
  final VoidCallback onTap;

  const _OverviewCountTile({
    required this.value,
    required this.label,
    required this.color,
    required this.bgColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            color: bgColor.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                value,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: color,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: ColorTokens.darkNavy,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
