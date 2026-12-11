import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_colors.dart';
import '../../../repositories/emergency_repository.dart';
import '../../../services/nextgen_preventive_service.dart';
import '../../../services/profile_service.dart';
import '../../../services/report_analysis_service.dart';
import '../../../widgets/nextgen_preventive_widgets.dart';

class PatientDashboard extends StatefulWidget {
  const PatientDashboard({super.key});

  @override
  State<PatientDashboard> createState() => _PatientDashboardState();
}

class _PatientDashboardState extends State<PatientDashboard> {
  SupabaseClient? get _safeSupabase {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  final ProfileService _profileService = ProfileService();
  final EmergencyRepository _emergencyRepo = EmergencyRepository();
  final ReportAnalysisService _reportService = ReportAnalysisService();
  final NextGenPreventiveService _nextGenService = NextGenPreventiveService();
  final ScrollController _scrollController = ScrollController();

  bool _loading = true;
  bool _uploadingReport = false;

  String _patientName = 'Patient';
  Map<String, dynamic>? _upcomingAppointment;
  List<Map<String, dynamic>> _activeMedications = [];
  Map<String, dynamic>? _latestVitals;
  List<Map<String, dynamic>> _emergencyContacts = [];
  List<Map<String, dynamic>> _earlyRiskAlerts = [];

  @override
  void initState() {
    super.initState();
    _loadPatient();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadPatient() async {
    if (mounted) {
      setState(() {
        _loading = true;
      });
    }

    try {
      final client = _safeSupabase;
      final user = client?.auth.currentUser;

      if (client != null && user != null) {
        _upcomingAppointment = null;
        _activeMedications = [];
        _latestVitals = null;
        _emergencyContacts = [];

        final profile = await _profileService.getCurrentProfile();

        if (profile != null) {
          final fullName = profile['full_name'];

          if (fullName is String && fullName.trim().isNotEmpty) {
            _patientName = fullName.trim();
          }
        } else {
          final metadata = user.userMetadata ?? <String, dynamic>{};
          final name = metadata['full_name'] ??
              metadata['name'] ??
              metadata['display_name'];

          if (name is String && name.trim().isNotEmpty) {
            _patientName = name.trim();
          }
        }

        // Live appointment status
        try {
          final appts = await client
              .from('careflow_appointments')
              .select()
              .eq('patient_id', user.id)
              .inFilter('status', ['confirmed', 'scheduled', 'checked_in', 'called'])
              .order('appointment_date', ascending: true)
              .limit(1);
          if (appts.isNotEmpty) {
            _upcomingAppointment = appts.first;
          }
        } catch (_) {}

        // Live medications (scheduled doses first, fallback to active prescriptions)
        try {
          final doses = await client
              .from('careflow_scheduled_doses')
              .select()
              .eq('patient_id', user.id)
              .inFilter('status', ['pending', 'scheduled'])
              .order('scheduled_time', ascending: true)
              .limit(3);
          if (doses.isNotEmpty) {
            _activeMedications = List<Map<String, dynamic>>.from(doses);
          } else {
            final prescriptions = await client
                .from('careflow_prescriptions')
                .select()
                .eq('patient_id', user.id)
                .order('created_at', ascending: false)
                .limit(3);
            _activeMedications = List<Map<String, dynamic>>.from(prescriptions);
          }
        } catch (_) {}

        // Live latest vitals
        try {
          final vitals = await client
              .from('careflow_consultation_vitals')
              .select()
              .eq('patient_id', user.id)
              .order('created_at', ascending: false)
              .limit(1);
          if (vitals.isNotEmpty) {
            _latestVitals = vitals.first;
          }
        } catch (_) {}

        // Live emergency contacts
        try {
          _emergencyContacts = await _emergencyRepo.list(patientId: user.id);
        } catch (_) {}

        // Early Risk Radar alerts
        try {
          _earlyRiskAlerts = await _nextGenService.loadActiveEarlyRiskAlerts(
            user.id,
          );
        } catch (_) {}
      }
    } catch (_) {
      // Keep the dashboard usable if the profile cannot be loaded.
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  Future<void> _uploadReportDirectly() async {
    final user = _safeSupabase?.auth.currentUser;
    if (user == null || _uploadingReport) return;

    try {
      final PlatformFile? file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
      );
      if (file == null) return;

      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not read the selected file.')),
          );
        }
        return;
      }

      if (mounted) setState(() => _uploadingReport = true);

      final ext = (file.extension ??
              (file.name.contains('.') ? file.name.split('.').last : 'pdf'))
          .toLowerCase();
      final mimeType = ext == 'pdf'
          ? 'application/pdf'
          : ext == 'png'
              ? 'image/png'
              : 'image/jpeg';

      final result = await _reportService.uploadAndAnalyze(
        patientId: user.id,
        fileName: file.name,
        bytes: bytes,
        mimeType: mimeType,
      );

      final persistence = result['persistence'] is Map
          ? Map<String, dynamic>.from(result['persistence'] as Map)
          : <String, dynamic>{};
      if (persistence['storage_saved'] != true ||
          persistence['db_saved'] != true) {
        throw Exception('Report storage could not be verified.');
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.primaryGreen,
          content: Text('Report "${file.name}" saved to your Health Records.'),
          action: SnackBarAction(
            label: 'View',
            textColor: Colors.white,
            onPressed: () => _open('/patient/records'),
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Upload failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _uploadingReport = false);
    }
  }

  String get _initial {
    if (_patientName.trim().isEmpty) {
      return 'P';
    }
    return _patientName.trim()[0].toUpperCase();
  }



  void _open(String route, {Object? arguments}) {
    Navigator.pushNamed(context, route, arguments: arguments).then((_) {
      _loadPatient();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: RefreshIndicator(
              color: AppColors.primaryBlue,
              onRefresh: _loadPatient,
              child: CustomScrollView(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(
                    child: _buildHeader(),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                    sliver: SliverList(
                      delegate: SliverChildListDelegate(
                        [
                          if (_earlyRiskAlerts.isNotEmpty) ...[
                            EarlyRiskRadarCard(
                              alerts: _earlyRiskAlerts,
                              onBookSpecialist: () =>
                                  _open('/patient/doctors/search'),
                            ),
                            const SizedBox(height: 14),
                          ],
                          _buildQuickActionsSection(),
                          const SizedBox(height: 16),
                          _buildCareStatusAndHealthCard(),
                          const SizedBox(height: 16),
                          _buildMedicationCard(),
                          const SizedBox(height: 16),
                          _buildEmergencyContactsCard(),
                          const SizedBox(height: 12),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      bottomNavigationBar: _buildBottomNavigation(),
    );
  }



  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
      decoration: const BoxDecoration(
        color: AppColors.white,
        border: Border(
          bottom: BorderSide(
            color: AppColors.border,
            width: 0.7,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.asset(
                  'assets/images/careflow_logo.png',
                  height: 34,
                  fit: BoxFit.contain,
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                'CareFlow',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: AppColors.primaryBlue,
                  letterSpacing: -0.3,
                ),
              ),
              const Spacer(),
              _buildHeaderButton(
                icon: Icons.emergency_outlined,
                onTap: () => _open('/patient/emergency'),
              ),
              const SizedBox(width: 8),
              _buildHeaderButton(
                icon: Icons.notifications_none_rounded,
                onTap: () => _open('/patient/notifications'),
              ),
              const SizedBox(width: 8),
              _buildHeaderButton(
                icon: Icons.person_outline_rounded,
                onTap: () => _open('/patient/profile'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _buildProfileAvatar(),
              const SizedBox(width: 12),
              Expanded(
                child: _loading
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _shimmerLine(width: 110, height: 12),
                          const SizedBox(height: 7),
                          _shimmerLine(width: 160, height: 18),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Welcome back, $_patientName.',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.2,
                            ),
                          ),
                          const SizedBox(height: 2),
                          const Text(
                            'Your daily health status & records',
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }



  Widget _buildProfileAvatar() {

    return Container(

      width: 48,

      height: 48,

      decoration: BoxDecoration(

        gradient: AppColors.primaryGradient,

        shape: BoxShape.circle,

        boxShadow: [

          BoxShadow(

            color: AppColors.primaryBlue.withValues(alpha: 0.18),

            blurRadius: 12,

            offset: const Offset(0, 5),

          ),

        ],

      ),

      alignment: Alignment.center,

      child: Text(

        _initial,

        style: const TextStyle(

          color: AppColors.white,

          fontSize: 18,

          fontWeight: FontWeight.w700,

        ),

      ),

    );

  }



  Widget _buildHeaderButton({

    required IconData icon,

    required VoidCallback onTap,

  }) {

    return Material(

      color: AppColors.background,

      borderRadius: BorderRadius.circular(12),

      child: InkWell(

        borderRadius: BorderRadius.circular(12),

        onTap: onTap,

        child: SizedBox(

          width: 42,

          height: 42,

          child: Icon(

            icon,

            color: AppColors.textPrimary,

            size: 22,

          ),

        ),

      ),

    );

  }



  Widget _buildQuickActionsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Quick Actions',
          style: TextStyle(
            color: AppColors.textPrimary,
            fontSize: 15,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _quickActionTile(
                icon: Icons.calendar_month_rounded,
                label: 'Book Doctor',
                color: AppColors.primaryBlue,
                background: AppColors.lightBlue,
                onTap: () => _open('/patient/doctors/search'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _quickActionTile(
                icon: Icons.auto_awesome_rounded,
                label: 'Ask CareFlow AI',
                color: const Color(0xFF5B3DF5),
                background: const Color(0xFFF1EEFF),
                onTap: () => _open('/patient/ai-chat'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _quickActionTile(
                icon: Icons.upload_file_rounded,
                label: _uploadingReport ? 'Uploading...' : 'Upload Report',
                color: AppColors.primaryGreen,
                background: AppColors.lightGreen,
                onTap: _uploadReportDirectly,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Material(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _open('/patient/clinics/search'),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.border),
              ),
              child: const Row(
                children: [
                  Icon(Icons.local_hospital_outlined, color: AppColors.primaryBlue, size: 20),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Nearby Approved Clinics & Google Maps',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: AppColors.textSecondary, size: 20),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Material(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            key: const Key('patient_check_symptoms_triage_btn'),
            borderRadius: BorderRadius.circular(14),
            onTap: _openSymptomTriageSheet,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: AppColors.primaryGreen.withValues(alpha: 0.35),
                ),
              ),
              child: const Row(
                children: [
                  Icon(Icons.health_and_safety_outlined, color: AppColors.primaryGreen, size: 20),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Check Symptoms Before Booking',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: AppColors.textSecondary, size: 20),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _openSymptomTriageSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => const PreVisitSymptomTriageSheet(),
    );
  }

  Future<void> _handleOneTapReschedule() async {
    final appt = _upcomingAppointment;
    final apptId = appt?['id']?.toString() ?? '';
    if (apptId.isEmpty) return;

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Smart Reschedule / Free Slot'),
        content: const Text(
          'Reschedule this visit to tomorrow or free the slot so the next waiting patient is automatically notified.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx, 'free_slot'),
            child: const Text('Free Slot for Waitlist'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'reschedule'),
            child: const Text('Move to Tomorrow'),
          ),
        ],
      ),
    );
    if (action == null || !mounted) return;

    try {
      final res = await _nextGenService.rescheduleOrFreeSlot(
        appointmentId: apptId,
        newDate: action == 'reschedule'
            ? DateTime.now().add(const Duration(days: 1))
            : null,
        freeSlot: action == 'free_slot',
      );
      if (!mounted) return;
      final filled = res['waitlist_filled'] == true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            filled
                ? 'Updated! Next patient on the waitlist was automatically assigned your slot.'
                : (action == 'free_slot'
                    ? 'Slot freed for other patients.'
                    : 'Appointment moved to tomorrow.'),
          ),
        ),
      );
      _loadPatient();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Reschedule notice: $e')),
        );
      }
    }
  }

  Widget _quickActionTile({
    required IconData icon,
    required String label,
    required Color color,
    required Color background,
    required VoidCallback onTap,
  }) {
    return Material(
      color: AppColors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: background,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: color, size: 21),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCareStatusAndHealthCard() {
    return _sectionCard(
      title: 'Current Care Status & Health Overview',
      icon: Icons.monitor_heart_outlined,
      trailing: TextButton(
        onPressed: () => _open('/patient/health/metrics'),
        child: const Text(
          'View all',
          style: TextStyle(
            color: AppColors.primaryBlue,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFF3F8FF),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: AppColors.primaryBlue.withValues(alpha: 0.14),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.event_available_rounded,
                      color: AppColors.primaryBlue,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _upcomingAppointment != null
                            ? (_upcomingAppointment!['doctor_name'] ??
                                    _upcomingAppointment!['doctor']?['full_name'] ??
                                    'Upcoming Doctor Visit')
                                .toString()
                            : 'No upcoming clinic visit',
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    _statusPill(
                      label: _upcomingAppointment != null
                          ? (_upcomingAppointment!['status'] ?? 'Scheduled')
                              .toString()
                              .toUpperCase()
                          : 'CLEAR',
                      color: _upcomingAppointment != null
                          ? AppColors.primaryBlue
                          : AppColors.primaryGreen,
                      background: AppColors.white,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  _upcomingAppointment != null
                      ? '${_upcomingAppointment!['appointment_date'] ?? ''} • ${_upcomingAppointment!['appointment_time'] ?? ''}${_upcomingAppointment!['token_number'] != null ? ' • Token #${_upcomingAppointment!['token_number']}' : ''}'
                      : 'Book a clinic visit anytime or ask CareFlow AI for everyday guidance.',
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
                if (_upcomingAppointment != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _open(
                            '/patient/appointments/detail',
                            arguments: _upcomingAppointment,
                          ),
                          icon: const Icon(Icons.qr_code_rounded, size: 16),
                          label: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text('Ticket & QR', style: TextStyle(fontSize: 12)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => _open('/patient/queue/live'),
                          child: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text('Live Queue', style: TextStyle(fontSize: 12)),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const Key('smart_reschedule_btn'),
                      onPressed: _handleOneTapReschedule,
                      icon: const Icon(Icons.event_repeat_rounded, size: 16),
                      label: const Text(
                        'Reschedule / Free Slot',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _healthMetric(
                icon: Icons.favorite_outline_rounded,
                label: 'Heart Rate',
                value: _latestVitals != null
                    ? (_latestVitals!['pulse_rate']?.toString() ??
                        _latestVitals!['heart_rate']?.toString() ??
                        '--')
                    : '--',
                unit: 'bpm',
                color: AppColors.error,
                background: const Color(0xFFFFEFF1),
              ),
              const SizedBox(width: 8),
              _healthMetric(
                icon: Icons.water_drop_outlined,
                label: 'Blood Pressure',
                value: _latestVitals != null
                    ? (_latestVitals!['blood_pressure']?.toString() ??
                        (_latestVitals!['systolic_bp'] != null
                            ? '${_latestVitals!['systolic_bp']}/${_latestVitals!['diastolic_bp']}'
                            : '--/--'))
                    : '--/--',
                unit: 'mmHg',
                color: AppColors.primaryBlue,
                background: AppColors.lightBlue,
              ),
              const SizedBox(width: 8),
              _healthMetric(
                icon: Icons.air_rounded,
                label: 'SpO₂',
                value: _latestVitals != null
                    ? (_latestVitals!['spo2']?.toString() ??
                        _latestVitals!['oxygen_saturation']?.toString() ??
                        '--')
                    : '--',
                unit: '%',
                color: AppColors.primaryGreen,
                background: AppColors.lightGreen,
              ),
            ],
          ),
        ],
      ),
    );
  }



  Widget _healthMetric({

    required IconData icon,

    required String label,

    required String value,

    required String unit,

    required Color color,

    required Color background,

  }) {

    return Expanded(

      child: Container(

        padding: const EdgeInsets.symmetric(

          horizontal: 8,

          vertical: 12,

        ),

        decoration: BoxDecoration(

          color: background,

          borderRadius: BorderRadius.circular(14),

        ),

        child: Column(

          children: [

            Icon(

              icon,

              color: color,

              size: 20,

            ),

            const SizedBox(height: 7),

            Text(

              value,

              style: const TextStyle(

                color: AppColors.textPrimary,

                fontSize: 15,

                fontWeight: FontWeight.w800,

              ),

            ),

            const SizedBox(height: 2),

            Text(

              unit,

              style: const TextStyle(

                color: AppColors.textSecondary,

                fontSize: 9,

              ),

            ),

            const SizedBox(height: 6),

            Text(

              label,

              textAlign: TextAlign.center,

              maxLines: 2,

              overflow: TextOverflow.ellipsis,

              style: const TextStyle(

                color: AppColors.textSecondary,

                fontSize: 9.5,

                fontWeight: FontWeight.w500,

              ),

            ),

          ],

        ),

      ),

    );

  }



  Widget _buildMedicationCard() {
    return _sectionCard(
      title: 'Medications',
      icon: Icons.medication_outlined,
      trailing: TextButton(
        onPressed: () => _open('/patient/medications/history'),
        child: const Text(
          'View all',
          style: TextStyle(
            color: AppColors.primaryBlue,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      child: _activeMedications.isEmpty
          ? InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => _open('/patient/medications/reminder'),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.background,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: AppColors.white,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.medication_outlined,
                        color: AppColors.primaryGreen,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'No active medications',
                            style: TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          SizedBox(height: 3),
                          Text(
                            'Medicines added by your doctor or clinic will appear here.',
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 11.5,
                              height: 1.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: AppColors.textSecondary,
                    ),
                  ],
                ),
              ),
            )
          : Column(
              children: _activeMedications.map((med) {
                final name =
                    (med['medicine_name'] ?? med['name'] ?? 'Prescribed Medicine')
                        .toString();
                final dosage = (med['dosage'] ?? '').toString().trim();
                final time = (med['scheduled_time'] ?? med['frequency'] ?? '')
                    .toString()
                    .trim();
                final sub = [
                  if (dosage.isNotEmpty) dosage,
                  if (time.isNotEmpty) time,
                ].join(' • ');

                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: ListTile(
                    dense: true,
                    onTap: () => _open('/patient/medications/reminder'),
                    leading: const CircleAvatar(
                      radius: 18,
                      backgroundColor: AppColors.white,
                      child: Icon(
                        Icons.medication_outlined,
                        color: AppColors.primaryGreen,
                        size: 19,
                      ),
                    ),
                    title: Text(
                      name,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    subtitle: Text(
                      sub.isNotEmpty ? sub : 'Follow prescribed instructions',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    trailing: const Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: AppColors.textSecondary,
                    ),
                  ),
                );
              }).toList(),
            ),
    );
  }

  Widget _buildEmergencyContactsCard() {
    return _sectionCard(
      title: 'Emergency Contacts',
      icon: Icons.emergency_outlined,
      trailing: TextButton(
        onPressed: () => _open('/patient/emergency'),
        child: Text(
          _emergencyContacts.isEmpty ? 'Add' : 'Manage',
          style: const TextStyle(
            color: AppColors.primaryBlue,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      child: _emergencyContacts.isEmpty
          ? InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => _open('/patient/emergency'),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF5F5),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: AppColors.error.withValues(alpha: 0.16),
                  ),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.contact_phone_outlined,
                      color: AppColors.error,
                      size: 22,
                    ),
                    SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'No emergency contact added',
                            style: TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          SizedBox(height: 3),
                          Text(
                            'Add a family member or caregiver for urgent alerts.',
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: AppColors.textSecondary,
                    ),
                  ],
                ),
              ),
            )
          : Column(
              children: _emergencyContacts.take(3).map((c) {
                final name = (c['name'] ?? 'Contact').toString();
                final relation = (c['relationship'] ?? '').toString().trim();
                final phone = (c['phone'] ?? '').toString().trim();

                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Row(
                    children: [
                      const CircleAvatar(
                        radius: 17,
                        backgroundColor: Color(0xFFFFEFF1),
                        child: Icon(
                          Icons.person_outline_rounded,
                          color: AppColors.error,
                          size: 18,
                        ),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              relation.isNotEmpty ? '$name ($relation)' : name,
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (phone.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                phone,
                                style: const TextStyle(
                                  color: AppColors.textSecondary,
                                  fontSize: 11.5,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
    );
  }





  Widget _sectionCard({

    required String title,

    required IconData icon,

    required Widget child,

    Widget? trailing,

  }) {

    return Container(

      padding: const EdgeInsets.all(16),

      decoration: BoxDecoration(

        color: AppColors.white,

        borderRadius: BorderRadius.circular(18),

        border: Border.all(

          color: AppColors.border,

        ),

        boxShadow: [

          BoxShadow(

            color: Colors.black.withValues(alpha: 0.025),

            blurRadius: 12,

            offset: const Offset(0, 4),

          ),

        ],

      ),

      child: Column(

        crossAxisAlignment: CrossAxisAlignment.start,

        children: [

          Row(

            children: [

              Container(

                width: 34,

                height: 34,

                decoration: BoxDecoration(

                  color: AppColors.lightBlue,

                  borderRadius: BorderRadius.circular(10),

                ),

                child: Icon(

                  icon,

                  color: AppColors.primaryBlue,

                  size: 18,

                ),

              ),

              const SizedBox(width: 10),

              Expanded(

                child: Text(

                  title,

                  style: const TextStyle(

                    color: AppColors.textPrimary,

                    fontSize: 15,

                    fontWeight: FontWeight.w700,

                  ),

                ),

              ),

              ?trailing,

            ],

          ),

          const SizedBox(height: 15),

          child,

        ],

      ),

    );

  }



  Widget _buildBottomNavigation() {

    return Container(

      decoration: const BoxDecoration(

        color: AppColors.white,

        border: Border(

          top: BorderSide(

            color: AppColors.border,

            width: 0.7,

          ),

        ),

      ),

      child: SafeArea(

        top: false,

        child: Padding(

          padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),

          child: Row(
            children: [
              _bottomItem(
                icon: Icons.home_rounded,
                label: 'Home',
                selected: true,
                onTap: () {
                  if (_scrollController.hasClients) {
                    _scrollController.animateTo(
                      0,
                      duration: const Duration(milliseconds: 280),
                      curve: Curves.easeOut,
                    );
                  }
                  _loadPatient();
                },
              ),
              _bottomItem(
                icon: Icons.auto_awesome_rounded,
                label: 'CareFlow AI',
                selected: false,
                onTap: () => _open('/patient/ai-chat'),
              ),
              _bottomItem(
                icon: Icons.medical_services_outlined,
                label: 'Doctors',
                selected: false,
                onTap: () => _open('/patient/doctors/search'),
              ),
              _bottomItem(
                icon: Icons.description_outlined,
                label: 'History & Reports',
                selected: false,
                onTap: () => _open('/patient/records'),
              ),
              _bottomItem(
                icon: Icons.person_outline_rounded,
                label: 'Profile',
                selected: false,
                onTap: () => _open('/patient/profile'),
              ),
            ],
          ),

        ),

      ),

    );

  }



  Widget _bottomItem({

    required IconData icon,

    required String label,

    required bool selected,

    required VoidCallback onTap,

  }) {

    return Expanded(

      child: InkWell(

        borderRadius: BorderRadius.circular(14),

        onTap: onTap,

        child: Padding(

          padding: const EdgeInsets.symmetric(vertical: 5),

          child: Column(

            mainAxisSize: MainAxisSize.min,

            children: [

              Icon(

                icon,

                size: 22,

                color: selected

                    ? AppColors.primaryBlue

                    : AppColors.textSecondary,

              ),

              const SizedBox(height: 3),

              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(

                  color: selected

                      ? AppColors.primaryBlue

                      : AppColors.textSecondary,

                  fontSize: 10,

                  fontWeight:

                      selected ? FontWeight.w700 : FontWeight.w500,

                ),

              ),
              ),

            ],

          ),

        ),

      ),

    );

  }



  Widget _statusPill({

    required String label,

    required Color color,

    required Color background,

  }) {

    return Container(

      padding: const EdgeInsets.symmetric(

        horizontal: 9,

        vertical: 5,

      ),

      decoration: BoxDecoration(

        color: background,

        borderRadius: BorderRadius.circular(20),

      ),

      child: Text(

        label,

        style: TextStyle(

          color: color,

          fontSize: 9.5,

          fontWeight: FontWeight.w700,

        ),

      ),

    );

  }



  Widget _shimmerLine({

    required double width,

    required double height,

  }) {

    return Container(

      width: width,

      height: height,

      decoration: BoxDecoration(
        color: AppColors.border,
        borderRadius: BorderRadius.circular(8),
      ),
    );
  }
}