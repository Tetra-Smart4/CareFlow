import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/color_tokens.dart';
import '../../../repositories/patient_repository.dart';
import '../../../services/queue_service.dart';
import '../../../services/realtime_service.dart';
import 'doctor_patient_action_helper.dart';

/// Centralized Patients Tab for doctors:
/// - Next Patient Queue (waiting count, Call/Treat Next, Open Queue)
/// - Quick access to New Consultation, Medical History & Prescriptions
/// - Search Patients (name, phone, booked symptoms/reason)
/// - Booked & visited patients list with `+` menu (Add Prescription,
///   Add Info / Vitals, Schedule Follow-up) and clinical sheet with "Treat Now".
class PatientListScreen extends StatefulWidget {
  final bool? initialLoadingForTesting;
  final List<Map<String, dynamic>>? initialPatientsForTesting;
  final int? initialQueueCountForTesting;
  final Map<String, dynamic>? initialNextQueuePatientForTesting;

  const PatientListScreen({
    super.key,
    this.initialLoadingForTesting,
    this.initialPatientsForTesting,
    this.initialQueueCountForTesting,
    this.initialNextQueuePatientForTesting,
  });

  @override
  State<PatientListScreen> createState() => _PatientListScreenState();
}

class _PatientListScreenState extends State<PatientListScreen> {
  final PatientRepository _repo = PatientRepository();
  final QueueService _queueService = QueueService();
  final RealtimeService _realtimeService = RealtimeService();
  final TextEditingController _searchController = TextEditingController();

  late bool _loading;
  bool _callingNext = false;
  String? _doctorId;
  List<Map<String, dynamic>> _patients = [];
  List<Map<String, dynamic>> _waitingQueue = [];
  Map<String, dynamic>? _nextQueuePatient;
  String _statusFilter = 'active'; // 'active' or 'in_consultation'

  StreamSubscription? _apptSub;
  StreamSubscription? _queueSub;

  @override
  void initState() {
    super.initState();
    _loading = widget.initialLoadingForTesting ?? true;
    _patients = widget.initialPatientsForTesting ?? [];
    if (widget.initialNextQueuePatientForTesting != null) {
      _nextQueuePatient = widget.initialNextQueuePatientForTesting;
    }
    if (widget.initialQueueCountForTesting != null &&
        widget.initialQueueCountForTesting! > 0) {
      _waitingQueue = List.generate(
        widget.initialQueueCountForTesting!,
        (i) => {'token_no': i + 1, 'status': 'WAITING'},
      );
    }
    if (widget.initialLoadingForTesting != false) {
      _fetch();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _apptSub?.cancel();
    _queueSub?.cancel();
    super.dispose();
  }

  Future<void> _fetch() async {
    if (mounted) setState(() => _loading = true);

    String? doctorId;
    try {
      doctorId = Supabase.instance.client.auth.currentUser?.id;
    } catch (_) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    if (doctorId == null || doctorId.isEmpty) {
      if (mounted) {
        setState(() {
          _patients = [];
          _waitingQueue = [];
          _nextQueuePatient = null;
          _loading = false;
        });
      }
      return;
    }

    _doctorId = doctorId;
    _subscribeRealtime(doctorId);

    try {
      final results = await Future.wait([
        _repo.listForDoctor(doctorId),
        _queueService.load(doctorId: doctorId).catchError((_) => <Map<String, dynamic>>[]),
      ]);

      final fetchedPatients = results[0];
      final queueAll = results[1];
      final waiting = queueAll
          .where((q) {
            final st = (q['status'] ?? '').toString().toUpperCase();
            return st == 'WAITING' || st == 'CALLED' || st == 'IN_CONSULTATION';
          })
          .toList();

      if (mounted) {
        setState(() {
          _patients = fetchedPatients;
          _waitingQueue = waiting;
          _nextQueuePatient = waiting.isNotEmpty ? waiting.first : null;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _subscribeRealtime(String doctorId) {
    try {
      _apptSub ??= _realtimeService.watchDoctorAppointments(doctorId).listen((_) {
        if (mounted) _fetchSilently();
      });
      _queueSub ??= _realtimeService.watchQueue(doctorId).listen((_) {
        if (mounted) _fetchSilently();
      });
    } catch (_) {}
  }

  Future<void> _fetchSilently() async {
    final did = _doctorId;
    if (did == null || did.isEmpty) return;
    try {
      final results = await Future.wait([
        _repo.listForDoctor(did),
        _queueService.load(doctorId: did).catchError((_) => <Map<String, dynamic>>[]),
      ]);
      final queueAll = results[1];
      final waiting = queueAll
          .where((q) {
            final st = (q['status'] ?? '').toString().toUpperCase();
            return st == 'WAITING' || st == 'CALLED' || st == 'IN_CONSULTATION';
          })
          .toList();
      if (mounted) {
        setState(() {
          _patients = results[0];
          _waitingQueue = waiting;
          _nextQueuePatient = waiting.isNotEmpty ? waiting.first : null;
        });
      }
    } catch (_) {}
  }

  Future<void> _callAndTreatNextPatient() async {
    if (_callingNext) return;
    final did = _doctorId;
    if (did == null || did.isEmpty) {
      Navigator.pushNamed(context, '/doctor/queue');
      return;
    }

    setState(() => _callingNext = true);
    try {
      final next = await _queueService.callNextPatient(did);
      if (!mounted) return;
      if (next == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No waiting patients in queue right now.')),
        );
      } else {
        final pid = (next['patient_id'] ?? '').toString();
        final match = _patients.firstWhere(
          (p) => p['id']?.toString() == pid || p['patient_id']?.toString() == pid,
          orElse: () => next,
        );
        await showDoctorPatientClinicalSheet(
          context: context,
          patientOrAppt: {
            ...match,
            ...next,
            'patient_id': pid,
            'queue_id': next['id']?.toString() ?? match['latest_queue_id'],
          },
          onUpdated: _fetchSilently,
        );
      }
      await _fetchSilently();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Queue notice: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _callingNext = false);
    }
  }

  List<Map<String, dynamic>> get _filteredPatients {
    final q = _searchController.text.trim().toLowerCase();
    return _patients.where((p) {
      final status = (p['latest_status'] ?? 'confirmed').toString().toLowerCase();
      // Strictly hide completed, cancelled, and rejected patients so doctors
      // only access patients with an active appointment or queue session.
      if (!PatientRepository.isActiveAppointmentStatus(status) &&
          !PatientRepository.isActiveQueueStatus(status)) {
        return false;
      }
      if (_statusFilter == 'in_consultation' &&
          status != 'in_consultation' &&
          status != 'in_progress' &&
          status != 'called') {
        return false;
      }

      if (q.isEmpty) return true;
      final name = (p['full_name'] ?? '').toString().toLowerCase();
      final phone = (p['phone'] ?? '').toString().toLowerCase();
      final email = (p['email'] ?? '').toString().toLowerCase();
      final reason = (p['latest_reason'] ?? '').toString().toLowerCase();
      return name.contains(q) ||
          phone.contains(q) ||
          email.contains(q) ||
          reason.contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredPatients;
    final waitingCount = _waitingQueue.length;
    final nextName = (_nextQueuePatient?['patient_name'] ?? '').toString().trim();
    final nextToken = _nextQueuePatient?['token_no'];

    return Scaffold(
      backgroundColor: ColorTokens.background,
      appBar: AppBar(
        title: const Text('Patients & Workflows'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loading ? null : _fetch,
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: RefreshIndicator(
              onRefresh: _fetch,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                children: [
                  // 1. Next Patient Queue Card
                  Container(
                    key: const Key('patients_next_queue_card'),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF0D47A1), Color(0xFF1976D2)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: [
                        BoxShadow(
                          color: ColorTokens.primaryBlue.withValues(alpha: 0.2),
                          blurRadius: 10,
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
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Icon(
                                Icons.people_alt_rounded,
                                color: Colors.white,
                                size: 24,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Next Patient Queue',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    waitingCount > 0
                                        ? '$waitingCount in queue${nextName.isNotEmpty ? ' • Up next: ${nextToken != null ? '#$nextToken ' : ''}$nextName' : ''}'
                                        : 'No patients waiting in live queue',
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton.icon(
                                onPressed:
                                    _callingNext ? null : _callAndTreatNextPatient,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  foregroundColor: ColorTokens.primaryBlue,
                                  elevation: 0,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                icon: _callingNext
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.play_arrow_rounded, size: 18),
                                label: const FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    'Call Next',
                                    style: TextStyle(fontWeight: FontWeight.w800),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () =>
                                    Navigator.pushNamed(context, '/doctor/queue'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  side: const BorderSide(color: Colors.white60),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                icon: const Icon(Icons.format_list_numbered_rounded,
                                    size: 17),
                                label: const FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    'Open Queue',
                                    style: TextStyle(fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // 2. Centralized Clinical Actions Strip
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _WorkflowActionChip(
                        icon: Icons.medical_information_rounded,
                        label: 'New Consultation',
                        color: ColorTokens.primaryBlue,
                        onTap: () => Navigator.pushNamed(
                          context,
                          '/doctor/consultation',
                        ).then((_) => _fetch()),
                      ),
                      _WorkflowActionChip(
                        icon: Icons.history_rounded,
                        label: 'Medical History',
                        color: ColorTokens.navy,
                        onTap: () => Navigator.pushNamed(
                          context,
                          '/doctor/medical-history',
                        ),
                      ),
                      _WorkflowActionChip(
                        icon: Icons.receipt_long_rounded,
                        label: 'Prescriptions',
                        color: ColorTokens.careGreen,
                        onTap: () => Navigator.pushNamed(
                          context,
                          '/doctor/prescriptions',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // 3. Search Patients
                  TextField(
                    key: const Key('doctor_patient_search_field'),
                    controller: _searchController,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: Colors.white,
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              onPressed: () {
                                _searchController.clear();
                                setState(() {});
                              },
                              icon: const Icon(Icons.close_rounded),
                            )
                          : null,
                      hintText: 'Search patients by name, phone, or symptoms...',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: ColorTokens.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: ColorTokens.border),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Active Consultation Filter Chips (completed records excluded)
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _FilterPill(
                          label: 'Booked / Active',
                          selected: _statusFilter == 'active',
                          onTap: () => setState(() => _statusFilter = 'active'),
                        ),
                        const SizedBox(width: 8),
                        _FilterPill(
                          label: 'In Consultation',
                          selected: _statusFilter == 'in_consultation',
                          onTap: () => setState(
                            () => _statusFilter = 'in_consultation',
                          ),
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
                  else if (filtered.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(28),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: ColorTokens.border),
                      ),
                      child: const Column(
                        children: [
                          Icon(
                            Icons.person_search_outlined,
                            size: 48,
                            color: ColorTokens.muted,
                          ),
                          SizedBox(height: 12),
                          Text(
                            'No Patients Found',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: ColorTokens.darkNavy,
                            ),
                          ),
                          SizedBox(height: 6),
                          Text(
                            'Patients who book appointments or consult with you will appear here automatically.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              color: ColorTokens.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    ...filtered.map((p) {
                      final pid = (p['patient_id'] ?? p['id'] ?? '').toString();
                      final name = (p['full_name'] ?? 'Patient').toString();
                      final phone = (p['phone'] ?? '').toString().trim();
                      final reason = (p['latest_reason'] ?? '').toString().trim();
                      final apptDate =
                          (p['latest_appointment_date'] ?? '').toString().trim();
                      final apptTime =
                          (p['latest_appointment_time'] ?? '').toString().trim();
                      final clinicId = (p['clinic_id'] ?? '').toString().trim();
                      final apptId =
                          (p['latest_appointment_id'] ?? '').toString().trim();
                      final status =
                          (p['latest_status'] ?? 'confirmed').toString();
                      final style = _patientBadgeStyle(status);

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
                            patientOrAppt: p,
                            onUpdated: _fetch,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                CircleAvatar(
                                  radius: 22,
                                  backgroundColor: ColorTokens.lightBlue,
                                  child: Text(
                                    name.isNotEmpty
                                        ? name[0].toUpperCase()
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
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              name,
                                              style: const TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w800,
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
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w700,
                                                color: style.color,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (reason.isNotEmpty) ...[
                                        const SizedBox(height: 5),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: ColorTokens.lightWarning,
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            'Symptoms: $reason',
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                              color: ColorTokens.darkNavy,
                                            ),
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: 4),
                                      if (phone.isNotEmpty ||
                                          apptDate.isNotEmpty)
                                        Text(
                                          [
                                            if (phone.isNotEmpty) phone,
                                            if (apptDate.isNotEmpty)
                                              [
                                                apptDate,
                                                if (apptTime.isNotEmpty) apptTime,
                                              ].join(' '),
                                          ].join(' • '),
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: ColorTokens.textSecondary,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  key: Key('doctor_patient_plus_btn_$pid'),
                                  tooltip:
                                      'Add Prescription, Vitals or Follow-up',
                                  onPressed: () => showDoctorPatientPlusMenu(
                                    context: context,
                                    patientId: pid,
                                    patientName: name,
                                    clinicId:
                                        clinicId.isEmpty ? null : clinicId,
                                    appointmentId:
                                        apptId.isEmpty ? null : apptId,
                                    onSaved: _fetch,
                                  ),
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

class _WorkflowActionChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _WorkflowActionChip({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      avatar: Icon(icon, size: 17, color: color),
      label: Text(
        label,
        style: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: ColorTokens.darkNavy,
        ),
      ),
      backgroundColor: Colors.white,
      side: const BorderSide(color: ColorTokens.border),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      onPressed: onTap,
    );
  }
}

class _FilterPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: selected ? Colors.white : ColorTokens.darkNavy,
        ),
      ),
      selected: selected,
      selectedColor: ColorTokens.primaryBlue,
      backgroundColor: Colors.white,
      side: BorderSide(
        color: selected ? ColorTokens.primaryBlue : ColorTokens.border,
      ),
      onSelected: (_) => onTap(),
    );
  }
}

({String label, Color color, Color bg}) _patientBadgeStyle(String raw) {
  final lower = raw.trim().toLowerCase();
  if (lower == 'completed' || lower == 'visited') {
    return (
      label: 'Completed',
      color: ColorTokens.careGreen,
      bg: ColorTokens.lightGreen,
    );
  }
  if (lower == 'in_consultation' || lower == 'called') {
    return (
      label: 'In Consultation',
      color: ColorTokens.primaryBlue,
      bg: ColorTokens.lightBlue,
    );
  }
  if (lower == 'checked_in' || lower == 'waiting') {
    return (
      label: 'Checked In',
      color: ColorTokens.warning,
      bg: ColorTokens.lightWarning,
    );
  }
  return (
    label: 'Booked',
    color: ColorTokens.primaryBlue,
    bg: ColorTokens.lightBlue,
  );
}
