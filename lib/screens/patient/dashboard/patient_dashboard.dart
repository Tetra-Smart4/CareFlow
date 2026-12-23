import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_colors.dart';
import '../../../data/local/careflow_local_db.dart';
import '../../../models/medication_reminder.dart';
import '../../../repositories/emergency_repository.dart';
import '../../../repositories/medication_reminder_repository.dart';
import '../../../repositories/prescription_repository.dart';
import '../../../services/nextgen_preventive_service.dart';
import '../../../services/notification_service.dart';
import '../../../services/offline_sync_service.dart';
import '../../../services/profile_service.dart';
import '../../../services/report_analysis_service.dart';
import '../../../widgets/common/notification_bell_button.dart';
import '../../../widgets/medication/notification_permission_card.dart';
import '../../../widgets/nextgen_preventive_widgets.dart';

class PatientDashboard extends StatefulWidget {
  final bool? initialLoadingForTesting;
  final List<Map<String, dynamic>>? initialUpcomingVisitsForTesting;
  final List<Map<String, dynamic>>? initialPastHistoryForTesting;
  final List<Map<String, dynamic>>? initialMedicationsForTesting;
  final List<Map<String, dynamic>>? initialTodayDosesForTesting;
  final DateTime? nowOverrideForTesting;

  const PatientDashboard({
    super.key,
    this.initialLoadingForTesting,
    this.initialUpcomingVisitsForTesting,
    this.initialPastHistoryForTesting,
    this.initialMedicationsForTesting,
    this.initialTodayDosesForTesting,
    this.nowOverrideForTesting,
  });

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
  bool _medicationsLoading = true;
  bool _uploadingReport = false;
  bool _showPermissionCard = false;
  bool _requestingPermission = false;

  String _patientName = 'Patient';
  Map<String, dynamic>? _upcomingAppointment;
  List<Map<String, dynamic>> _upcomingAppointments = [];
  List<Map<String, dynamic>> _pastVisits = [];
  List<Map<String, dynamic>> _activeMedications = [];
  List<Map<String, dynamic>> _todayDoses = [];
  int _completedCoursesCount = 0;
  List<Map<String, dynamic>> _emergencyContacts = [];
  List<Map<String, dynamic>> _earlyRiskAlerts = [];

  @override
  void initState() {
    super.initState();
    if (widget.initialUpcomingVisitsForTesting != null) {
      _upcomingAppointments = List<Map<String, dynamic>>.from(
        widget.initialUpcomingVisitsForTesting!,
      );
      if (_upcomingAppointments.isNotEmpty) {
        _upcomingAppointment = _upcomingAppointments.first;
      }
    }
    if (widget.initialPastHistoryForTesting != null) {
      _pastVisits = List<Map<String, dynamic>>.from(
        widget.initialPastHistoryForTesting!,
      );
    }
    if (widget.initialMedicationsForTesting != null) {
      _activeMedications = List<Map<String, dynamic>>.from(
        widget.initialMedicationsForTesting!,
      );
      _medicationsLoading = false;
    }
    if (widget.initialTodayDosesForTesting != null) {
      _todayDoses = List<Map<String, dynamic>>.from(
        widget.initialTodayDosesForTesting!,
      );
      _medicationsLoading = false;
    }
    if (widget.initialLoadingForTesting == false) {
      _loading = false;
      _medicationsLoading = false;
    } else {
      _loadPatient();
      _checkNotificationPermissionCard();
    }
  }

  Future<void> _checkNotificationPermissionCard() async {
    try {
      final show =
          await NotificationService.instance.shouldShowPermissionCard();
      if (mounted && show) {
        setState(() => _showPermissionCard = true);
      }
    } catch (_) {}
  }

  Future<void> _allowReminders() async {
    setState(() => _requestingPermission = true);
    try {
      await NotificationService.instance
          .requestPermissions(userInitiated: true);
      final user = _safeSupabase?.auth.currentUser;
      if (user != null) {
        await NotificationService.instance.onUserAuthenticated(user.id);
      }
    } finally {
      if (mounted) {
        setState(() {
          _requestingPermission = false;
          _showPermissionCard = false;
        });
      }
    }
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
        _upcomingAppointments = [];
        _pastVisits = [];
        _activeMedications = [];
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

        // Live upcoming & past clinic visits
        try {
          final appts = await client
              .from('careflow_appointments')
              .select()
              .eq('patient_id', user.id)
              .order('appointment_date', ascending: false)
              .limit(20);
          final apptRows = List<Map<String, dynamic>>.from(appts);

          final docIds = apptRows
              .map((a) => (a['doctor_id'] ?? '').toString())
              .where((id) => id.isNotEmpty)
              .toSet()
              .toList();
          final clinicIds = apptRows
              .map((a) => (a['clinic_id'] ?? '').toString())
              .where((id) => id.isNotEmpty)
              .toSet()
              .toList();

          final docNames = <String, String>{};
          final docSpecs = <String, String>{};
          if (docIds.isNotEmpty) {
            try {
              final profs = await client
                  .from('profiles')
                  .select('id, full_name')
                  .inFilter('id', docIds);
              for (final p in List<Map<String, dynamic>>.from(profs)) {
                docNames[p['id'].toString()] =
                    (p['full_name'] ?? '').toString().trim();
              }
            } catch (_) {}
            try {
              final docs = await client
                  .from('doctors')
                  .select('id, specialization')
                  .inFilter('id', docIds);
              for (final d in List<Map<String, dynamic>>.from(docs)) {
                docSpecs[d['id'].toString()] =
                    (d['specialization'] ?? '').toString().trim();
              }
            } catch (_) {}
          }

          final clinicNames = <String, String>{};
          final clinicPhones = <String, String>{};
          if (clinicIds.isNotEmpty) {
            try {
              final clins = await client
                  .from('clinics')
                  .select('id, name, phone, contact_number')
                  .inFilter('id', clinicIds);
              for (final c in List<Map<String, dynamic>>.from(clins)) {
                final cid = c['id'].toString();
                clinicNames[cid] = (c['name'] ?? '').toString().trim();
                clinicPhones[cid] =
                    (c['contact_number'] ?? c['phone'] ?? '').toString().trim();
              }
            } catch (_) {}
          }

          final enriched = apptRows.map((a) {
            final did = (a['doctor_id'] ?? '').toString();
            final cid = (a['clinic_id'] ?? '').toString();
            return {
              ...a,
              if ((a['doctor_name'] ?? '').toString().trim().isEmpty &&
                  (docNames[did] ?? '').isNotEmpty)
                'doctor_name': docNames[did],
              if ((a['specialty'] ?? '').toString().trim().isEmpty &&
                  (docSpecs[did] ?? '').isNotEmpty)
                'specialty': docSpecs[did],
              if ((a['clinic_name'] ?? '').toString().trim().isEmpty &&
                  (clinicNames[cid] ?? '').isNotEmpty)
                'clinic_name': clinicNames[cid],
              if ((a['clinic_phone'] ?? '').toString().trim().isEmpty &&
                  (clinicPhones[cid] ?? '').isNotEmpty)
                'clinic_phone': clinicPhones[cid],
            };
          }).toList();

          final upcoming = enriched.where((a) {
            final s = (a['status'] ?? '').toString().toLowerCase();
            return s == 'confirmed' ||
                s == 'scheduled' ||
                s == 'checked_in' ||
                s == 'called' ||
                s == 'in_consultation';
          }).toList()
            ..sort((a, b) => (a['appointment_date'] ?? '')
                .toString()
                .compareTo((b['appointment_date'] ?? '').toString()));
          _upcomingAppointments = upcoming;
          if (upcoming.isNotEmpty) {
            _upcomingAppointment = upcoming.first;
          }

          final pastAppts = enriched.where((a) {
            final s = (a['status'] ?? '').toString().toLowerCase();
            return s == 'completed' || s == 'visited';
          }).toList();

          final consultations = await client
              .from('careflow_consultations')
              .select()
              .eq('patient_id', user.id)
              .order('created_at', ascending: false)
              .limit(10);
          final pastList = <Map<String, dynamic>>[];
          final seenApptIds = <String>{};
          for (final c in List<Map<String, dynamic>>.from(consultations)) {
            final aid = (c['appointment_id'] ?? '').toString();
            if (aid.isNotEmpty) seenApptIds.add(aid);
            final did = (c['doctor_id'] ?? '').toString();
            final cid = (c['clinic_id'] ?? '').toString();
            pastList.add({
              ...c,
              'doctor_name':
                  (c['doctor_name'] ?? docNames[did] ?? 'CareFlow Doctor')
                      .toString(),
              'clinic_name':
                  (c['clinic_name'] ?? clinicNames[cid] ?? 'CareFlow Clinic')
                      .toString(),
              'condition': (c['diagnosis'] ??
                      c['chief_complaint'] ??
                      'Consultation')
                  .toString(),
              'visit_date': (c['consultation_date'] ?? c['created_at'] ?? '')
                  .toString(),
            });
          }
          for (final a in pastAppts) {
            final aid = (a['id'] ?? '').toString();
            if (seenApptIds.contains(aid)) continue;
            pastList.add({
              ...a,
              'condition':
                  (a['reason'] ?? a['notes'] ?? 'Clinic Visit').toString(),
              'visit_date':
                  '${a['appointment_date'] ?? ''} ${a['time_slot'] ?? ''}'
                      .trim(),
            });
          }
          _pastVisits = pastList;
        } catch (_) {}

        // Live medications: load active medication_reminders (patient + doctor)
        // AND active non-expired doctor prescriptions in IST.
        try {
          final remRepo = MedicationReminderRepository();
          final [rxListRaw, remListRaw, doseLogsRaw] = await Future.wait<dynamic>([
            PrescriptionRepository().list(patientId: user.id),
            remRepo.listReminders(patientId: user.id),
            remRepo.listDoseLogsForDay(
              patientId: user.id,
              day: MedicationReminder.istToday(
                override: widget.nowOverrideForTesting,
              ),
            ),
          ]);

          final prescriptions = List<Map<String, dynamic>>.from(rxListRaw as List);
          final reminders = List<MedicationReminder>.from(remListRaw as List);
          final doseLogs = List<Map<String, dynamic>>.from(doseLogsRaw as List);

          final expanded = <Map<String, dynamic>>[];
          final seenMedKeys = <String>{};
          var completedCount = 0;

          // 1. Active reminders first (includes BOTH self-added and doctor-added)
          for (final rem in reminders) {
            final remMap = rem.toJson();
            if (MedicationReminder.isCourseCompletedOn(
              remMap,
              nowOverride: widget.nowOverrideForTesting,
            )) {
              completedCount++;
              continue;
            }
            if (!rem.isActive) continue;
            if (!MedicationReminder.isCourseActiveOn(
              remMap,
              nowOverride: widget.nowOverrideForTesting,
            )) {
              continue;
            }
            final medKey = rem.medicineName.trim().toLowerCase();
            if (medKey.isEmpty) continue;
            seenMedKeys.add(medKey);
            final timesLabel = rem.reminderTimes
                .map((t) => MedicationReminder.formatTime12h(t))
                .join(' • ');
            final endIso = rem.endDate != null
                ? MedicationReminder.formatDateIso(rem.endDate!)
                : null;
            final startIso = MedicationReminder.formatDateIso(rem.startDate);
            final durationLabel = rem.endDate != null
                ? '${(rem.endDate!.difference(rem.startDate).inDays + 1).clamp(1, 365)} days'
                : 'Ongoing';
            expanded.add({
              'id': rem.id,
              'medicine_name': rem.medicineName,
              'dosage': rem.dosage,
              'frequency': timesLabel,
              'meal_timing': rem.mealInstruction,
              'duration': durationLabel,
              'doctor_name': rem.isDoctorPrescribed ? (rem.doctorName ?? '') : '',
              'source': rem.source,
              'start_date': startIso,
              'end_date': ?endIso,
              'instructions': rem.mealInstruction,
            });
          }

          // 2. Active non-expired doctor prescriptions not already in reminders
          for (final rx in prescriptions) {
            if (MedicationReminder.isCourseCompletedOn(
              rx,
              nowOverride: widget.nowOverrideForTesting,
            )) {
              completedCount++;
              continue;
            }
            if (!MedicationReminder.isCourseActiveOn(
              rx,
              nowOverride: widget.nowOverrideForTesting,
            )) {
              continue;
            }
            final meds = rx['medicines'];
            if (meds is List && meds.isNotEmpty) {
              for (final m in meds) {
                if (m is Map) {
                  final medMap = Map<String, dynamic>.from(m);
                  final name =
                      (medMap['medicine_name'] ?? medMap['name'] ?? '')
                          .toString()
                          .trim();
                  if (name.isEmpty || seenMedKeys.contains(name.toLowerCase())) {
                    continue;
                  }
                  seenMedKeys.add(name.toLowerCase());
                  expanded.add({
                    ...rx,
                    ...medMap,
                    'medicine_name': name,
                  });
                }
              }
            } else {
              final name =
                  (rx['medicine_name'] ?? rx['name'] ?? '').toString().trim();
              if (name.isNotEmpty && !seenMedKeys.contains(name.toLowerCase())) {
                seenMedKeys.add(name.toLowerCase());
                expanded.add(rx);
              }
            }
          }

          // 3. Today's active dose statuses for Home card & smart meal nudge
          final todayDoses = MedicationReminderRepository.buildTodayDoseMaps(
            reminders: reminders,
            doseLogs: doseLogs,
            day: MedicationReminder.istToday(
              override: widget.nowOverrideForTesting,
            ),
          );

          _activeMedications = expanded;
          _todayDoses = todayDoses;
          _completedCoursesCount = completedCount;
          try {
            final db = await CareFlowLocalDb.getInstance();
            await db.upsertReminders(
              user.id,
              reminders.map((r) => r.toJson()).toList(),
            );
            await db.upsertDoseLogs(user.id, doseLogs);
            await db.upsertPrescriptions(user.id, prescriptions);
          } catch (_) {}
        } catch (_) {} finally {
          _medicationsLoading = false;
        }

        // Live emergency contacts
        try {
          final contacts = await _emergencyRepo
              .list(patientId: user.id)
              .timeout(OfflineSyncService.networkTimeout);
          _emergencyContacts = contacts;
          try {
            final db = await CareFlowLocalDb.getInstance();
            await db.upsertEmergencyContacts(user.id, contacts);
          } catch (_) {}
        } catch (_) {}

        // Early Risk Radar alerts
        try {
          final alerts = await _nextGenService
              .loadActiveEarlyRiskAlerts(user.id)
              .timeout(OfflineSyncService.networkTimeout);
          _earlyRiskAlerts = alerts;
          try {
            final db = await CareFlowLocalDb.getInstance();
            await db.upsertEarlyRiskAlerts(user.id, alerts);
          } catch (_) {}
        } catch (_) {}
      }
    } catch (_) {
      // Keep the dashboard usable if the profile cannot be loaded.
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _medicationsLoading = false;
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
                          if (_showPermissionCard) ...[
                            NotificationPermissionCard(
                              requesting: _requestingPermission,
                              onAllow: _allowReminders,
                              onDismiss: () {
                                NotificationService.instance
                                    .dismissPermissionCard();
                                setState(() => _showPermissionCard = false);
                              },
                            ),
                            const SizedBox(height: 14),
                          ],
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
                          _buildUpcomingClinicVisitsCard(),
                          const SizedBox(height: 16),
                          _buildMedicationCard(),
                          const SizedBox(height: 16),
                          _buildPastHistoryCard(),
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
              NotificationBellButton(
                boxed: true,
                onPressed: () => _open('/patient/notifications'),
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

  Widget _buildUpcomingClinicVisitsCard() {
    return _sectionCard(
      title: 'Upcoming Clinic Visits',
      icon: Icons.event_available_rounded,
      trailing: TextButton(
        onPressed: () => _open('/patient/appointments'),
        child: const Text(
          'View all',
          style: TextStyle(
            color: AppColors.primaryBlue,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      child: _upcomingAppointments.isEmpty
          ? Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF3F8FF),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: AppColors.primaryBlue.withValues(alpha: 0.14),
                ),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'No upcoming clinic visit',
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Book a nearby clinic visit anytime or ask CareFlow AI for simple guidance.',
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            )
          : Column(
              children: _upcomingAppointments.take(3).map((appt) {
                final docName = (appt['doctor_name'] ??
                        appt['doctor']?['full_name'] ??
                        'CareFlow Doctor')
                    .toString();
                final specialty =
                    (appt['specialty'] ?? appt['specialization'] ?? 'Specialist')
                        .toString();
                final clinicName =
                    (appt['clinic_name'] ?? 'CareFlow Clinic').toString();
                final clinicPhone =
                    (appt['clinic_phone'] ?? appt['phone'] ?? '')
                        .toString()
                        .trim();
                final dateStr = (appt['appointment_date'] ?? '').toString();
                final timeStr =
                    (appt['time_slot'] ?? appt['appointment_time'] ?? '')
                        .toString();
                final statusStr =
                    (appt['status'] ?? 'Scheduled').toString().toUpperCase();

                return Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 10),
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
                            Icons.local_hospital_outlined,
                            color: AppColors.primaryBlue,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                                MedicationReminder.formatDoctorName(docName),
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          _statusPill(
                            label: statusStr,
                            color: AppColors.primaryBlue,
                            background: AppColors.white,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '$specialty • $clinicName',
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '$dateStr${timeStr.isNotEmpty ? ' • $timeStr' : ''}${appt['token_number'] != null ? ' • Token #${appt['token_number']}' : ''}',
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (clinicPhone.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        InkWell(
                          onTap: () =>
                              launchUrl(Uri.parse('tel:$clinicPhone')),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.call_rounded,
                                size: 14,
                                color: AppColors.primaryGreen,
                              ),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  'Hospital Contact: $clinicPhone',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.primaryGreen,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => _open(
                                '/patient/appointments/detail',
                                arguments: appt,
                              ),
                              icon: const Icon(Icons.qr_code_rounded, size: 16),
                              label: const FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text('Ticket & QR',
                                    style: TextStyle(fontSize: 12)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => _open('/patient/queue/live'),
                              child: const FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text('Live Queue',
                                    style: TextStyle(fontSize: 12)),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (appt['id'] == _upcomingAppointment?['id']) ...[
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            key: const Key('smart_reschedule_btn'),
                            onPressed: _handleOneTapReschedule,
                            icon: const Icon(Icons.event_repeat_rounded,
                                size: 16),
                            label: const Text(
                              'Reschedule / Free Slot',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              }).toList(),
            ),
    );
  }

  Widget _buildPastHistoryCard() {
    return _sectionCard(
      title: 'Past History',
      icon: Icons.history_rounded,
      trailing: TextButton(
        onPressed: () => _open('/patient/records'),
        child: const Text(
          'Records',
          style: TextStyle(
            color: AppColors.primaryBlue,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      child: _pastVisits.isEmpty
          ? Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Text(
                'Past doctor visits, diagnoses, and linked prescriptions will appear here.',
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12,
                ),
              ),
            )
          : Column(
              children: _pastVisits.take(5).map((visit) {
                final docRaw = (visit['doctor_name'] ?? 'Doctor').toString();
                final docLabel = MedicationReminder.formatDoctorName(docRaw);
                final rawDate = (visit['visit_date'] ??
                        visit['consultation_date'] ??
                        visit['created_at'] ??
                        '')
                    .toString();
                final parsed = DateTime.tryParse(rawDate);
                String dateFormatted;
                if (parsed != null) {
                  const months = [
                    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
                    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
                  ];
                  final local = parsed.toLocal();
                  final hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
                  final min = local.minute.toString().padLeft(2, '0');
                  final amPm = local.hour >= 12 ? 'PM' : 'AM';
                  dateFormatted =
                      '${local.day} ${months[local.month - 1]} ${local.year}, $hour12:$min $amPm';
                } else {
                  dateFormatted = rawDate.isNotEmpty ? rawDate : 'Previous Visit';
                }
                final condition = (visit['condition'] ??
                        visit['diagnosis'] ??
                        visit['chief_complaint'] ??
                        'Consultation')
                    .toString();
                final clinic =
                    (visit['clinic_name'] ?? 'CareFlow Clinic').toString();

                return Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: InkWell(
                    onTap: () => _open('/patient/prescriptions'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$docLabel — $dateFormatted ($condition)',
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '$clinic • Tap to view prescriptions & reports',
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
    );
  }



  void _openMedicationZoomViewer(Map<String, dynamic> med) {
    final name =
        (med['medicine_name'] ?? med['name'] ?? 'Prescribed Medicine')
            .toString();
    final dosage = (med['dosage'] ?? med['strength'] ?? '').toString().trim();
    final frequency =
        (med['frequency'] ?? med['schedule'] ?? 'Morning • Night')
            .toString()
            .trim();
    final mealTiming =
        (med['meal_timing'] ?? med['timing'] ?? 'After Food').toString().trim();
    final duration = (med['duration'] ?? '5 days').toString().trim();
    final doctor = (med['doctor_name'] ?? 'CareFlow Doctor').toString().trim();
    final dateStr =
        (med['start_date'] ?? med['created_at'] ?? '').toString().split('T').first;
    final instructions =
        (med['instructions'] ?? med['notes'] ?? 'Take on time with clean water.')
            .toString()
            .trim();

    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog.fullscreen(
        child: Scaffold(
          backgroundColor: AppColors.background,
          appBar: AppBar(
            title: Text(name),
            leading: IconButton(
              icon: const Icon(Icons.close_rounded),
              onPressed: () => Navigator.pop(ctx),
            ),
          ),
          body: InteractiveViewer(
            minScale: 0.8,
            maxScale: 4.0,
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Card(
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                      side: const BorderSide(color: AppColors.border),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const CircleAvatar(
                                backgroundColor: AppColors.lightGreen,
                                child: Icon(
                                  Icons.medication_rounded,
                                  color: AppColors.primaryGreen,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      dosage.isNotEmpty ? '$name • $dosage' : name,
                                      style: const TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    Text(
                                      'Pinch or scroll to zoom • ${doctor.isEmpty ? 'Added by You' : 'Prescribed by ${MedicationReminder.formatDoctorName(doctor)}'}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const Divider(height: 24),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              _medBadge(Icons.schedule_rounded, frequency,
                                  AppColors.lightBlue, AppColors.primaryBlue),
                              _medBadge(Icons.restaurant_rounded, mealTiming,
                                  AppColors.lightGreen, AppColors.primaryGreen),
                              _medBadge(Icons.calendar_today_rounded, duration,
                                  const Color(0xFFFFF7E6), const Color(0xFFB45309)),
                            ],
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'Simple Instructions',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            instructions,
                            style: const TextStyle(fontSize: 14, height: 1.45),
                          ),
                          if (dateStr.isNotEmpty) ...[
                            const SizedBox(height: 14),
                            Text(
                              'Issued on: $dateStr',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _medBadge(IconData icon, String label, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _markHomeDoseTaken(Map<String, dynamic> dose) async {
    final user = _safeSupabase?.auth.currentUser;
    if (user == null) {
      _open('/patient/medications/reminder');
      return;
    }
    try {
      await MedicationReminderRepository().markDoseTaken(
        logId: dose['log_id']?.toString(),
        reminderId: dose['reminder_id']?.toString(),
        patientId: user.id,
        medicineName: (dose['medicine_name'] ?? 'Medicine').toString(),
        dosage: dose['dosage']?.toString(),
        mealInstruction: dose['meal_instruction']?.toString(),
        scheduledAt:
            DateTime.tryParse((dose['scheduled_at'] ?? '').toString()),
      );
      if (mounted) {
        final nowIso = DateTime.now().toUtc().toIso8601String();
        setState(() {
          _todayDoses = _todayDoses.map((d) {
            if ((d['id'] ?? '').toString() == (dose['id'] ?? '').toString()) {
              return {...d, 'status': 'taken', 'taken_at': nowIso};
            }
            return d;
          }).toList();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF15803D),
            content: Text(
              'Marked ${dose['medicine_name'] ?? 'medicine'} as Taken.',
            ),
          ),
        );
      }
    } catch (_) {
      _open('/patient/medications/reminder');
    }
  }

  Widget _buildMedicationLoadingSkeleton() {
    return Column(
      key: const Key('home_medications_skeleton'),
      children: List.generate(
        2,
        (_) => Container(
          height: 62,
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(13),
          ),
        ),
      ),
    );
  }

  Widget _buildMedicationCard() {
    final nudgeText = MedicationReminder.buildHomeDoseNudge(
      activeTodayDoses: _todayDoses,
      hasActiveCourses: _activeMedications.isNotEmpty,
      nowOverride: widget.nowOverrideForTesting,
    );
    final nowIst = MedicationReminder.istNow(
      override: widget.nowOverrideForTesting,
    );

    return _sectionCard(
      title: 'Medications',
      icon: Icons.medication_outlined,
      trailing: TextButton(
        onPressed: () => _open('/patient/medications/reminder'),
        child: const Text(
          'View all',
          style: TextStyle(
            color: AppColors.primaryBlue,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      child: _medicationsLoading
          ? _buildMedicationLoadingSkeleton()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Smart upcoming-dose & meal nudge banner
                Container(
                  key: const Key('home_smart_dose_nudge'),
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFBFDBFE)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.alarm_rounded,
                        size: 18,
                        color: AppColors.primaryBlue,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          nudgeText,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF1E3A8A),
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Today's Medicine Status rows
                if (_todayDoses.isNotEmpty) ...[
                  const Text(
                    "Today's Medicine Status",
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ..._todayDoses.take(6).map((dose) {
                    final status =
                        (dose['status'] ?? 'pending').toString().toLowerCase();
                    final hhmm = (dose['time_hhmm'] ?? '09:30').toString();
                    final parsedTime = MedicationReminder.parseHhmm(hhmm);
                    final schedIst = DateTime(
                      nowIst.year,
                      nowIst.month,
                      nowIst.day,
                      parsedTime.hour,
                      parsedTime.minute,
                    );
                    final isTaken = status == 'taken';
                    final isMissed = status == 'missed' || status == 'not_taken';
                    final isUpcoming =
                        !isTaken && !isMissed && schedIst.isAfter(nowIst);

                    String statusLabel;
                    Color badgeBg;
                    Color badgeFg;
                    if (isTaken) {
                      final takenDt = DateTime.tryParse(
                        (dose['taken_at'] ?? '').toString(),
                      );
                      statusLabel = takenDt != null
                          ? 'Taken at ${MedicationReminder.formatIstTime12h(takenDt)}'
                          : 'Taken';
                      badgeBg = const Color(0xFFDCFCE7);
                      badgeFg = const Color(0xFF166534);
                    } else if (isMissed) {
                      statusLabel = 'Missed';
                      badgeBg = const Color(0xFFFEE2E2);
                      badgeFg = const Color(0xFF991B1B);
                    } else if (isUpcoming) {
                      statusLabel =
                          'Upcoming • ${MedicationReminder.formatTime12h(hhmm)}';
                      badgeBg = const Color(0xFFDBEAFE);
                      badgeFg = const Color(0xFF1D4ED8);
                    } else {
                      statusLabel =
                          'Pending • ${MedicationReminder.formatTime12h(hhmm)}';
                      badgeBg = const Color(0xFFFEF3C7);
                      badgeFg = const Color(0xFF92400E);
                    }

                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.background,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  (dose['medicine_name'] ?? 'Medicine')
                                      .toString(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: badgeBg,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    statusLabel,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: badgeFg,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (!isTaken)
                            TextButton(
                              onPressed: () => _markHomeDoseTaken(dose),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: const Text(
                                'Mark Taken',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF15803D),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  }),
                  const SizedBox(height: 8),
                ],

                if (_activeMedications.isEmpty)
                  InkWell(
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
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'No active medicines right now',
                                  style: TextStyle(
                                    color: AppColors.textPrimary,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  _completedCoursesCount > 0
                                      ? '$_completedCoursesCount completed course${_completedCoursesCount == 1 ? '' : 's'} saved in Past History.'
                                      : 'Doctor prescriptions and self-added reminders appear here.',
                                  style: const TextStyle(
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
                else
                  ..._activeMedications.map((med) {
                final name =
                    (med['medicine_name'] ?? med['name'] ?? 'Prescribed Medicine')
                        .toString();
                final dosage =
                    (med['dosage'] ?? med['strength'] ?? '').toString().trim();
                final schedule =
                    (med['frequency'] ?? med['scheduled_time'] ?? 'Morning • Night')
                        .toString()
                        .trim();
                final mealTiming =
                    (med['meal_timing'] ?? med['timing'] ?? 'After Food')
                        .toString()
                        .trim();
                final duration = (med['duration'] ?? '5 days').toString().trim();
                final doctor =
                    (med['doctor_name'] ?? '').toString().trim();
                final dateStr = (med['start_date'] ?? med['created_at'] ?? '')
                    .toString()
                    .split('T')
                    .first;
                final instructions =
                    (med['instructions'] ?? med['notes'] ?? 'Follow prescribed dose')
                        .toString()
                        .trim();

                return InkWell(
                  borderRadius: BorderRadius.circular(13),
                  onTap: () => _openMedicationZoomViewer(med),
                  child: Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.background,
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const CircleAvatar(
                              radius: 17,
                              backgroundColor: AppColors.white,
                              child: Icon(
                                Icons.medication_outlined,
                                color: AppColors.primaryGreen,
                                size: 18,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    dosage.isNotEmpty ? '$name • $dosage' : name,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  if (doctor.isNotEmpty || dateStr.isNotEmpty)
                                    Text(
                                      [
                                        if (doctor.isNotEmpty)
                                          MedicationReminder.formatDoctorName(
                                            doctor,
                                          ),
                                        if (dateStr.isNotEmpty) dateStr,
                                      ].join(' • '),
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const Icon(
                              Icons.zoom_in_rounded,
                              size: 18,
                              color: AppColors.primaryBlue,
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            _medBadge(Icons.schedule_rounded, schedule,
                                AppColors.lightBlue, AppColors.primaryBlue),
                            _medBadge(Icons.restaurant_rounded, mealTiming,
                                AppColors.lightGreen, AppColors.primaryGreen),
                            _medBadge(Icons.timelapse_rounded, duration,
                                AppColors.white, AppColors.textPrimary),
                          ],
                        ),
                        if (instructions.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            instructions,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              }),
              ],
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
                label: 'Reports',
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