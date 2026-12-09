import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/color_tokens.dart';
import '../../../repositories/clinic_repository.dart';
import '../../../repositories/doctor_repository.dart';
import 'clinic_patient_record_screen.dart';
import 'patient_action_helper.dart';

class PatientManagementScreen extends StatefulWidget {
  final bool? initialLoadingForTesting;
  final List<Map<String, dynamic>>? initialPatientsForTesting;

  const PatientManagementScreen({
    super.key,
    this.initialLoadingForTesting,
    this.initialPatientsForTesting,
  });

  @override
  State<PatientManagementScreen> createState() =>
      _PatientManagementScreenState();
}

class _PatientManagementScreenState extends State<PatientManagementScreen> {
  final _clinicRepo = ClinicRepository();
  final _doctorRepo = DoctorRepository();
  final _searchController = TextEditingController();

  late bool _loading;
  String? _error;
  String? _clinicId;
  List<Map<String, dynamic>> _patients = [];
  List<Map<String, dynamic>> _clinicDoctors = [];
  String _statusFilter = 'all'; // 'all', 'completed', 'active'

  @override
  void initState() {
    super.initState();
    _loading = widget.initialLoadingForTesting ?? true;
    _patients = widget.initialPatientsForTesting ?? [];
    if (widget.initialLoadingForTesting != false) {
      _loadPatients();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadPatients() async {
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

      if (clinicId == null) {
        if (mounted) {
          setState(() {
            _patients = [];
            _loading = false;
          });
        }
        return;
      }

      // Load clinic doctors in parallel for quick prescription/visit attribution
      try {
        _clinicDoctors = await _doctorRepo.getByClinic(clinicId);
      } catch (_) {}

      List<Map<String, dynamic>> basePatients = [];
      try {
        final rpcData = await client.rpc(
          'careflow_get_clinic_patients',
          params: {'p_clinic_id': clinicId},
        );
        if (rpcData is List) {
          basePatients = List<Map<String, dynamic>>.from(rpcData);
        }
      } catch (_) {}

      // Fetch clinic appointments to resolve latest visit status clearly
      List<Map<String, dynamic>> appts = [];
      try {
        final rawAppts = await client
            .from('careflow_appointments')
            .select('id, patient_id, status, appointment_date, appointment_time, created_at')
            .eq('clinic_id', clinicId)
            .order('appointment_date', ascending: false)
            .order('created_at', ascending: false);
        appts = List<Map<String, dynamic>>.from(rawAppts);
      } catch (_) {}

      // Also gather patients from consultations if not yet in basePatients
      final extraPatientIds = <String>{};
      try {
        final consults = await client
            .from('careflow_consultations')
            .select('patient_id, consultation_date, created_at')
            .eq('clinic_id', clinicId)
            .order('created_at', ascending: false);
        for (final c in consults) {
          final pid = c['patient_id']?.toString() ?? '';
          if (pid.isNotEmpty) extraPatientIds.add(pid);
        }
      } catch (_) {}

      final latestStatusByPid = <String, String>{};
      final latestDateByPid = <String, String>{};
      final countByPid = <String, int>{};

      for (final a in appts) {
        final pid = a['patient_id']?.toString() ?? '';
        if (pid.isEmpty) continue;
        countByPid[pid] = (countByPid[pid] ?? 0) + 1;
        latestStatusByPid.putIfAbsent(
          pid,
          () => (a['status'] ?? 'confirmed').toString().toLowerCase(),
        );
        latestDateByPid.putIfAbsent(
          pid,
          () => (a['appointment_date'] ?? '').toString(),
        );
      }

      if (basePatients.isEmpty) {
        final fallbackIds = {
          ...appts.map((a) => a['patient_id']?.toString()).whereType<String>(),
          ...extraPatientIds,
        }.toList();

        if (fallbackIds.isNotEmpty) {
          final rawProfiles = await client
              .from('profiles')
              .select()
              .inFilter('id', fallbackIds);
          basePatients = List<Map<String, dynamic>>.from(rawProfiles);
        }
      } else {
        final existingIds =
            basePatients.map((p) => p['id']?.toString() ?? '').toSet();
        final missingIds =
            extraPatientIds.where((id) => !existingIds.contains(id)).toList();
        if (missingIds.isNotEmpty) {
          try {
            final extraProfiles = await client
                .from('profiles')
                .select()
                .inFilter('id', missingIds);
            basePatients.addAll(List<Map<String, dynamic>>.from(extraProfiles));
          } catch (_) {}
        }
      }

      final enriched = basePatients.map((raw) {
        final p = Map<String, dynamic>.from(raw);
        final pid = p['id']?.toString() ?? '';
        final status = p['latest_status']?.toString() ??
            latestStatusByPid[pid] ??
            (extraPatientIds.contains(pid) ? 'completed' : 'visited');
        p['latest_status'] = status.toLowerCase();
        p['total_appointments'] ??= countByPid[pid];
        p['last_appointment_date'] ??= latestDateByPid[pid];
        return p;
      }).toList();

      if (mounted) {
        setState(() {
          _patients = enriched;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Unable to load clinic patients: $e';
        });
      }
    }
  }

  List<Map<String, dynamic>> get _filteredPatients {
    final q = _searchController.text.trim().toLowerCase();
    return _patients.where((p) {
      final name = (p['full_name'] ?? '').toString().toLowerCase();
      final phone = (p['phone'] ?? '').toString().toLowerCase();
      final email = (p['email'] ?? '').toString().toLowerCase();
      final matchesSearch = q.isEmpty ||
          name.contains(q) ||
          phone.contains(q) ||
          email.contains(q);
      if (!matchesSearch) return false;

      final status = (p['latest_status'] ?? 'visited').toString().toLowerCase();
      if (_statusFilter == 'completed') {
        return status == 'completed' || status == 'visited';
      }
      if (_statusFilter == 'active') {
        return status == 'in_consultation' ||
            status == 'checked_in' ||
            status == 'waiting' ||
            status == 'called' ||
            status == 'confirmed';
      }
      return true;
    }).toList();
  }

  ({String label, Color color, Color bg}) _statusStyle(String rawStatus) {
    switch (rawStatus.toLowerCase()) {
      case 'completed':
        return (
          label: 'Completed',
          color: ColorTokens.careGreen,
          bg: ColorTokens.lightGreen,
        );
      case 'visited':
        return (
          label: 'Visited',
          color: ColorTokens.careGreen,
          bg: ColorTokens.lightGreen,
        );
      case 'in_consultation':
        return (
          label: 'In Consultation',
          color: ColorTokens.primaryBlue,
          bg: ColorTokens.lightBlue,
        );
      case 'checked_in':
      case 'waiting':
      case 'called':
        return (
          label: 'Checked In',
          color: ColorTokens.warning,
          bg: ColorTokens.lightWarning,
        );
      case 'cancelled':
      case 'no_show':
        return (
          label: rawStatus == 'no_show' ? 'No Show' : 'Cancelled',
          color: ColorTokens.error,
          bg: ColorTokens.error.withValues(alpha: 0.12),
        );
      default:
        return (
          label: 'Scheduled',
          color: ColorTokens.primaryBlue,
          bg: ColorTokens.lightBlue,
        );
    }
  }

  void _openPlusMenuForPatient(Map<String, dynamic> p) {
    final pid = p['id']?.toString() ?? '';
    if (pid.isEmpty) return;
    final name = (p['full_name'] ?? 'Patient').toString();
    showPatientPlusActionMenu(
      context: context,
      patientId: pid,
      patientName: name,
      clinicId: _clinicId,
      clinicDoctors: _clinicDoctors,
      onSaved: _loadPatients,
    );
  }

  void _openPatientDetailSheet(Map<String, dynamic> p) {
    final pid = p['id']?.toString() ?? '';
    if (pid.isEmpty) return;
    final name = (p['full_name'] ?? 'Patient').toString();
    final phone = (p['phone'] ?? '').toString();
    final email = (p['email'] ?? '').toString();
    final gender = (p['gender'] ?? '').toString();
    final age = p['age'];
    final status = (p['latest_status'] ?? 'visited').toString();
    final style = _statusStyle(status);
    final apptCount = p['total_appointments'];
    final lastDate = p['last_appointment_date'];

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: ColorTokens.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  CircleAvatar(
                    radius: 26,
                    backgroundColor: ColorTokens.lightGreen,
                    child: Text(
                      name.isNotEmpty ? name[0].toUpperCase() : 'P',
                      style: const TextStyle(
                        color: ColorTokens.careGreen,
                        fontWeight: FontWeight.w800,
                        fontSize: 18,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: ColorTokens.darkNavy,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: style.bg,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            style.label,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: style.color,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: Key('detail_sheet_plus_btn_$pid'),
                    tooltip: 'Add Report, Prescription or Notes',
                    onPressed: () {
                      Navigator.pop(sheetCtx);
                      _openPlusMenuForPatient(p);
                    },
                    icon: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: const BoxDecoration(
                        color: ColorTokens.primaryBlue,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.add_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Divider(height: 1, color: ColorTokens.border),
              const SizedBox(height: 12),
              if (phone.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    'Phone: $phone',
                    style: const TextStyle(
                      fontSize: 13.5,
                      color: ColorTokens.darkNavy,
                    ),
                  ),
                ),
              if (email.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    'Email: $email',
                    style: const TextStyle(
                      fontSize: 13.5,
                      color: ColorTokens.textSecondary,
                    ),
                  ),
                ),
              if (gender.isNotEmpty || age != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    [if (gender.isNotEmpty) gender, if (age != null) '$age yrs']
                        .join(' • '),
                    style: const TextStyle(
                      fontSize: 13,
                      color: ColorTokens.textSecondary,
                    ),
                  ),
                ),
              if (apptCount != null || lastDate != null)
                Text(
                  'Visits: ${apptCount ?? 1} • Last visit: ${lastDate ?? 'Recent'}',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: ColorTokens.primaryBlue,
                  ),
                ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(sheetCtx);
                        _openPlusMenuForPatient(p);
                      },
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Add Report / Rx / Notes'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ElevatedButton.icon(
                onPressed: () {
                  Navigator.pop(sheetCtx);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ClinicPatientRecordScreen(
                        patientId: pid,
                        initialPatientName: name,
                        initialPatientPhone: phone,
                      ),
                    ),
                  ).then((_) => _loadPatients());
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: ColorTokens.primaryBlue,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                icon: const Icon(Icons.folder_shared_outlined, size: 18),
                label: const Text('Open Full Clinical Record'),
              ),
            ],
          ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredPatients;

    return Scaffold(
      backgroundColor: ColorTokens.background,
      appBar: AppBar(
        title: const Text('Clinic Patient Directory'),
        actions: [
          IconButton(
            onPressed: () =>
                Navigator.pushNamed(context, '/clinic/patients/find'),
            icon: const Icon(Icons.person_search_rounded),
            tooltip: 'Find Registered Patient',
          ),
          IconButton(
            onPressed: _loading ? null : _loadPatients,
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh',
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: RefreshIndicator(
              onRefresh: _loadPatients,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  TextField(
                    controller: _searchController,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search_rounded),
                      hintText: 'Search patients by name, phone, or email',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear_rounded),
                              onPressed: () {
                                _searchController.clear();
                                setState(() {});
                              },
                            )
                          : null,
                    ),
                  ),
                  const SizedBox(height: 10),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ChoiceChip(
                          label: Text('All (${_patients.length})'),
                          selected: _statusFilter == 'all',
                          onSelected: (_) =>
                              setState(() => _statusFilter = 'all'),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: const Text('Completed / Visited'),
                          selected: _statusFilter == 'completed',
                          onSelected: (_) =>
                              setState(() => _statusFilter = 'completed'),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: const Text('Active / Upcoming'),
                          selected: _statusFilter == 'active',
                          onSelected: (_) =>
                              setState(() => _statusFilter = 'active'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (_loading)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 40),
                        child: CircularProgressIndicator(),
                      ),
                    )
                  else if (_error != null)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: Column(
                          children: [
                            const Icon(
                              Icons.error_outline,
                              size: 48,
                              color: ColorTokens.error,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              _error!,
                              style: const TextStyle(color: ColorTokens.muted),
                            ),
                            const SizedBox(height: 16),
                            ElevatedButton(
                              onPressed: _loadPatients,
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      ),
                    )
                  else if (filtered.isEmpty)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          vertical: 60,
                          horizontal: 24,
                        ),
                        child: Column(
                          children: [
                            Icon(
                              Icons.people_outline,
                              size: 54,
                              color: ColorTokens.muted,
                            ),
                            SizedBox(height: 16),
                            Text(
                              'No Clinic Patients Found',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 16,
                                color: ColorTokens.darkNavy,
                              ),
                            ),
                            SizedBox(height: 8),
                            Text(
                              'Completed and visited clinic patients will appear here with quick actions to add reports, prescriptions, and notes.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                color: ColorTokens.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    ...filtered.map((p) {
                      final pid = p['id']?.toString() ?? '';
                      final name = (p['full_name'] ?? 'Patient').toString();
                      final phone = (p['phone'] ?? '').toString();
                      final email = (p['email'] ?? '').toString();
                      final gender = (p['gender'] ?? '').toString();
                      final age = p['age'];
                      final apptCount = p['total_appointments'];
                      final lastDate = p['last_appointment_date'];
                      final status =
                          (p['latest_status'] ?? 'visited').toString();
                      final style = _statusStyle(status);

                      return Card(
                        margin: const EdgeInsets.only(bottom: 12),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: const BorderSide(color: ColorTokens.border),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => _openPatientDetailSheet(p),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                CircleAvatar(
                                  radius: 22,
                                  backgroundColor: ColorTokens.lightGreen,
                                  child: Text(
                                    name.isNotEmpty
                                        ? name[0].toUpperCase()
                                        : 'P',
                                    style: const TextStyle(
                                      color: ColorTokens.careGreen,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 16,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              name,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w800,
                                                fontSize: 15,
                                                color: ColorTokens.darkNavy,
                                              ),
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: style.bg,
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              style.label,
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: style.color,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      if (phone.isNotEmpty)
                                        Text(
                                          'Phone: $phone',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: ColorTokens.textSecondary,
                                          ),
                                        ),
                                      if (email.isNotEmpty)
                                        Text(
                                          'Email: $email',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: ColorTokens.textSecondary,
                                          ),
                                        ),
                                      if (gender.isNotEmpty || age != null)
                                        Text(
                                          [
                                            if (gender.isNotEmpty) gender,
                                            if (age != null) '$age yrs',
                                          ].join(', '),
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: ColorTokens.textMuted,
                                          ),
                                        ),
                                      if (apptCount != null || lastDate != null)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(top: 6),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: ColorTokens.lightBlue,
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              '${apptCount ?? 1} Visit(s) • Last: ${lastDate ?? 'Recent'}',
                                              style: const TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                color: ColorTokens.primaryBlue,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  key: Key('patient_plus_btn_$pid'),
                                  tooltip: 'Add Report, Prescription or Notes',
                                  onPressed: () => _openPlusMenuForPatient(p),
                                  icon: Container(
                                    width: 34,
                                    height: 34,
                                    decoration: const BoxDecoration(
                                      color: ColorTokens.primaryBlue,
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      Icons.add_rounded,
                                      color: Colors.white,
                                      size: 20,
                                    ),
                                  ),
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
