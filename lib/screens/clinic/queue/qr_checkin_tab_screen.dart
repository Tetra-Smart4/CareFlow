import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/color_tokens.dart';
import '../../../repositories/appointment_repository.dart';
import '../../../repositories/clinic_repository.dart';
import '../../../repositories/doctor_repository.dart';
import '../../../repositories/queue_repository.dart';
import 'scanner_screen.dart';

/// Shared helper to scan a patient QR code and check them in atomically.
Future<void> launchQrScannerAndCheckIn({
  required BuildContext context,
  required String? clinicId,
  VoidCallback? onCheckedIn,
  VoidCallback? onViewQueue,
}) async {
  final scannedCode = await Navigator.push<String>(
    context,
    MaterialPageRoute(builder: (_) => const ScannerScreen()),
  );

  if (scannedCode == null || scannedCode.trim().isEmpty || !context.mounted) {
    return;
  }

  await processQrTokenCheckIn(
    context: context,
    qrToken: scannedCode.trim(),
    clinicId: clinicId,
    onCheckedIn: onCheckedIn,
    onViewQueue: onViewQueue,
  );
}

String _extractCleanQrToken(String raw) {
  final trimmed = raw.trim();
  final uuidRegex = RegExp(
    r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}',
  );
  final match = uuidRegex.firstMatch(trimmed);
  if (match != null) return match.group(0)!;
  return trimmed;
}

/// Processes a scanned or pasted QR token against `careflow_clinic_scan_qr`.
Future<void> processQrTokenCheckIn({
  required BuildContext context,
  required String qrToken,
  required String? clinicId,
  VoidCallback? onCheckedIn,
  VoidCallback? onViewQueue,
}) async {
  if (clinicId == null || clinicId.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Clinic session not verified. Please reload.'),
        backgroundColor: ColorTokens.warning,
      ),
    );
    return;
  }

  try {
    final result = await QueueRepository().checkIn({
      'qr_token': _extractCleanQrToken(qrToken),
      'clinic_id': clinicId,
    });

    if (!context.mounted) return;

    if (result['success'] == true) {
      final token = result['token_number'] ?? result['token'] ?? 1;
      final patientName = result['patient_name']?.toString() ?? 'Patient';
      onCheckedIn?.call();

      await showCheckInTokenDialog(
        context: context,
        patientName: patientName,
        token: token,
        onViewQueue: onViewQueue,
      );
    } else {
      final message = result['message']?.toString() ?? 'Unable to validate QR token.';
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.error_outline_rounded, color: ColorTokens.error, size: 28),
              SizedBox(width: 10),
              Expanded(child: Text('Check-In Notice')),
            ],
          ),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                showManualCheckInSheet(
                  context,
                  clinicId: clinicId,
                  onCheckedIn: onCheckedIn,
                  onViewQueue: onViewQueue,
                );
              },
              child: const Text('Manual Entry'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('QR validation error: $e'),
          backgroundColor: ColorTokens.error,
        ),
      );
    }
  }
}

/// Shows assigned token confirmation dialog after check-in.
Future<void> showCheckInTokenDialog({
  required BuildContext context,
  required String patientName,
  required dynamic token,
  VoidCallback? onViewQueue,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Row(
        children: [
          Icon(Icons.check_circle_rounded, color: ColorTokens.careGreen, size: 28),
          SizedBox(width: 10),
          Expanded(child: Text('Check-In Successful')),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Patient: $patientName',
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: ColorTokens.lightGreen,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Assigned Token:',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                ),
                Text(
                  '#$token',
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    color: ColorTokens.careGreen,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Patient marked as checked-in and added to today\'s live token queue.',
            style: TextStyle(fontSize: 13, color: ColorTokens.muted),
          ),
        ],
      ),
      actions: [
        if (onViewQueue != null)
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              onViewQueue();
            },
            child: const Text('View Queue'),
          ),
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Done'),
        ),
      ],
    ),
  );
}

/// Opens a fast modal bottom sheet for direct Manual Patient Check-In (phone/ID/name).
Future<void> showManualCheckInSheet(
  BuildContext context, {
  String? clinicId,
  VoidCallback? onCheckedIn,
  VoidCallback? onViewQueue,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: ColorTokens.background,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (sheetCtx) => DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.55,
      maxChildSize: 0.95,
      expand: false,
      builder: (_, scrollCtrl) => Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: ColorTokens.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Manual Patient Check-In',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: ColorTokens.darkNavy,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(sheetCtx),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: ColorTokens.border),
          Expanded(
            child: ManualPatientCheckInPanel(
              clinicId: clinicId,
              scrollController: scrollCtrl,
              onCheckedIn: () {
                onCheckedIn?.call();
              },
              onViewQueue: onViewQueue == null
                  ? null
                  : () {
                      Navigator.pop(sheetCtx);
                      onViewQueue();
                    },
            ),
          ),
        ],
      ),
    ),
  );
}

/// Tab 2 â€” Dedicated Fast QR Scanner + Manual Patient Check-In Screen.
class ClinicQrCheckInScreen extends StatefulWidget {
  final VoidCallback? onViewQueue;
  final VoidCallback? onCheckedIn;

  const ClinicQrCheckInScreen({
    super.key,
    this.onViewQueue,
    this.onCheckedIn,
  });

  @override
  State<ClinicQrCheckInScreen> createState() => _ClinicQrCheckInScreenState();
}

class _ClinicQrCheckInScreenState extends State<ClinicQrCheckInScreen> {
  final _clinicRepo = ClinicRepository();
  final _tokenController = TextEditingController();
  final _manualKey = GlobalKey<_ManualPatientCheckInPanelState>();

  String? _clinicId;
  bool _showTokenEntry = false;

  @override
  void initState() {
    super.initState();
    _resolveClinic();
  }

  @override
  void dispose() {
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _resolveClinic() async {
    try {
      final user = Supabase.instance.client.auth.currentUser;
      final cid = await _clinicRepo.getCurrentUserClinicId() ?? user?.id;
      if (mounted) setState(() => _clinicId = cid);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ColorTokens.background,
      appBar: AppBar(
        title: const Text('QR & Manual Check-In'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: () => _manualKey.currentState?.reload(),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
              children: [
                // Fast QR Scanner Card
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF0D47A1), Color(0xFF1976D2)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [
                      BoxShadow(
                        color: ColorTokens.primaryBlue.withValues(alpha: 0.22),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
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
                                  'Fast QR Scanner',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.white,
                                  ),
                                ),
                                SizedBox(height: 2),
                                Text(
                                  'Scan patient appointment pass for instant token check-in',
                                  style: TextStyle(fontSize: 12, color: Colors.white70),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: () => launchQrScannerAndCheckIn(
                                context: context,
                                clinicId: _clinicId,
                                onCheckedIn: () {
                                  _manualKey.currentState?.reload();
                                  widget.onCheckedIn?.call();
                                },
                                onViewQueue: widget.onViewQueue,
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: ColorTokens.primaryBlue,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                padding: const EdgeInsets.symmetric(vertical: 12),
                              ),
                              icon: const Icon(Icons.camera_alt_outlined, size: 19),
                              label: const Text(
                                'Scan Patient QR',
                                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: () =>
                                setState(() => _showTokenEntry = !_showTokenEntry),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Colors.white60),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                            ),
                            icon: const Icon(Icons.keyboard_rounded, size: 18),
                            label: const Text('QR Token'),
                          ),
                        ],
                      ),
                      if (_showTokenEntry) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _tokenController,
                                style: const TextStyle(color: ColorTokens.darkNavy),
                                decoration: InputDecoration(
                                  hintText: 'Paste or enter QR token...',
                                  filled: true,
                                  fillColor: Colors.white,
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 11,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: BorderSide.none,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            ElevatedButton(
                              onPressed: () async {
                                final code = _tokenController.text.trim();
                                if (code.isEmpty) return;
                                await processQrTokenCheckIn(
                                  context: context,
                                  qrToken: code,
                                  clinicId: _clinicId,
                                  onCheckedIn: () {
                                    _tokenController.clear();
                                    _manualKey.currentState?.reload();
                                    widget.onCheckedIn?.call();
                                  },
                                  onViewQueue: widget.onViewQueue,
                                );
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: ColorTokens.careGreen,
                                foregroundColor: Colors.white,
                              ),
                              child: const Text('Verify'),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 18),

                // Manual Patient Check-In Section
                ManualPatientCheckInPanel(
                  key: _manualKey,
                  clinicId: _clinicId,
                  shrinkWrap: true,
                  onCheckedIn: widget.onCheckedIn,
                  onViewQueue: widget.onViewQueue,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Reusable Manual Patient Check-In panel supporting direct Phone / ID / Name lookup
/// across today's confirmed appointments and registered CareFlow walk-in patients.
class ManualPatientCheckInPanel extends StatefulWidget {
  final String? clinicId;
  final ScrollController? scrollController;
  final bool shrinkWrap;
  final VoidCallback? onCheckedIn;
  final VoidCallback? onViewQueue;

  const ManualPatientCheckInPanel({
    super.key,
    this.clinicId,
    this.scrollController,
    this.shrinkWrap = false,
    this.onCheckedIn,
    this.onViewQueue,
  });

  @override
  State<ManualPatientCheckInPanel> createState() =>
      _ManualPatientCheckInPanelState();
}

class _ManualPatientCheckInPanelState extends State<ManualPatientCheckInPanel> {
  final _appointmentRepo = AppointmentRepository();
  final _clinicRepo = ClinicRepository();
  final _doctorRepo = DoctorRepository();
  final _lookupController = TextEditingController();

  bool _loading = true;
  bool _searchingPatients = false;
  bool _processing = false;
  String? _clinicId;
  String? _error;

  List<Map<String, dynamic>> _pendingAppointments = [];
  List<Map<String, dynamic>> _matchedPatients = [];
  List<Map<String, dynamic>> _clinicDoctors = [];
  String? _selectedDoctorId;

  @override
  void initState() {
    super.initState();
    reload();
  }

  @override
  void dispose() {
    _lookupController.dispose();
    super.dispose();
  }

  Future<void> reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      String? cid = widget.clinicId;
      if (cid == null || cid.isEmpty) {
        final user = Supabase.instance.client.auth.currentUser;
        cid = await _clinicRepo.getCurrentUserClinicId() ?? user?.id;
      }
      _clinicId = cid;

      if (cid != null && cid.isNotEmpty) {
        final [appts, docs] = await Future.wait([
          _appointmentRepo.list(clinicId: cid, status: 'confirmed'),
          _doctorRepo.getByClinic(cid),
        ]);

        // Enrich missing patient phone/name if needed
        final pids = appts
            .map((a) => a['patient_id']?.toString() ?? '')
            .where((id) => id.isNotEmpty)
            .toSet()
            .toList();
        if (pids.isNotEmpty) {
          try {
            final profiles = await Supabase.instance.client
                .from('profiles')
                .select('id, full_name, phone')
                .inFilter('id', pids);
            final byId = {
              for (final p in profiles) p['id'].toString(): p,
            };
            for (final a in appts) {
              final pid = a['patient_id']?.toString() ?? '';
              final prof = byId[pid];
              if (prof != null) {
                a['patient_name'] ??= prof['full_name'];
                a['patient_phone'] ??= prof['phone'];
              }
            }
          } catch (_) {}
        }

        if (mounted) {
          setState(() {
            _pendingAppointments = appts;
            _clinicDoctors = docs;
            if (docs.isNotEmpty && _selectedDoctorId == null) {
              _selectedDoctorId = docs.first['id']?.toString();
            }
            _loading = false;
          });
        }
      } else {
        if (mounted) setState(() => _loading = false);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Unable to load pending appointments.';
        });
      }
    }
  }

  Future<void> _searchRegisteredPatients() async {
    final query = _lookupController.text.trim();
    if (query.isEmpty) {
      setState(() => _matchedPatients = []);
      return;
    }

    setState(() => _searchingPatients = true);
    try {
      final client = Supabase.instance.client;
      List<Map<String, dynamic>> found = [];
      try {
        final rpcRes = await client.rpc(
          'careflow_search_registered_patients',
          params: {'p_query': query},
        );
        if (rpcRes is List) {
          found = List<Map<String, dynamic>>.from(rpcRes);
        }
      } catch (_) {
        var qb = client
            .from('profiles')
            .select('id, full_name, phone, email, gender, date_of_birth')
            .eq('role', 'patient');
        if (RegExp(r'^[0-9+ ]+$').hasMatch(query)) {
          qb = qb.ilike('phone', '%$query%');
        } else {
          qb = qb.ilike('full_name', '%$query%');
        }
        final res = await qb.limit(15);
        found = List<Map<String, dynamic>>.from(res);
      }

      if (mounted) {
        setState(() {
          _matchedPatients = found;
          _searchingPatients = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _searchingPatients = false);
    }
  }

  List<Map<String, dynamic>> get _filteredAppointments {
    final q = _lookupController.text.trim().toLowerCase();
    if (q.isEmpty) return _pendingAppointments;
    return _pendingAppointments.where((a) {
      final pName = (a['patient_name'] ?? '').toString().toLowerCase();
      final pPhone = (a['patient_phone'] ?? '').toString().toLowerCase();
      final pid = (a['patient_id'] ?? '').toString().toLowerCase();
      final apptId = (a['id'] ?? '').toString().toLowerCase();
      final doctor = (a['doctor_name'] ?? '').toString().toLowerCase();
      return pName.contains(q) ||
          pPhone.contains(q) ||
          pid.contains(q) ||
          apptId.contains(q) ||
          doctor.contains(q);
    }).toList();
  }

  Future<void> _checkInAppointment(Map<String, dynamic> appt) async {
    if (_processing) return;
    setState(() => _processing = true);
    try {
      final id = appt['id'].toString();
      final res = await _appointmentRepo.checkIn(id, clinicId: _clinicId);
      final token = res['token_number'] ?? res['token'] ?? 1;
      final patientName = appt['patient_name']?.toString() ?? 'Patient';
      widget.onCheckedIn?.call();
      if (mounted) {
        await showCheckInTokenDialog(
          context: context,
          patientName: patientName,
          token: token,
          onViewQueue: widget.onViewQueue,
        );
      }
      await reload();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Check-in failed: $e'),
            backgroundColor: ColorTokens.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  Future<void> _walkInCheckInPatient(Map<String, dynamic> patient) async {
    if (_processing) return;
    if (_clinicId == null || _clinicId!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Clinic session not verified.')),
      );
      return;
    }
    final doctorId = _selectedDoctorId ??
        (_clinicDoctors.isNotEmpty ? _clinicDoctors.first['id']?.toString() : null);
    if (doctorId == null || doctorId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please add an active doctor before walk-in check-in.'),
        ),
      );
      return;
    }

    setState(() => _processing = true);
    try {
      final now = DateTime.now();
      final dateStr =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final hour = now.hour > 12 ? now.hour - 12 : (now.hour == 0 ? 12 : now.hour);
      final period = now.hour >= 12 ? 'PM' : 'AM';
      final timeStr =
          '${hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')} $period';

      final appt = await _appointmentRepo.create({
        'patient_id': patient['id'],
        'doctor_id': doctorId,
        'clinic_id': _clinicId,
        'appointment_date': dateStr,
        'appointment_time': timeStr,
        'reason': 'Walk-in Check-in',
      });

      final apptId = appt['id']?.toString();
      if (apptId != null && apptId.isNotEmpty) {
        final res = await _appointmentRepo.checkIn(apptId, clinicId: _clinicId);
        final token = res['token_number'] ?? res['token'] ?? 1;
        widget.onCheckedIn?.call();
        if (mounted) {
          await showCheckInTokenDialog(
            context: context,
            patientName: patient['full_name']?.toString() ?? 'Patient',
            token: token,
            onViewQueue: widget.onViewQueue,
          );
        }
      }
      await reload();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Walk-in check-in failed: $e'),
            backgroundColor: ColorTokens.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final appts = _filteredAppointments;
    final query = _lookupController.text.trim();

    final children = <Widget>[
      // Direct Manual Entry Field
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: ColorTokens.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Manual Check-In (Phone / ID / Name)',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: ColorTokens.darkNavy,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Enter patient phone number, patient ID, or name directly to check in.',
              style: TextStyle(fontSize: 12, color: ColorTokens.textSecondary),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('manual_checkin_search_field'),
                    controller: _lookupController,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => _searchRegisteredPatients(),
                    decoration: InputDecoration(
                      hintText: 'Enter phone, patient ID, or name...',
                      prefixIcon: const Icon(Icons.person_search_rounded, size: 20),
                      suffixIcon: query.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear_rounded, size: 18),
                              onPressed: () {
                                _lookupController.clear();
                                setState(() => _matchedPatients = []);
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: ColorTokens.background,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: ColorTokens.border),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  key: const Key('manual_checkin_find_button'),
                  onPressed: _searchingPatients ? null : _searchRegisteredPatients,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: ColorTokens.primaryBlue,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 13,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: _searchingPatients
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('Find'),
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),

      if (_loading)
        const Center(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: CircularProgressIndicator(),
          ),
        )
      else if (_error != null)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                const Icon(Icons.error_outline, color: ColorTokens.error),
                const SizedBox(width: 10),
                Expanded(child: Text(_error!)),
                TextButton(onPressed: reload, child: const Text('Retry')),
              ],
            ),
          ),
        )
      else ...[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Confirmed Appointments',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: ColorTokens.darkNavy,
              ),
            ),
            Text(
              '${appts.length} ready',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: ColorTokens.muted,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (appts.isEmpty)
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: ColorTokens.border),
            ),
            child: const Padding(
              padding: EdgeInsets.all(20),
              child: Row(
                children: [
                  Icon(Icons.how_to_reg_outlined, color: ColorTokens.muted, size: 28),
                  SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'No matching confirmed appointments awaiting check-in. Tap "Find" to check in a registered walk-in patient.',
                      style: TextStyle(fontSize: 12.5, color: ColorTokens.muted),
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          ...appts.map((appt) {
            final patient = (appt['patient_name'] ?? 'Patient').toString();
            final phone = (appt['patient_phone'] ?? '').toString();
            final doctor = (appt['doctor_name'] ?? 'Doctor').toString();
            final time = (appt['appointment_time'] ?? '').toString();
            final date = (appt['appointment_date'] ?? '').toString();

            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: const BorderSide(color: ColorTokens.border),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    const CircleAvatar(
                      backgroundColor: ColorTokens.lightBlue,
                      child: Icon(
                        Icons.person_pin_circle_outlined,
                        color: ColorTokens.primaryBlue,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            patient,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                              color: ColorTokens.darkNavy,
                            ),
                          ),
                          if (phone.isNotEmpty)
                            Text(
                              phone,
                              style: const TextStyle(
                                fontSize: 12,
                                color: ColorTokens.textSecondary,
                              ),
                            ),
                          Text(
                            'Dr. $doctor â€¢ $date${time.isNotEmpty ? ' â€¢ $time' : ''}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: ColorTokens.primaryBlue,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: _processing ? null : () => _checkInAppointment(appt),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: ColorTokens.careGreen,
                        foregroundColor: Colors.white,
                      ),
                      child: const Text('Check In'),
                    ),
                  ],
                ),
              ),
            );
          }),

        if (_matchedPatients.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text(
            'Registered Patients (Walk-In Check-In)',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: ColorTokens.darkNavy,
            ),
          ),
          const SizedBox(height: 8),
          if (_clinicDoctors.isNotEmpty) ...[
            DropdownButtonFormField<String>(
              initialValue: _selectedDoctorId,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'Assign Attending Doctor',
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              items: _clinicDoctors.map((d) {
                final dName = d['full_name'] ?? 'Doctor';
                final spec = d['specialization'] ?? 'General';
                return DropdownMenuItem<String>(
                  value: d['id'].toString(),
                  child: Text('Dr. $dName ($spec)', overflow: TextOverflow.ellipsis),
                );
              }).toList(),
              onChanged: (val) => setState(() => _selectedDoctorId = val),
            ),
            const SizedBox(height: 10),
          ],
          ..._matchedPatients.map((p) {
            final name = (p['full_name'] ?? 'Patient').toString();
            final phone = (p['phone'] ?? '').toString();
            final email = (p['email'] ?? '').toString();

            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: const BorderSide(color: ColorTokens.border),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    const CircleAvatar(
                      backgroundColor: ColorTokens.lightGreen,
                      child: Icon(Icons.person_outline, color: ColorTokens.careGreen),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                              color: ColorTokens.darkNavy,
                            ),
                          ),
                          if (phone.isNotEmpty)
                            Text(phone, style: const TextStyle(fontSize: 12)),
                          if (email.isNotEmpty)
                            Text(
                              email,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: ColorTokens.muted,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: _processing ? null : () => _walkInCheckInPatient(p),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: ColorTokens.primaryBlue,
                        foregroundColor: Colors.white,
                      ),
                      child: const Text('Walk-In'),
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
      ],
    ];

    if (widget.shrinkWrap) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      );
    }

    return ListView(
      controller: widget.scrollController,
      padding: const EdgeInsets.all(16),
      children: children,
    );
  }
}

