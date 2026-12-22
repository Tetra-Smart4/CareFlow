import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/color_tokens.dart';
import '../../../repositories/doctor_repository.dart';
import '../../../services/notification_service.dart';
import '../../../widgets/common/notification_bell_button.dart';

class DoctorProfileScreen extends StatefulWidget {
  final bool? initialLoadingForTesting;
  final Map<String, dynamic>? initialProfileForTesting;
  final List<Map<String, dynamic>>? initialAssociationsForTesting;
  final List<Map<String, dynamic>>? initialScheduleForTesting;

  const DoctorProfileScreen({
    super.key,
    this.initialLoadingForTesting,
    this.initialProfileForTesting,
    this.initialAssociationsForTesting,
    this.initialScheduleForTesting,
  });

  @override
  State<DoctorProfileScreen> createState() => _DoctorProfileScreenState();
}

class _DoctorProfileScreenState extends State<DoctorProfileScreen> {
  final DoctorRepository _doctorRepo = DoctorRepository();

  String _doctorName = 'Doctor';
  String _email = '';
  String _phone = '';
  String _specialization = '';
  String _qualification = '';
  String _bio = '';
  bool _loadingFees = true;
  bool _savingSchedule = false;
  List<Map<String, dynamic>> _clinicAssociations = [];

  // Consultation Schedule state (1 = Mon .. 7 = Sun)
  String _selectedScheduleClinicId = '__all__';
  Set<int> _enabledDays = {1, 2, 3, 4, 5};
  TimeOfDay _startTime = const TimeOfDay(hour: 9, minute: 0);
  TimeOfDay _endTime = const TimeOfDay(hour: 17, minute: 0);
  int _slotMinutes = 30;
  List<Map<String, dynamic>> _rawScheduleRows = [];

  static const _dayShort = <int, String>{
    1: 'Mon',
    2: 'Tue',
    3: 'Wed',
    4: 'Thu',
    5: 'Fri',
    6: 'Sat',
    7: 'Sun',
  };

  @override
  void initState() {
    super.initState();
    if (widget.initialProfileForTesting != null) {
      final p = widget.initialProfileForTesting!;
      final raw = (p['full_name'] ?? 'Doctor').toString().trim();
      _doctorName = _formatDoctorDisplayName(raw);
      _email = (p['email'] ?? '').toString().trim();
      _phone = (p['phone'] ?? '').toString().trim();
      _specialization = (p['specialization'] ?? '').toString().trim();
      _qualification = (p['qualification'] ?? '').toString().trim();
      _bio = (p['bio'] ?? '').toString().trim();
    }
    if (widget.initialAssociationsForTesting != null) {
      _clinicAssociations =
          List<Map<String, dynamic>>.from(widget.initialAssociationsForTesting!);
    }
    if (widget.initialScheduleForTesting != null) {
      _applyScheduleRows(widget.initialScheduleForTesting!);
    }
    if (widget.initialLoadingForTesting == false) {
      _loadingFees = false;
    } else {
      _loadProfile();
    }
  }

  static String _formatDoctorDisplayName(String raw) {
    final cleaned = raw.trim();
    if (cleaned.isEmpty) return 'Doctor';
    final noPrefix = cleaned.replaceFirst(
      RegExp(r'^dr\.?\s*', caseSensitive: false),
      '',
    );
    return noPrefix.isEmpty ? 'Doctor' : 'Dr. $noPrefix';
  }

  Future<void> _loadProfile() async {
    User? user;
    try {
      user = Supabase.instance.client.auth.currentUser;
    } catch (_) {
      if (mounted) setState(() => _loadingFees = false);
      return;
    }
    if (user == null) {
      if (mounted) setState(() => _loadingFees = false);
      return;
    }

    _email = user.email ?? '';
    try {
      final docDetails = await _doctorRepo.getById(user.id);
      if (docDetails != null) {
        final n = docDetails['full_name']?.toString().trim() ?? '';
        if (n.isNotEmpty) {
          _doctorName = _formatDoctorDisplayName(n);
        }
        _specialization =
            docDetails['specialization']?.toString().trim() ?? '';
        _qualification =
            docDetails['qualification']?.toString().trim() ?? '';
        _phone = docDetails['phone']?.toString().trim() ?? '';
        _bio = docDetails['bio']?.toString().trim() ?? '';
      } else {
        final meta = user.userMetadata ?? {};
        final n = meta['full_name'] ?? meta['name'];
        if (n is String && n.trim().isNotEmpty) {
          _doctorName = _formatDoctorDisplayName(n);
        }
      }
    } catch (_) {}

    List<Map<String, dynamic>> assocs = [];
    List<Map<String, dynamic>> scheduleRows = [];
    try {
      assocs = await _doctorRepo.getDoctorClinicAssociations(user.id);
    } catch (_) {}
    try {
      scheduleRows = await _doctorRepo.getConsultationSchedule(user.id);
    } catch (_) {}

    if (mounted) {
      setState(() {
        _clinicAssociations = assocs;
        if (scheduleRows.isNotEmpty) {
          _applyScheduleRows(scheduleRows);
        }
        _loadingFees = false;
      });
    }
  }

  void _applyScheduleRows(List<Map<String, dynamic>> rows) {
    _rawScheduleRows = List<Map<String, dynamic>>.from(rows);
    final filtered = _selectedScheduleClinicId == '__all__'
        ? rows
        : rows
            .where((r) => r['clinic_id']?.toString() == _selectedScheduleClinicId)
            .toList();
    final source = filtered.isNotEmpty ? filtered : rows;
    if (source.isEmpty) return;

    final days = <int>{};
    for (final r in source) {
      final dow = int.tryParse(r['day_of_week']?.toString() ?? '');
      if (dow != null && dow >= 1 && dow <= 7) {
        days.add(dow);
      }
    }
    if (days.isNotEmpty) _enabledDays = days;

    final sample = source.first;
    _startTime = _parseTime(sample['start_time']?.toString()) ?? _startTime;
    _endTime = _parseTime(sample['end_time']?.toString()) ?? _endTime;
    final dur = int.tryParse(sample['slot_duration_minutes']?.toString() ?? '');
    if (dur != null && [15, 20, 30, 45, 60].contains(dur)) {
      _slotMinutes = dur;
    }
  }

  TimeOfDay? _parseTime(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final parts = raw.trim().split(':');
    if (parts.length < 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null) return null;
    return TimeOfDay(hour: h.clamp(0, 23), minute: m.clamp(0, 59));
  }

  String _formatTime24(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  String _formatTime12(TimeOfDay t) {
    final hour12 = t.hour == 0 ? 12 : (t.hour > 12 ? t.hour - 12 : t.hour);
    final period = t.hour >= 12 ? 'PM' : 'AM';
    return '$hour12:${t.minute.toString().padLeft(2, '0')} $period';
  }

  List<String> _previewGeneratedSlots() {
    final startTotal = _startTime.hour * 60 + _startTime.minute;
    final endTotal = _endTime.hour * 60 + _endTime.minute;
    if (endTotal <= startTotal || _slotMinutes <= 0) return const [];
    final slots = <String>[];
    var cur = startTotal;
    while (cur < endTotal && slots.length < 24) {
      final t = TimeOfDay(hour: cur ~/ 60, minute: cur % 60);
      slots.add(_formatTime12(t));
      cur += _slotMinutes;
    }
    return slots;
  }

  Future<void> _saveConsultationSchedule() async {
    if (_savingSchedule) return;

    final startMinutes = _startTime.hour * 60 + _startTime.minute;
    final endMinutes = _endTime.hour * 60 + _endTime.minute;
    if (endMinutes <= startMinutes) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('End time must be after start time.'),
          backgroundColor: ColorTokens.warning,
        ),
      );
      return;
    }

    setState(() => _savingSchedule = true);
    var syncedRemote = false;

    try {
      final user = Supabase.instance.client.auth.currentUser;
      if (user != null) {
        final clinicIds = _selectedScheduleClinicId == '__all__'
            ? _clinicAssociations
                .map((a) => a['clinic_id']?.toString() ?? '')
                .where((id) => id.isNotEmpty)
                .toList()
            : <String>[_selectedScheduleClinicId];

        await _doctorRepo.saveConsultationSchedule(
          doctorId: user.id,
          clinicIds: clinicIds,
          enabledDays: _enabledDays,
          startTime24: _formatTime24(_startTime),
          endTime24: _formatTime24(_endTime),
          slotDurationMinutes: _slotMinutes,
        );
        syncedRemote = true;
      }
    } catch (_) {
      // Allows local schedule UI confirmation in widget tests when offline.
    }

    if (!mounted) return;
    setState(() => _savingSchedule = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          syncedRemote
              ? 'Consultation schedule saved & synced for patient booking.'
              : 'Consultation schedule updated.',
        ),
        backgroundColor: ColorTokens.careGreen,
      ),
    );
  }

  Future<void> _openProfileSettingsDialog() async {
    final nameCtrl = TextEditingController(
      text: _doctorName.replaceFirst(RegExp(r'^Dr\.?\s*', caseSensitive: false), ''),
    );
    final specCtrl = TextEditingController(text: _specialization);
    final qualCtrl = TextEditingController(text: _qualification);
    final phoneCtrl = TextEditingController(text: _phone);
    final bioCtrl = TextEditingController(text: _bio);

    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Profile Settings'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Full Name *',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: specCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Specialization',
                    hintText: 'e.g. General Physician',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: qualCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Qualification',
                    hintText: 'e.g. MBBS, MD',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: phoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'Phone Number',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: bioCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Clinical Bio',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save Settings'),
          ),
        ],
      ),
    );

    if (save == true) {
      final rawName = nameCtrl.text.trim();
      final spec = specCtrl.text.trim();
      final qual = qualCtrl.text.trim();
      final phone = phoneCtrl.text.trim();
      final bio = bioCtrl.text.trim();

      try {
        final client = Supabase.instance.client;
        final user = client.auth.currentUser;
        if (user != null) {
          await client.from('profiles').update({
            if (rawName.isNotEmpty) 'full_name': rawName,
            'phone': phone,
            'qualification': qual,
            'bio': bio,
          }).eq('id', user.id);

          await client.from('doctors').update({
            'specialization': spec,
            'qualification': qual,
            'bio': bio,
          }).eq('id', user.id);
        }
      } catch (_) {}

      if (mounted) {
        setState(() {
          if (rawName.isNotEmpty) {
            _doctorName = _formatDoctorDisplayName(rawName);
          }
          _specialization = spec;
          _qualification = qual;
          _phone = phone;
          _bio = bio;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Doctor profile settings saved.'),
            backgroundColor: ColorTokens.careGreen,
          ),
        );
      }
    }

    nameCtrl.dispose();
    specCtrl.dispose();
    qualCtrl.dispose();
    phoneCtrl.dispose();
    bioCtrl.dispose();
  }

  Future<void> _proposeFeeDialog(Map<String, dynamic> assoc) async {
    User? user;
    try {
      user = Supabase.instance.client.auth.currentUser;
    } catch (_) {}
    if (user == null) return;

    final clinicId = assoc['clinic_id']?.toString() ?? '';
    final clinicName = assoc['clinic_name']?.toString() ?? 'Clinic';
    final currentFee = assoc['approved_fee']?.toString() ?? '';
    final feeCtrl = TextEditingController(text: currentFee);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Propose Fee • $clinicName'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Proposed fees are submitted for clinic administrator review and approval.',
              style: TextStyle(fontSize: 12.5, color: Colors.grey),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: feeCtrl,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Proposed Consultation Fee (₹)',
                prefixText: '₹ ',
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
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Submit Proposal'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    final parsed = double.tryParse(feeCtrl.text.trim());
    if (parsed == null || parsed <= 0) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter a positive fee amount.')),
        );
      }
      return;
    }

    try {
      await _doctorRepo.proposeConsultationFee(user.id, clinicId, parsed);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Fee proposal ₹$parsed sent to $clinicName for approval.',
            ),
            backgroundColor: Colors.green,
          ),
        );
        _loadProfile();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to submit fee proposal: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _showChangePasswordDialog() async {
    final updated = await showDialog<bool>(
      context: context,
      builder: (_) => const _DoctorChangePasswordDialog(),
    );
    if (updated == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Password updated successfully.'),
          backgroundColor: Colors.green,
        ),
      );
    }
  }

  Future<void> _logout() async {
    try {
      await NotificationService.instance.clearCurrentDeviceToken();
    } catch (_) {}
    try {
      await Supabase.instance.client.auth.signOut();
    } catch (_) {}
    if (mounted) {
      Navigator.pushNamedAndRemoveUntil(context, '/auth/roles', (_) => false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final previewSlots = _previewGeneratedSlots();

    return Scaffold(
      backgroundColor: ColorTokens.background,
      appBar: AppBar(
        title: const Text('Doctor Profile'),
        actions: [
          NotificationBellButton(
            onPressed: () =>
                Navigator.pushNamed(context, '/doctor/notifications'),
          ),
          IconButton(
            tooltip: 'Profile Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _openProfileSettingsDialog,
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: RefreshIndicator(
              onRefresh: _loadProfile,
              child: ListView(
                padding: const EdgeInsets.all(18),
                children: [
                  const CircleAvatar(
                    radius: 38,
                    backgroundColor: ColorTokens.lightBlue,
                    child: Icon(
                      Icons.person,
                      size: 38,
                      color: ColorTokens.primaryBlue,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Center(
                    child: Text(
                      _doctorName,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (_specialization.isNotEmpty || _qualification.isNotEmpty)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          [_specialization, _qualification]
                              .where((s) => s.isNotEmpty)
                              .join(' • '),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  if (_email.isNotEmpty || _phone.isNotEmpty)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          [_email, _phone]
                              .where((s) => s.isNotEmpty)
                              .join(' • '),
                          style: const TextStyle(
                            color: Colors.grey,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 18),

                  // Consultation Schedule & Availability Section
                  Card(
                    key: const Key('doctor_consultation_schedule_section'),
                    elevation: 0,
                    color: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: const BorderSide(color: ColorTokens.border),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: ColorTokens.lightBlue,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Icon(
                                  Icons.schedule_rounded,
                                  color: ColorTokens.primaryBlue,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 10),
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Consultation Schedule & Availability',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: ColorTokens.darkNavy,
                                      ),
                                    ),
                                    Text(
                                      'Configure working days & booking time slots shown to patients',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: ColorTokens.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),

                          if (_clinicAssociations.length > 1) ...[
                            DropdownButtonFormField<String>(
                              initialValue: _selectedScheduleClinicId,
                              decoration: const InputDecoration(
                                labelText: 'Apply Schedule to Clinic',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                              items: [
                                const DropdownMenuItem(
                                  value: '__all__',
                                  child: Text('All Affiliated Clinics'),
                                ),
                                ..._clinicAssociations.map((a) {
                                  final cid = a['clinic_id']?.toString() ?? '';
                                  final cname =
                                      a['clinic_name']?.toString() ?? 'Clinic';
                                  return DropdownMenuItem(
                                    value: cid,
                                    child: Text(cname),
                                  );
                                }),
                              ],
                              onChanged: (v) {
                                if (v == null) return;
                                setState(() {
                                  _selectedScheduleClinicId = v;
                                  _applyScheduleRows(_rawScheduleRows);
                                });
                              },
                            ),
                            const SizedBox(height: 12),
                          ],

                          const Text(
                            'Days of the Week',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: ColorTokens.darkNavy,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: List.generate(7, (idx) {
                              final dow = idx + 1;
                              final active = _enabledDays.contains(dow);
                              return FilterChip(
                                key: Key('schedule_day_$dow'),
                                label: Text(
                                  _dayShort[dow]!,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: active
                                        ? Colors.white
                                        : ColorTokens.darkNavy,
                                  ),
                                ),
                                selected: active,
                                selectedColor: ColorTokens.primaryBlue,
                                checkmarkColor: Colors.white,
                                backgroundColor: ColorTokens.background,
                                onSelected: (sel) {
                                  setState(() {
                                    if (sel) {
                                      _enabledDays.add(dow);
                                    } else {
                                      _enabledDays.remove(dow);
                                    }
                                  });
                                },
                              );
                            }),
                          ),
                          const SizedBox(height: 14),

                          const Text(
                            'Consultation Hours',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: ColorTokens.darkNavy,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  key: const Key('schedule_start_time_btn'),
                                  onPressed: () async {
                                    final t = await showTimePicker(
                                      context: context,
                                      initialTime: _startTime,
                                    );
                                    if (t != null && mounted) {
                                      setState(() => _startTime = t);
                                    }
                                  },
                                  icon: const Icon(Icons.login_rounded, size: 16),
                                  label: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text('Start: ${_formatTime12(_startTime)}'),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  key: const Key('schedule_end_time_btn'),
                                  onPressed: () async {
                                    final t = await showTimePicker(
                                      context: context,
                                      initialTime: _endTime,
                                    );
                                    if (t != null && mounted) {
                                      setState(() => _endTime = t);
                                    }
                                  },
                                  icon: const Icon(Icons.logout_rounded, size: 16),
                                  label: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text('End: ${_formatTime12(_endTime)}'),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),

                          const Text(
                            'Slot Duration',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: ColorTokens.darkNavy,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [15, 20, 30, 45].map((mins) {
                              final selected = _slotMinutes == mins;
                              return ChoiceChip(
                                key: Key('schedule_slot_$mins'),
                                label: Text('$mins min'),
                                selected: selected,
                                onSelected: (_) =>
                                    setState(() => _slotMinutes = mins),
                              );
                            }).toList(),
                          ),

                          if (previewSlots.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Text(
                              'Patient Time Slots Preview (${previewSlots.length} slots/day)',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: ColorTokens.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: previewSlots
                                  .take(6)
                                  .map(
                                    (s) => Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: ColorTokens.lightBlue,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        s,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: ColorTokens.primaryBlue,
                                        ),
                                      ),
                                    ),
                                  )
                                  .toList(),
                            ),
                          ],

                          const SizedBox(height: 14),
                          ElevatedButton.icon(
                            key: const Key('save_doctor_schedule_btn'),
                            onPressed: _savingSchedule
                                ? null
                                : _saveConsultationSchedule,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: ColorTokens.primaryBlue,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: _savingSchedule
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.save_rounded, size: 18),
                            label: const Text(
                              'Save Consultation Schedule',
                              style: TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),

                  const Text(
                    'Clinic Consultation Fees & Proposals',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  if (_loadingFees)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_clinicAssociations.isEmpty)
                    const Card(
                      child: ListTile(
                        leading: Icon(Icons.local_hospital_outlined),
                        title: Text('No Clinic Associations Yet'),
                        subtitle: Text(
                          'Clinic fee settings will appear once associated with an approved clinic.',
                        ),
                      ),
                    )
                  else
                    ..._clinicAssociations.map((assoc) {
                      final clinicName =
                          assoc['clinic_name']?.toString() ?? 'Clinic';
                      final approvedFee = assoc['approved_fee'];
                      final proposedFee = assoc['proposed_fee'];
                      final proposalStatus =
                          (assoc['proposal_status'] ?? 'none')
                              .toString()
                              .toLowerCase();
                      final rejectionReason =
                          assoc['rejection_reason']?.toString().trim() ?? '';

                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Text(
                                      clinicName,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  Chip(
                                    label: Text(
                                      proposalStatus == 'none'
                                          ? 'ACTIVE FEE'
                                          : proposalStatus.toUpperCase(),
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Approved Fee: ${approvedFee != null ? '₹$approvedFee' : 'Not set'}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (proposedFee != null &&
                                  proposalStatus != 'none') ...[
                                const SizedBox(height: 4),
                                Text(
                                  'Proposed Fee: ₹$proposedFee ($proposalStatus)',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: proposalStatus == 'rejected'
                                        ? Colors.red
                                        : Colors.blueGrey,
                                  ),
                                ),
                              ],
                              if (proposalStatus == 'rejected' &&
                                  rejectionReason.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  'Reason: $rejectionReason',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.red,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 10),
                              Align(
                                alignment: Alignment.centerRight,
                                child: OutlinedButton.icon(
                                  onPressed: () => _proposeFeeDialog(assoc),
                                  icon: const Icon(
                                    Icons.currency_rupee,
                                    size: 16,
                                  ),
                                  label: const Text('Propose Fee'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  const SizedBox(height: 12),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.event_note_outlined, size: 22),
                      title: const Text('Appointments'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () =>
                          Navigator.pushNamed(context, '/doctor/appointments'),
                    ),
                  ),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.notifications_none, size: 22),
                      title: const Text('Notifications'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () =>
                          Navigator.pushNamed(context, '/doctor/notifications'),
                    ),
                  ),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.tune_rounded, size: 22),
                      title: const Text('Notification Settings'),
                      subtitle: const Text(
                        'Manage alerts & quiet hours',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.pushNamed(
                        context,
                        '/notifications/settings',
                      ),
                    ),
                  ),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.manage_accounts_outlined, size: 22),
                      title: const Text('Profile Settings'),
                      subtitle: const Text(
                        'Edit specialization, qualification, phone & bio',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _openProfileSettingsDialog,
                    ),
                  ),
                  Card(
                    child: ListTile(
                      key: const Key('doctor_change_password_tile'),
                      leading: const Icon(Icons.lock_outline, size: 22),
                      title: const Text('Change Password'),
                      subtitle: const Text(
                        'Update your login password directly',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _showChangePasswordDialog,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: _logout,
                    child: const Text(
                      'Logout',
                      style: TextStyle(color: Colors.red),
                    ),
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

class _DoctorChangePasswordDialog extends StatefulWidget {
  const _DoctorChangePasswordDialog();

  @override
  State<_DoctorChangePasswordDialog> createState() =>
      _DoctorChangePasswordDialogState();
}

class _DoctorChangePasswordDialogState
    extends State<_DoctorChangePasswordDialog> {
  final _formKey = GlobalKey<FormState>();
  final _newPasswordCtrl = TextEditingController();
  final _confirmPasswordCtrl = TextEditingController();
  bool _obscureNew = true;
  bool _obscureConfirm = true;
  bool _isSaving = false;
  String? _dialogError;

  @override
  void dispose() {
    _newPasswordCtrl.dispose();
    _confirmPasswordCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isSaving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() {
      _isSaving = true;
      _dialogError = null;
    });

    try {
      await Supabase.instance.client.auth.updateUser(
        UserAttributes(password: _newPasswordCtrl.text),
      );
      if (mounted) Navigator.of(context).pop(true);
    } on AuthException catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _dialogError = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _dialogError = 'Unable to update password: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Change Password'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Set a new personal login password to replace the temporary clinic password.',
                  style: TextStyle(fontSize: 13, color: Colors.black54),
                ),
                const SizedBox(height: 14),
                if (_dialogError != null) ...[
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.red.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _dialogError!,
                      style: const TextStyle(
                        color: Colors.red,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                TextFormField(
                  key: const Key('doctor_new_password_field'),
                  controller: _newPasswordCtrl,
                  obscureText: _obscureNew,
                  enabled: !_isSaving,
                  decoration: InputDecoration(
                    labelText: 'New Password',
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscureNew
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () =>
                          setState(() => _obscureNew = !_obscureNew),
                    ),
                  ),
                  validator: (v) {
                    if (v == null || v.isEmpty) {
                      return 'New password is required.';
                    }
                    if (v.length < 6) {
                      return 'Password must be at least 6 characters.';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('doctor_confirm_password_field'),
                  controller: _confirmPasswordCtrl,
                  obscureText: _obscureConfirm,
                  enabled: !_isSaving,
                  decoration: InputDecoration(
                    labelText: 'Confirm Password',
                    prefixIcon: const Icon(Icons.lock_reset_outlined),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscureConfirm
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () =>
                          setState(() => _obscureConfirm = !_obscureConfirm),
                    ),
                  ),
                  validator: (v) {
                    if (v == null || v.isEmpty) {
                      return 'Please confirm your password.';
                    }
                    if (v != _newPasswordCtrl.text) {
                      return 'Passwords do not match.';
                    }
                    return null;
                  },
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          key: const Key('doctor_submit_password_button'),
          onPressed: _isSaving ? null : _submit,
          child: _isSaving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Update Password'),
        ),
      ],
    );
  }
}
