import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/color_tokens.dart';
import '../../../repositories/analytics_repository.dart';
import '../../../repositories/clinic_repository.dart';
import '../../../repositories/doctor_repository.dart';
import '../../../repositories/patient_repository.dart';
import '../../../services/auth_service.dart';
import '../../../services/nextgen_preventive_service.dart';
import '../../../widgets/common/careflow_brand_title.dart';
import '../../../widgets/common/notification_bell_button.dart';
import '../../../widgets/nextgen_preventive_widgets.dart';

class PlatformAdminDashboard extends StatefulWidget {
  final bool? skipInitialLoadForTesting;
  final String logoutRoute;
  final List<Map<String, dynamic>>? initialPendingClinicsForTesting;
  final List<Map<String, dynamic>>? initialNotificationsForTesting;

  const PlatformAdminDashboard({
    super.key,
    this.skipInitialLoadForTesting,
    this.logoutRoute = '/auth/roles',
    this.initialPendingClinicsForTesting,
    this.initialNotificationsForTesting,
  });

  @override
  State<PlatformAdminDashboard> createState() => _PlatformAdminDashboardState();
}

class _PlatformAdminDashboardState extends State<PlatformAdminDashboard>
    with SingleTickerProviderStateMixin {
  final AnalyticsRepository _analyticsRepo = AnalyticsRepository();
  final ClinicRepository _clinicRepo = ClinicRepository();
  final DoctorRepository _doctorRepo = DoctorRepository();
  final PatientRepository _patientRepo = PatientRepository();
  final NextGenPreventiveService _nextGenService = NextGenPreventiveService();

  late TabController _tabController;

  bool _isLoading = true;
  bool _actionInProgress = false;
  ClinicImpactMetrics _impactMetrics = const ClinicImpactMetrics(
    totalQrCheckIns: 0,
    receptionMinutesSaved: 0,
    medicationAdherencePercent: 0,
    earlyRiskAlertsFlagged: 0,
    waitlistSlotsRefilled: 0,
  );
  Map<String, int> _stats = {
    'pendingApprovals': 0,
    'pendingClinics': 0,
    'pendingDoctors': 0,
    'approvedClinics': 0,
    'approvedDoctors': 0,
    'totalClinics': 0,
    'totalDoctors': 0,
    'totalPatients': 0,
  };

  List<Map<String, dynamic>> _allClinics = [];
  List<Map<String, dynamic>> _pendingClinics = [];
  List<Map<String, dynamic>> _doctors = [];
  List<Map<String, dynamic>> _pendingDoctors = [];
  List<Map<String, dynamic>> _patients = [];
  List<Map<String, dynamic>> _notifications = [];

  String _searchQuery = '';

  SupabaseClient get _client => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 5, vsync: this);
    if (widget.initialPendingClinicsForTesting != null) {
      _pendingClinics = List<Map<String, dynamic>>.from(
        widget.initialPendingClinicsForTesting!,
      );
      _stats = {
        ..._stats,
        'pendingClinics': _pendingClinics.length,
        'pendingApprovals': _pendingClinics.length,
      };
    }
    if (widget.initialNotificationsForTesting != null) {
      _notifications = List<Map<String, dynamic>>.from(
        widget.initialNotificationsForTesting!,
      );
    }
    if (widget.skipInitialLoadForTesting == true) {
      _isLoading = false;
    } else {
      _loadAllData();
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadAllData() async {
    setState(() => _isLoading = true);
    try {
      final results = await Future.wait([
        _analyticsRepo.getAdminPlatformStats(),
        _clinicRepo.listAll(),
        _clinicRepo.getPendingClinics(),
        _doctorRepo.list(),
        _patientRepo.list(),
        _clinicRepo.getPendingClinicNotifications(),
        _nextGenService.loadClinicImpactMetrics(),
      ]);

      final stats = results[0] as Map<String, int>;
      final allClinics = results[1] as List<Map<String, dynamic>>;
      final pendingClinics = results[2] as List<Map<String, dynamic>>;
      final doctors = results[3] as List<Map<String, dynamic>>;
      final patients = results[4] as List<Map<String, dynamic>>;
      final notifications = results[5] as List<Map<String, dynamic>>;
      final impact = results[6] as ClinicImpactMetrics;

      final pendingDoctors = doctors.where((d) {
        final s = (d['approval_status'] ?? d['link_status'] ?? d['status'] ?? '')
            .toString()
            .toLowerCase();
        return s == 'pending' || s == 'pending_admin' || s == 'invited';
      }).toList();

      final pendingTotalCount = pendingClinics.length + pendingDoctors.length;
      final mergedStats = <String, int>{
        ...stats,
        'pendingClinics': pendingClinics.length,
        'pendingDoctors': pendingDoctors.length,
        'pendingApprovals': pendingTotalCount > (stats['pendingApprovals'] ?? 0)
            ? pendingTotalCount
            : (stats['pendingApprovals'] ?? pendingTotalCount),
      };

      if (mounted) {
        setState(() {
          _stats = mergedStats;
          _allClinics = allClinics;
          _pendingClinics = pendingClinics;
          _doctors = doctors;
          _pendingDoctors = pendingDoctors;
          _patients = patients;
          _notifications = notifications;
          _impactMetrics = impact;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _approveClinicRequest(String id, String name) async {
    if (_actionInProgress) return;
    setState(() => _actionInProgress = true);
    try {
      var doneViaEdge = false;
      try {
        final res = await _client.functions.invoke(
          'admin-manage-user',
          body: {'action': 'approve_clinic', 'target_id': id},
        );
        final data = res.data;
        if (data is Map && data['error'] == null) {
          doneViaEdge = true;
        }
      } catch (_) {}

      if (!doneViaEdge) {
        await _clinicRepo.approveClinic(id);
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: ColorTokens.careGreen,
            content: Text('Clinic "$name" accepted and approved.'),
          ),
        );
      }
      await _loadAllData();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: ColorTokens.error,
            content: Text('Failed to accept clinic: $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _actionInProgress = false);
    }
  }

  Future<void> _rejectClinicRequest(String id, String name) async {
    final reasonCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Reject Clinic "$name"'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Provide an administrative reason (optional):'),
            const SizedBox(height: 10),
            TextField(
              controller: reasonCtrl,
              decoration: const InputDecoration(
                hintText: 'Reason for rejection',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: ColorTokens.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reject'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    final reason = reasonCtrl.text.trim();

    if (_actionInProgress) return;
    setState(() => _actionInProgress = true);
    try {
      var doneViaEdge = false;
      try {
        final res = await _client.functions.invoke(
          'admin-manage-user',
          body: {
            'action': 'reject_clinic',
            'target_id': id,
            if (reason.isNotEmpty) 'reason': reason,
          },
        );
        final data = res.data;
        if (data is Map && data['error'] == null) {
          doneViaEdge = true;
        }
      } catch (_) {}

      if (!doneViaEdge) {
        await _clinicRepo.rejectClinic(
          id,
          reason: reason.isNotEmpty ? reason : null,
        );
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: ColorTokens.careGreen,
            content: Text('Clinic "$name" rejected.'),
          ),
        );
      }
      await _loadAllData();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: ColorTokens.error,
            content: Text('Failed to reject clinic: $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _actionInProgress = false);
    }
  }

  Future<void> _invokeAdminAction(
    Map<String, dynamic> body, {
    required String successMessage,
  }) async {
    if (_actionInProgress) return;
    setState(() => _actionInProgress = true);
    try {
      final res = await _client.functions.invoke(
        'admin-manage-user',
        body: body,
      );
      final data = res.data;
      if (data is Map && data['error'] != null) {
        throw Exception(data['error'].toString());
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: ColorTokens.careGreen,
            content: Text(successMessage),
          ),
        );
      }
      await _loadAllData();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: ColorTokens.error,
            content: Text('Action failed: $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _actionInProgress = false);
    }
  }

  Future<void> _promptReasonAndRun({
    required String title,
    required String hint,
    required String confirmLabel,
    required String action,
    required String targetId,
    String? clinicId,
    required String successMessage,
  }) async {
    final reasonCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Provide an administrative reason (optional):'),
            const SizedBox(height: 10),
            TextField(
              controller: reasonCtrl,
              decoration: InputDecoration(
                hintText: hint,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: ColorTokens.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await _invokeAdminAction(
        {
          'action': action,
          'target_id': targetId,
          'clinic_id': ?clinicId,
          if (reasonCtrl.text.trim().isNotEmpty) 'reason': reasonCtrl.text.trim(),
        },
        successMessage: successMessage,
      );
    }
  }

  Future<void> _confirmDeleteAccount({
    required String userId,
    required String displayName,
    required String roleLabel,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete $roleLabel Account?'),
        content: Text(
          'This will permanently delete "$displayName" ($roleLabel), remove associated records and files, and delete their login credentials from Supabase Auth.\n\nThis action cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: ColorTokens.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete Permanently'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await _invokeAdminAction(
        {
          'action': 'delete_user',
          'user_id': userId,
        },
        successMessage: '$roleLabel "$displayName" permanently deleted.',
      );
    }
  }

  Future<void> _openEditDetailsDialog({
    required String userId,
    required String roleLabel,
    required String initialName,
    required String initialPhone,
    required String initialCity,
    String? initialSpecialization,
    String? initialAddress,
  }) async {
    final nameCtrl = TextEditingController(text: initialName);
    final phoneCtrl = TextEditingController(text: initialPhone);
    final cityCtrl = TextEditingController(text: initialCity);
    final specCtrl = TextEditingController(text: initialSpecialization ?? '');
    final addrCtrl = TextEditingController(text: initialAddress ?? '');

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Edit $roleLabel Details'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: InputDecoration(
                  labelText: roleLabel == 'Clinic' ? 'Clinic Name' : 'Full Name',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: phoneCtrl,
                decoration: const InputDecoration(
                  labelText: 'Phone Number',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: cityCtrl,
                decoration: const InputDecoration(
                  labelText: 'City',
                  border: OutlineInputBorder(),
                ),
              ),
              if (roleLabel == 'Doctor') ...[
                const SizedBox(height: 10),
                TextField(
                  controller: specCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Specialization',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
              if (roleLabel == 'Clinic') ...[
                const SizedBox(height: 10),
                TextField(
                  controller: addrCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Address',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save Changes'),
          ),
        ],
      ),
    );

    if (saved == true) {
      await _invokeAdminAction(
        {
          'action': 'update_user_details',
          'user_id': userId,
          'updates': {
            if (nameCtrl.text.trim().isNotEmpty) 'full_name': nameCtrl.text.trim(),
            if (roleLabel == 'Clinic' && nameCtrl.text.trim().isNotEmpty)
              'clinic_name': nameCtrl.text.trim(),
            'phone': phoneCtrl.text.trim(),
            'city': cityCtrl.text.trim(),
            if (roleLabel == 'Doctor' && specCtrl.text.trim().isNotEmpty)
              'specialization': specCtrl.text.trim(),
            if (roleLabel == 'Clinic') 'address': addrCtrl.text.trim(),
          },
        },
        successMessage: '$roleLabel details updated.',
      );
    }
  }

  Future<void> _logout() async {
    await AuthService().signOut();
    if (mounted) {
      Navigator.pushNamedAndRemoveUntil(
        context,
        widget.logoutRoute,
        (route) => false,
      );
    }
  }

  Color _statusColor(String status) {
    final s = status.toLowerCase();
    if (s == 'approved' || s == 'active') return ColorTokens.careGreen;
    if (s == 'rejected' || s == 'suspended') return ColorTokens.error;
    return ColorTokens.warning;
  }

  String _statusLabel(String status) {
    final s = status.toLowerCase();
    if (s == 'pending_admin' || s == 'invited') return 'PENDING ADMIN';
    return s.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final pendingTotal = _stats['pendingApprovals'] ??
        (_pendingClinics.length + _pendingDoctors.length);

    return Scaffold(
      backgroundColor: ColorTokens.background,
      appBar: AppBar(
        title: const CareFlowBrandTitle(
          subtitle: 'Platform Control Panel',
        ),
        actions: [
          if (_actionInProgress)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
          NotificationBellButton(
            iconColor: ColorTokens.darkNavy,
            onPressed: () =>
                Navigator.pushNamed(context, '/shared/notifications'),
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: ColorTokens.darkNavy),
            tooltip: 'Refresh',
            onPressed: _loadAllData,
          ),
          IconButton(
            icon: const Icon(Icons.logout, color: ColorTokens.darkNavy),
            tooltip: 'Logout',
            onPressed: _logout,
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          labelColor: ColorTokens.primaryBlue,
          unselectedLabelColor: ColorTokens.textSecondary,
          indicatorColor: ColorTokens.primaryBlue,
          tabs: [
            const Tab(text: 'Overview', icon: Icon(Icons.dashboard_outlined)),
            Tab(
              text: 'Approvals',
              icon: Badge(
                isLabelVisible: pendingTotal > 0,
                label: Text('$pendingTotal'),
                child: const Icon(Icons.fact_check_outlined),
              ),
            ),
            const Tab(text: 'Clinics', icon: Icon(Icons.local_hospital_outlined)),
            const Tab(text: 'Doctors', icon: Icon(Icons.medical_services_outlined)),
            const Tab(text: 'Patients', icon: Icon(Icons.people_outline)),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildOverviewTab(),
                _buildApprovalsTab(),
                _buildClinicsTab(),
                _buildDoctorsTab(),
                _buildPatientsTab(),
              ],
            ),
    );
  }

  Widget _buildPendingClinicNotificationBanner() {
    final unreadNotifs = _notifications
        .where((n) => n['is_read'] != true)
        .toList();
    final pendingCount = _pendingClinics.length;
    if (pendingCount == 0 && unreadNotifs.isEmpty) {
      return const SizedBox.shrink();
    }

    final latestMsg = unreadNotifs.isNotEmpty
        ? (unreadNotifs.first['body'] ??
                unreadNotifs.first['message'] ??
                unreadNotifs.first['title'] ??
                '')
            .toString()
        : '$pendingCount new clinic registration request(s) awaiting approval.';

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ColorTokens.warning.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ColorTokens.warning.withValues(alpha: 0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Badge(
            isLabelVisible: pendingCount > 0 || unreadNotifs.isNotEmpty,
            label: Text('${pendingCount > 0 ? pendingCount : unreadNotifs.length}'),
            child: const Icon(
              Icons.notifications_active_rounded,
              color: ColorTokens.warning,
              size: 24,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Pending Clinic Requests ($pendingCount)',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: ColorTokens.darkNavy,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  latestMsg,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: ColorTokens.darkNavy,
                  ),
                ),
              ],
            ),
          ),
          if (_tabController.index != 1)
            TextButton(
              onPressed: () => _tabController.animateTo(1),
              child: const Text('Review'),
            ),
        ],
      ),
    );
  }

  Widget _buildOverviewTab() {
    final pendingTotal = _stats['pendingApprovals'] ??
        (_pendingClinics.length + _pendingDoctors.length);

    return RefreshIndicator(
      onRefresh: _loadAllData,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildPendingClinicNotificationBanner(),
          ClinicImpactDashboardCard(metrics: _impactMetrics),
          const SizedBox(height: 14),
          const Text(
            'Platform Control Summary',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: ColorTokens.darkNavy,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _buildStatCard(
                  title: 'Pending Approvals',
                  count: pendingTotal,
                  icon: Icons.pending_actions_rounded,
                  color: ColorTokens.warning,
                  onTap: () => _tabController.animateTo(1),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildStatCard(
                  title: 'Approved Clinics',
                  count: _stats['approvedClinics'] ?? 0,
                  icon: Icons.local_hospital_outlined,
                  color: ColorTokens.careGreen,
                  onTap: () => _tabController.animateTo(2),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _buildStatCard(
                  title: 'Approved Doctors',
                  count: _stats['approvedDoctors'] ?? 0,
                  icon: Icons.medical_services_outlined,
                  color: const Color(0xFF6366F1),
                  onTap: () => _tabController.animateTo(3),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildStatCard(
                  title: 'Registered Patients',
                  count: _stats['totalPatients'] ?? 0,
                  icon: Icons.person_outline,
                  color: ColorTokens.primaryBlue,
                  onTap: () => _tabController.animateTo(4),
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Text(
                  'Pending Approvals Preview',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: ColorTokens.darkNavy,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => _tabController.animateTo(1),
                child: const Text('Open Queue'),
              ),
            ],
          ),
          if (_pendingClinics.isEmpty && _pendingDoctors.isEmpty)
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: ColorTokens.border),
              ),
              child: const Padding(
                padding: EdgeInsets.all(24),
                child: Center(
                  child: Column(
                    children: [
                      Icon(Icons.verified_outlined, color: ColorTokens.careGreen, size: 40),
                      SizedBox(height: 8),
                      Text(
                        'All Clinic & Doctor Requests Reviewed',
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else ...[
            ..._pendingClinics.take(3).map(_buildPendingClinicCard),
            ..._pendingDoctors.take(3).map(_buildPendingDoctorCard),
          ],
        ],
      ),
    );
  }

  Widget _buildApprovalsTab() {
    return RefreshIndicator(
      onRefresh: _loadAllData,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildPendingClinicNotificationBanner(),
          Text(
            'Pending Clinics (${_pendingClinics.length})',
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: ColorTokens.darkNavy,
            ),
          ),
          const SizedBox(height: 8),
          if (_pendingClinics.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('No pending clinic registrations.'),
              ),
            )
          else
            ..._pendingClinics.map(_buildPendingClinicCard),
          const SizedBox(height: 20),
          Text(
            'Pending Doctors (${_pendingDoctors.length})',
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: ColorTokens.darkNavy,
            ),
          ),
          const SizedBox(height: 8),
          if (_pendingDoctors.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('No pending doctor creation requests.'),
              ),
            )
          else
            ..._pendingDoctors.map(_buildPendingDoctorCard),
        ],
      ),
    );
  }

  Widget _buildPendingClinicCard(Map<String, dynamic> clinic) {
    final id = (clinic['id'] ?? clinic['owner_id'] ?? clinic['user_id'] ?? '').toString();
    final name = (clinic['name'] ?? clinic['clinic_name'] ?? 'CareFlow Clinic').toString();
    final contactPerson = (clinic['contact_person'] ?? clinic['full_name'] ?? '').toString();
    final email = (clinic['email'] ?? '').toString();
    final phone = (clinic['phone'] ?? '').toString();
    final license = (clinic['registration_number'] ?? '').toString();
    final specialties = (clinic['specialties'] ?? '').toString();
    final city = (clinic['city'] ?? '').toString();
    final address = (clinic['address'] ?? '').toString();
    final lat = clinic['latitude'];
    final lng = clinic['longitude'];

    final locationDisplay = [
      if (city.isNotEmpty) city,
      if (address.isNotEmpty && address != city) address,
      if (lat != null && lng != null) 'GPS: ${(lat as num).toStringAsFixed(4)}, ${(lng as num).toStringAsFixed(4)}',
    ].join(' • ');

    return Card(
      key: Key('pending_clinic_card_$id'),
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: ColorTokens.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: ColorTokens.warning.withValues(alpha: 0.14),
                  child: const Icon(Icons.local_hospital_rounded, color: ColorTokens.warning),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
                      if (contactPerson.isNotEmpty)
                        Text(
                          'Contact Person: $contactPerson',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: ColorTokens.darkNavy),
                        ),
                      if (email.isNotEmpty || phone.isNotEmpty)
                        Text(
                          [if (email.isNotEmpty) email, if (phone.isNotEmpty) phone].join(' • '),
                          style: const TextStyle(fontSize: 12, color: ColorTokens.textSecondary),
                        ),
                    ],
                  ),
                ),
                const Chip(
                  label: Text('PENDING', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (license.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  'License / Registration No.: $license',
                  style: const TextStyle(fontSize: 12.5, color: ColorTokens.darkNavy),
                ),
              ),
            if (specialties.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  'Specialties: $specialties',
                  style: const TextStyle(fontSize: 12.5, color: ColorTokens.textSecondary),
                ),
              ),
            Text(
              'City / Location: ${locationDisplay.isNotEmpty ? locationDisplay : 'Not specified'}',
              style: const TextStyle(fontSize: 12.5, color: ColorTokens.textSecondary),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 10,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: Key('reject_clinic_$id'),
                    style: OutlinedButton.styleFrom(foregroundColor: ColorTokens.error),
                    onPressed: _actionInProgress
                        ? null
                        : () => _rejectClinicRequest(id, name),
                    icon: const Icon(Icons.close, size: 16),
                    label: const Text('Reject'),
                  ),
                  ElevatedButton.icon(
                    key: Key('accept_clinic_$id'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: ColorTokens.careGreen,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _actionInProgress
                        ? null
                        : () => _approveClinicRequest(id, name),
                    icon: const Icon(Icons.check, size: 16),
                    label: const Text('Accept'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPendingDoctorCard(Map<String, dynamic> doc) {
    final id = doc['id'].toString();
    final name = (doc['full_name'] ?? 'Doctor').toString();
    final email = (doc['email'] ?? '').toString();
    final phone = (doc['phone'] ?? '').toString();
    final spec = (doc['specialization'] ?? 'General Physician').toString();
    final clinicName = (doc['clinic_name'] ?? 'Requested Clinic').toString();
    final clinicId = doc['clinic_id']?.toString();

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: ColorTokens.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: ColorTokens.lightBlue,
                  child: const Icon(Icons.medical_services_outlined, color: ColorTokens.primaryBlue),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Dr. $name', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
                      Text(spec, style: const TextStyle(fontSize: 12.5, color: ColorTokens.primaryBlue, fontWeight: FontWeight.w600)),
                      if (email.isNotEmpty || phone.isNotEmpty)
                        Text(
                          [if (email.isNotEmpty) email, if (phone.isNotEmpty) phone].join(' • '),
                          style: const TextStyle(fontSize: 12, color: ColorTokens.textSecondary),
                        ),
                    ],
                  ),
                ),
                const Chip(
                  label: Text('DOCTOR PENDING', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Requested by Clinic: $clinicName',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: ColorTokens.darkNavy),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: ColorTokens.error),
                  onPressed: () => _promptReasonAndRun(
                    title: 'Reject Doctor "Dr. $name"',
                    hint: 'Reason for rejection',
                    confirmLabel: 'Reject',
                    action: 'reject_doctor',
                    targetId: id,
                    clinicId: clinicId,
                    successMessage: 'Doctor "Dr. $name" rejected.',
                  ),
                  icon: const Icon(Icons.close, size: 16),
                  label: const Text('Reject'),
                ),
                const SizedBox(width: 10),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: ColorTokens.careGreen,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => _invokeAdminAction(
                    {
                      'action': 'approve_doctor',
                      'target_id': id,
                      'clinic_id': ?clinicId,
                    },
                    successMessage: 'Doctor "Dr. $name" approved & activated.',
                  ),
                  icon: const Icon(Icons.check, size: 16),
                  label: const Text('Approve'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildClinicsTab() {
    final q = _searchQuery.toLowerCase();
    final filtered = _allClinics.where((c) {
      final n = (c['name'] ?? c['clinic_name'] ?? '').toString().toLowerCase();
      final city = (c['city'] ?? '').toString().toLowerCase();
      final email = (c['email'] ?? '').toString().toLowerCase();
      return q.isEmpty || n.contains(q) || city.contains(q) || email.contains(q);
    }).toList();

    return Column(
      children: [
        _buildSearchField('Search clinics by name, city, or email...'),
        Expanded(
          child: filtered.isEmpty
              ? const Center(child: Text('No clinics found.'))
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: filtered.length,
                  itemBuilder: (ctx, i) {
                    final c = filtered[i];
                    final id = c['id'].toString();
                    final name = (c['name'] ?? c['clinic_name'] ?? 'Clinic').toString();
                    final email = (c['email'] ?? '').toString();
                    final phone = (c['phone'] ?? '').toString();
                    final city = (c['city'] ?? '').toString();
                    final address = (c['address'] ?? '').toString();
                    final status = (c['status'] ?? 'pending').toString().toLowerCase();
                    final color = _statusColor(status);

                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: const BorderSide(color: ColorTokens.border),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                CircleAvatar(
                                  backgroundColor: color.withValues(alpha: 0.14),
                                  child: Icon(Icons.local_hospital_rounded, color: color),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                                      Text(
                                        [
                                          if (email.isNotEmpty) email,
                                          if (phone.isNotEmpty) phone,
                                          if (city.isNotEmpty) city,
                                        ].join(' • '),
                                        style: const TextStyle(fontSize: 12, color: ColorTokens.textSecondary),
                                      ),
                                    ],
                                  ),
                                ),
                                Chip(
                                  backgroundColor: color.withValues(alpha: 0.12),
                                  label: Text(
                                    _statusLabel(status),
                                    style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: color),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                if (status == 'pending' || status == 'rejected')
                                  OutlinedButton(
                                    onPressed: _actionInProgress
                                        ? null
                                        : () => _approveClinicRequest(id, name),
                                    child: const Text('Accept'),
                                  )
                                else if (status == 'suspended')
                                  OutlinedButton(
                                    onPressed: () => _invokeAdminAction(
                                      {'action': 'reactivate_clinic', 'target_id': id},
                                      successMessage: 'Clinic "$name" reactivated.',
                                    ),
                                    child: const Text('Reactivate'),
                                  )
                                else
                                  OutlinedButton(
                                    onPressed: () => _promptReasonAndRun(
                                      title: 'Suspend Clinic "$name"',
                                      hint: 'Reason for suspension',
                                      confirmLabel: 'Suspend',
                                      action: 'suspend_clinic',
                                      targetId: id,
                                      successMessage: 'Clinic "$name" suspended.',
                                    ),
                                    child: const Text('Suspend'),
                                  ),
                                OutlinedButton(
                                  onPressed: () => _openEditDetailsDialog(
                                    userId: id,
                                    roleLabel: 'Clinic',
                                    initialName: name,
                                    initialPhone: phone,
                                    initialCity: city,
                                    initialAddress: address,
                                  ),
                                  child: const Text('Edit Details'),
                                ),
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(foregroundColor: ColorTokens.error),
                                  onPressed: () => _confirmDeleteAccount(
                                    userId: id,
                                    displayName: name,
                                    roleLabel: 'Clinic',
                                  ),
                                  child: const Text('Delete'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildDoctorsTab() {
    final q = _searchQuery.toLowerCase();
    final filtered = _doctors.where((d) {
      final n = (d['full_name'] ?? '').toString().toLowerCase();
      final spec = (d['specialization'] ?? '').toString().toLowerCase();
      final email = (d['email'] ?? '').toString().toLowerCase();
      final clinic = (d['clinic_name'] ?? '').toString().toLowerCase();
      return q.isEmpty ||
          n.contains(q) ||
          spec.contains(q) ||
          email.contains(q) ||
          clinic.contains(q);
    }).toList();

    return Column(
      children: [
        _buildSearchField('Search doctors by name, specialization, clinic, or email...'),
        Expanded(
          child: filtered.isEmpty
              ? const Center(child: Text('No doctors registered.'))
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: filtered.length,
                  itemBuilder: (ctx, i) {
                    final d = filtered[i];
                    final id = d['id'].toString();
                    final name = (d['full_name'] ?? 'Doctor').toString();
                    final email = (d['email'] ?? '').toString();
                    final phone = (d['phone'] ?? '').toString();
                    final spec = (d['specialization'] ?? 'General Medicine').toString();
                    final clinicName = (d['clinic_name'] ?? '').toString();
                    final clinicId = d['clinic_id']?.toString();
                    final status = (d['approval_status'] ?? d['status'] ?? 'pending_admin')
                        .toString()
                        .toLowerCase();
                    final color = _statusColor(status);
                    final isApproved = status == 'approved' || status == 'active';

                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: const BorderSide(color: ColorTokens.border),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                CircleAvatar(
                                  backgroundColor: color.withValues(alpha: 0.14),
                                  child: Icon(Icons.medical_services_outlined, color: color),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('Dr. $name', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                                      Text(
                                        [
                                          spec,
                                          if (clinicName.isNotEmpty) clinicName,
                                        ].join(' • '),
                                        style: const TextStyle(fontSize: 12, color: ColorTokens.primaryBlue, fontWeight: FontWeight.w600),
                                      ),
                                      if (email.isNotEmpty || phone.isNotEmpty)
                                        Text(
                                          [if (email.isNotEmpty) email, if (phone.isNotEmpty) phone].join(' • '),
                                          style: const TextStyle(fontSize: 12, color: ColorTokens.textSecondary),
                                        ),
                                    ],
                                  ),
                                ),
                                Chip(
                                  backgroundColor: color.withValues(alpha: 0.12),
                                  label: Text(
                                    _statusLabel(status),
                                    style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: color),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                if (!isApproved)
                                  OutlinedButton(
                                    onPressed: () => _invokeAdminAction(
                                      {
                                        'action': 'approve_doctor',
                                        'target_id': id,
                                        'clinic_id': ?clinicId,
                                      },
                                      successMessage: 'Doctor "Dr. $name" approved.',
                                    ),
                                    child: const Text('Approve'),
                                  )
                                else
                                  OutlinedButton(
                                    onPressed: () => _promptReasonAndRun(
                                      title: 'Suspend Doctor "Dr. $name"',
                                      hint: 'Reason for suspension',
                                      confirmLabel: 'Suspend',
                                      action: 'suspend_doctor',
                                      targetId: id,
                                      clinicId: clinicId,
                                      successMessage: 'Doctor "Dr. $name" suspended.',
                                    ),
                                    child: const Text('Suspend'),
                                  ),
                                OutlinedButton(
                                  onPressed: () => _openEditDetailsDialog(
                                    userId: id,
                                    roleLabel: 'Doctor',
                                    initialName: name,
                                    initialPhone: phone,
                                    initialCity: (d['city'] ?? '').toString(),
                                    initialSpecialization: spec,
                                  ),
                                  child: const Text('Edit Details'),
                                ),
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(foregroundColor: ColorTokens.error),
                                  onPressed: () => _confirmDeleteAccount(
                                    userId: id,
                                    displayName: 'Dr. $name',
                                    roleLabel: 'Doctor',
                                  ),
                                  child: const Text('Delete'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildPatientsTab() {
    final q = _searchQuery.toLowerCase();
    final filtered = _patients.where((p) {
      final n = (p['full_name'] ?? '').toString().toLowerCase();
      final email = (p['email'] ?? '').toString().toLowerCase();
      final phone = (p['phone'] ?? '').toString().toLowerCase();
      return q.isEmpty || n.contains(q) || email.contains(q) || phone.contains(q);
    }).toList();

    return Column(
      children: [
        _buildSearchField('Search patients by name, email, or phone...'),
        Expanded(
          child: filtered.isEmpty
              ? const Center(child: Text('No registered patients found.'))
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: filtered.length,
                  itemBuilder: (ctx, i) {
                    final p = filtered[i];
                    final id = p['id'].toString();
                    final name = (p['full_name'] ?? 'Patient').toString();
                    final email = (p['email'] ?? '').toString();
                    final phone = (p['phone'] ?? '').toString();
                    final gender = (p['gender'] ?? '').toString();
                    final city = (p['city'] ?? '').toString();
                    final status = (p['status'] ?? 'active').toString().toLowerCase();
                    final color = _statusColor(status);

                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: const BorderSide(color: ColorTokens.border),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                CircleAvatar(
                                  backgroundColor: ColorTokens.lightBlue,
                                  child: const Icon(Icons.person_outline, color: ColorTokens.primaryBlue),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                                      Text(
                                        [
                                          if (email.isNotEmpty) email,
                                          if (phone.isNotEmpty) phone,
                                          if (gender.isNotEmpty) gender,
                                          if (city.isNotEmpty) city,
                                        ].join(' • '),
                                        style: const TextStyle(fontSize: 12, color: ColorTokens.textSecondary),
                                      ),
                                    ],
                                  ),
                                ),
                                Chip(
                                  backgroundColor: color.withValues(alpha: 0.12),
                                  label: Text(
                                    _statusLabel(status),
                                    style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: color),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                OutlinedButton(
                                  onPressed: () => _invokeAdminAction(
                                    {
                                      'action': 'update_user_details',
                                      'user_id': id,
                                      'updates': {
                                        'status': status == 'suspended' ? 'active' : 'suspended',
                                      },
                                    },
                                    successMessage: status == 'suspended'
                                        ? 'Patient "$name" reactivated.'
                                        : 'Patient "$name" suspended.',
                                  ),
                                  child: Text(status == 'suspended' ? 'Reactivate' : 'Suspend'),
                                ),
                                OutlinedButton(
                                  onPressed: () => _openEditDetailsDialog(
                                    userId: id,
                                    roleLabel: 'Patient',
                                    initialName: name,
                                    initialPhone: phone,
                                    initialCity: city,
                                  ),
                                  child: const Text('Edit Details'),
                                ),
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(foregroundColor: ColorTokens.error),
                                  onPressed: () => _confirmDeleteAccount(
                                    userId: id,
                                    displayName: name,
                                    roleLabel: 'Patient',
                                  ),
                                  child: const Text('Delete'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildStatCard({
    required String title,
    required int count,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Card(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: ColorTokens.border),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(icon, color: color, size: 24),
                  ),
                  const Icon(Icons.arrow_forward_ios, size: 14, color: ColorTokens.textMuted),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w900,
                  color: color,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: ColorTokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearchField(String hint) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: TextField(
        decoration: InputDecoration(
          hintText: hint,
          prefixIcon: const Icon(Icons.search, color: ColorTokens.textSecondary),
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.clear),
                  onPressed: () => setState(() => _searchQuery = ''),
                )
              : null,
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        ),
        onChanged: (val) => setState(() => _searchQuery = val),
      ),
    );
  }
}
