import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:careflow/core/theme/color_tokens.dart';
import 'package:careflow/repositories/appointment_repository.dart';
import 'package:careflow/repositories/patient_repository.dart';
import 'package:careflow/services/realtime_service.dart';
import 'package:careflow/widgets/common/careflow_brand_title.dart';
import 'package:careflow/widgets/common/notification_bell_button.dart';
import 'package:careflow/widgets/doctor/live_availability_status_card.dart';
import '../patients/doctor_patient_action_helper.dart';
import '../patients/patient_list_screen.dart';
import '../profile/doctor_profile_screen.dart';

class DoctorDashboard extends StatefulWidget {
  final int initialIndex;

  const DoctorDashboard({super.key, this.initialIndex = 0});

  @override
  State<DoctorDashboard> createState() => _DoctorDashboardState();
}

class _DoctorDashboardState extends State<DoctorDashboard> {
  late int _selectedIndex;

  @override
  void initState() {
    super.initState();
    _selectedIndex = widget.initialIndex.clamp(0, 2);
  }

  void _onTabSelected(int index) {
    setState(() => _selectedIndex = index.clamp(0, 2));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _selectedIndex,
        children: [
          DoctorHomeTab(onTabSelected: _onTabSelected),
          const PatientListScreen(),
          const DoctorProfileScreen(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: _onTabSelected,
        backgroundColor: Colors.white,
        indicatorColor: ColorTokens.lightBlue,
        elevation: 3,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded, color: ColorTokens.primaryBlue),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.people_outline_rounded),
            selectedIcon: Icon(Icons.people_rounded, color: ColorTokens.primaryBlue),
            label: 'Patients',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline_rounded),
            selectedIcon: Icon(Icons.person_rounded, color: ColorTokens.primaryBlue),
            label: 'Profile',
          ),
        ],
      ),
    );
  }
}

/// Clean Doctor Home Tab:
/// - Header greeting (`"Hello, Dr. <Name>"`) + Notifications & Profile icons
/// - No Medicine Intelligence, Today's Highlights, Amount Gained, or Quick Actions clutter
/// - Today's Summary Cards (Today's Appointments, Completed, Follow-ups)
/// - Live Booked Appointments List (tapping opens Clinical Sheet with "Treat Now")
class DoctorHomeTab extends StatefulWidget {
  final ValueChanged<int> onTabSelected;
  final bool? initialLoadingForTesting;
  final String? initialDoctorNameForTesting;
  final Map<String, int>? initialCountsForTesting;
  final List<Map<String, dynamic>>? initialAppointmentsForTesting;

  const DoctorHomeTab({
    super.key,
    required this.onTabSelected,
    this.initialLoadingForTesting,
    this.initialDoctorNameForTesting,
    this.initialCountsForTesting,
    this.initialAppointmentsForTesting,
  });

  @override
  State<DoctorHomeTab> createState() => _DoctorHomeTabState();
}

class _DoctorHomeTabState extends State<DoctorHomeTab> {
  final AppointmentRepository _apptRepo = AppointmentRepository();
  final RealtimeService _realtimeService = RealtimeService();

  late bool _loading;
  late String _doctorName;
  String _specialization = '';
  String _qualification = '';
  String _affiliatedClinics = '';
  int _todayAppointmentsCount = 0;
  int _completedCount = 0;
  int _followupsCount = 0;
  List<Map<String, dynamic>> _appointments = [];

  StreamSubscription? _apptSub;

  @override
  void initState() {
    super.initState();
    _loading = widget.initialLoadingForTesting ?? true;
    _doctorName = _formatGreetingName(widget.initialDoctorNameForTesting ?? '');
    if (widget.initialCountsForTesting != null) {
      _todayAppointmentsCount =
          widget.initialCountsForTesting!['todayAppointments'] ?? 0;
      _completedCount = widget.initialCountsForTesting!['completed'] ?? 0;
      _followupsCount = widget.initialCountsForTesting!['followups'] ?? 0;
    }
    if (widget.initialAppointmentsForTesting != null) {
      _appointments = List<Map<String, dynamic>>.from(
        widget.initialAppointmentsForTesting!,
      );
    }
    if (widget.initialLoadingForTesting != false) {
      _loadDoctorData();
    }
  }

  @override
  void dispose() {
    _apptSub?.cancel();
    super.dispose();
  }

  static String _formatGreetingName(String raw) {
    final cleaned = raw.trim();
    if (cleaned.isEmpty) return 'Doctor';
    final noPrefix = cleaned.replaceFirst(
      RegExp(r'^dr\.?\s*', caseSensitive: false),
      '',
    );
    return noPrefix.isEmpty ? 'Doctor' : 'Dr. $noPrefix';
  }

  Future<void> _loadDoctorData() async {
    if (mounted) setState(() => _loading = true);

    try {
      final client = Supabase.instance.client;
      final user = client.auth.currentUser;
      if (user == null) {
        if (mounted) setState(() => _loading = false);
        return;
      }

      _subscribeRealtime(user.id);

      try {
        final profile = await client
            .from('profiles')
            .select('full_name, qualification')
            .eq('id', user.id)
            .maybeSingle();
        if (profile != null && profile['full_name'] != null) {
          _doctorName =
              _formatGreetingName(profile['full_name'].toString());
          _qualification = (profile['qualification'] ?? '').toString().trim();
        } else {
          final meta = user.userMetadata ?? {};
          final metaName = meta['full_name'] ?? meta['name'];
          if (metaName is String && metaName.trim().isNotEmpty) {
            _doctorName = _formatGreetingName(metaName);
          }
        }
      } catch (_) {}

      try {
        final docRow = await client
            .from('doctors')
            .select('specialization, qualification')
            .eq('id', user.id)
            .maybeSingle();
        if (docRow != null) {
          _specialization =
              (docRow['specialization'] ?? '').toString().trim();
          final q = (docRow['qualification'] ?? '').toString().trim();
          if (q.isNotEmpty) _qualification = q;
        }
      } catch (_) {}

      try {
        final assocRows = await client
            .from('clinic_doctors')
            .select('clinic_id')
            .eq('doctor_id', user.id)
            .eq('active', true);
        final clinicIds = (assocRows as List)
            .map((e) => e['clinic_id']?.toString() ?? '')
            .where((id) => id.isNotEmpty)
            .toSet()
            .toList();
        if (clinicIds.isNotEmpty) {
          final clinics = await client
              .from('clinics')
              .select('name, city')
              .inFilter('id', clinicIds);
          final names = (clinics as List)
              .map((c) {
                final n = (c['name'] ?? '').toString().trim();
                final city = (c['city'] ?? '').toString().trim();
                return city.isNotEmpty ? '$n ($city)' : n;
              })
              .where((s) => s.isNotEmpty)
              .toList();
          _affiliatedClinics = names.join(' • ');
        }
      } catch (_) {}

      final now = DateTime.now();
      final todayStr =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

      final loadedAppts = await _apptRepo
          .list(doctorId: user.id)
          .catchError((_) => <Map<String, dynamic>>[]);

      var todayCount = 0;
      var doneCount = 0;
      for (final a in loadedAppts) {
        final st = (a['status'] ?? '').toString().toLowerCase();
        final date = (a['appointment_date'] ?? '').toString();
        if (date == todayStr && st != 'cancelled' && st != 'rejected') {
          todayCount++;
        }
        if (st == 'completed' || st == 'visited') {
          doneCount++;
        }
      }

      var followupsCount = 0;
      try {
        final fRows = await client
            .from('careflow_followups')
            .select('id')
            .eq('doctor_id', user.id);
        followupsCount = (fRows as List).length;
      } catch (_) {}

      loadedAppts.sort((a, b) {
        final stA = (a['status'] ?? '').toString().toLowerCase();
        final stB = (b['status'] ?? '').toString().toLowerCase();
        final rankA = _apptSortRank(stA, (a['appointment_date'] ?? '').toString(), todayStr);
        final rankB = _apptSortRank(stB, (b['appointment_date'] ?? '').toString(), todayStr);
        if (rankA != rankB) return rankA.compareTo(rankB);
        return (a['appointment_date'] ?? '')
            .toString()
            .compareTo((b['appointment_date'] ?? '').toString());
      });

      if (mounted) {
        setState(() {
          _appointments = loadedAppts;
          _todayAppointmentsCount = todayCount;
          _completedCount = doneCount;
          _followupsCount = followupsCount;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _subscribeRealtime(String doctorId) {
    try {
      _apptSub ??=
          _realtimeService.watchDoctorAppointments(doctorId).listen((_) {
        if (mounted) _loadDoctorData();
      });
    } catch (_) {}
  }

  int _apptSortRank(String status, String dateStr, String todayStr) {
    if (status == 'in_consultation' || status == 'checked_in' || status == 'waiting') {
      return 0;
    }
    if (dateStr == todayStr && status != 'completed' && status != 'cancelled') {
      return 1;
    }
    if (status == 'confirmed' || status == 'scheduled') return 2;
    if (status == 'completed' || status == 'visited') return 3;
    return 4;
  }

  @override
  Widget build(BuildContext context) {
    final activeAppointments = _appointments
        .where((a) => PatientRepository.isActiveAppointmentStatus(a['status']))
        .toList();

    return Scaffold(
      backgroundColor: ColorTokens.background,
      appBar: AppBar(
        title: const CareFlowBrandTitle(),
        actions: [
          NotificationBellButton(
            key: const Key('doctor_home_notifications_btn'),
            onPressed: () =>
                Navigator.pushNamed(context, '/doctor/notifications'),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: IconButton(
              key: const Key('doctor_home_profile_btn'),
              tooltip: 'Profile',
              onPressed: () => widget.onTabSelected(2),
              icon: const CircleAvatar(
                radius: 15,
                backgroundColor: ColorTokens.lightBlue,
                child: Icon(
                  Icons.person_outline_rounded,
                  size: 19,
                  color: ColorTokens.primaryBlue,
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920),
            child: RefreshIndicator(
              onRefresh: _loadDoctorData,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                children: [
                  // Personal Doctor Greeting Header
                  Text(
                    'Hello, $_doctorName',
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      color: ColorTokens.navy,
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (_specialization.isNotEmpty ||
                      _qualification.isNotEmpty ||
                      _affiliatedClinics.isNotEmpty) ...[
                    if (_specialization.isNotEmpty || _qualification.isNotEmpty)
                      Text(
                        [
                          if (_specialization.isNotEmpty) _specialization,
                          if (_qualification.isNotEmpty) _qualification,
                        ].join(' • '),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: ColorTokens.primaryBlue,
                        ),
                      ),
                    if (_affiliatedClinics.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        _affiliatedClinics,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: ColorTokens.textSecondary,
                        ),
                      ),
                    ],
                  ] else
                    const Text(
                      'Ready for today\'s consultations.',
                      style: TextStyle(
                        fontSize: 13,
                        color: ColorTokens.textSecondary,
                      ),
                    ),
                  const SizedBox(height: 12),
                  const LiveAvailabilityStatusCard(isDoctor: true),
                  const SizedBox(height: 14),

                  // Today's Summary Cards (Appointments, Completed, Follow-ups)
                  Row(
                    children: [
                      _SummaryMetricCard(
                        value: '$_todayAppointmentsCount',
                        label: "Today's Appointments",
                        color: ColorTokens.primaryBlue,
                        bgTint: ColorTokens.lightBlue,
                        onTap: () =>
                            Navigator.pushNamed(context, '/doctor/appointments'),
                      ),
                      const SizedBox(width: 8),
                      _SummaryMetricCard(
                        value: '$_completedCount',
                        label: 'Completed',
                        color: ColorTokens.careGreen,
                        bgTint: ColorTokens.lightGreen,
                        onTap: () => widget.onTabSelected(1),
                      ),
                      const SizedBox(width: 8),
                      _SummaryMetricCard(
                        value: '$_followupsCount',
                        label: 'Follow-ups',
                        color: ColorTokens.warning,
                        bgTint: ColorTokens.lightWarning,
                        onTap: () =>
                            Navigator.pushNamed(context, '/doctor/followups'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),

                  // Booked Appointments List Header
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Appointments',
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          color: ColorTokens.darkNavy,
                        ),
                      ),
                      TextButton(
                        onPressed: () =>
                            Navigator.pushNamed(context, '/doctor/appointments'),
                        child: const Text('See All'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  if (_loading)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 36),
                        child: CircularProgressIndicator(),
                      ),
                    )
                  else if (activeAppointments.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: ColorTokens.border),
                      ),
                      child: Column(
                        children: [
                          const Icon(
                            Icons.calendar_today_outlined,
                            size: 42,
                            color: ColorTokens.muted,
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'No Booked Appointments Yet',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: ColorTokens.darkNavy,
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Patient bookings will appear here immediately with symptoms and Treat Now actions.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: ColorTokens.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: () => widget.onTabSelected(1),
                            icon: const Icon(Icons.people_outline_rounded, size: 18),
                            label: const Text('Go to Patients Tab'),
                          ),
                        ],
                      ),
                    )
                  else
                    ...activeAppointments.map((a) {
                      final pid = (a['patient_id'] ?? a['id'] ?? '').toString();
                      final patientName = (a['patient_name'] ??
                              a['patient']?['full_name'] ??
                              'Patient')
                          .toString();
                      final dateStr =
                          (a['appointment_date'] ?? a['date'] ?? '').toString();
                      final timeStr =
                          (a['appointment_time'] ?? a['time'] ?? '').toString();
                      final clinicName = (a['clinic_name'] ?? '').toString();
                      final reason = (a['reason'] ??
                              a['chief_complaint'] ??
                              a['symptoms'] ??
                              '')
                          .toString()
                          .trim();
                      final status =
                          (a['status'] ?? 'confirmed').toString().toLowerCase();
                      final badge = _homeStatusStyle(status);

                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        elevation: 0,
                        color: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: const BorderSide(color: ColorTokens.border),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => showDoctorPatientClinicalSheet(
                            context: context,
                            patientOrAppt: a,
                            onUpdated: _loadDoctorData,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    CircleAvatar(
                                      radius: 20,
                                      backgroundColor: ColorTokens.lightBlue,
                                      child: Text(
                                        patientName.isNotEmpty
                                            ? patientName[0].toUpperCase()
                                            : 'P',
                                        style: const TextStyle(
                                          color: ColorTokens.primaryBlue,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            patientName,
                                            style: const TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w800,
                                              color: ColorTokens.darkNavy,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            [
                                              if (dateStr.isNotEmpty) dateStr,
                                              if (timeStr.isNotEmpty) timeStr,
                                              if (clinicName.isNotEmpty)
                                                clinicName,
                                            ].join(' • '),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: ColorTokens.textSecondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: badge.bg,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        badge.label,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: badge.color,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          color: ColorTokens.background,
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          reason.isNotEmpty
                                              ? 'Symptoms: $reason'
                                              : 'General Consultation',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: ColorTokens.darkNavy,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    ElevatedButton(
                                      key: Key('home_treat_btn_$pid'),
                                      onPressed: () =>
                                          showDoctorPatientClinicalSheet(
                                        context: context,
                                        patientOrAppt: a,
                                        onUpdated: _loadDoctorData,
                                      ),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: ColorTokens.primaryBlue,
                                        foregroundColor: Colors.white,
                                        elevation: 0,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 8,
                                        ),
                                        minimumSize: const Size(0, 34),
                                        shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(10),
                                        ),
                                      ),
                                      child: const Text(
                                        'Treat Now',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SummaryMetricCard extends StatelessWidget {
  final String value;
  final String label;
  final Color color;
  final Color bgTint;
  final VoidCallback onTap;

  const _SummaryMetricCard({
    required this.value,
    required this.label,
    required this.color,
    required this.bgTint,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: ColorTokens.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: bgTint,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    value,
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w900,
                      color: color,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: ColorTokens.textSecondary,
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

({String label, Color color, Color bg}) _homeStatusStyle(String status) {
  if (status == 'completed' || status == 'visited') {
    return (
      label: 'Completed',
      color: ColorTokens.careGreen,
      bg: ColorTokens.lightGreen,
    );
  }
  if (status == 'in_consultation' || status == 'called') {
    return (
      label: 'In Consultation',
      color: ColorTokens.primaryBlue,
      bg: ColorTokens.lightBlue,
    );
  }
  if (status == 'checked_in' || status == 'waiting') {
    return (
      label: 'Checked In',
      color: ColorTokens.warning,
      bg: ColorTokens.lightWarning,
    );
  }
  return (
    label: 'Confirmed',
    color: ColorTokens.primaryBlue,
    bg: ColorTokens.lightBlue,
  );
}
