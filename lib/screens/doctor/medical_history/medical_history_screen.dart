import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/color_tokens.dart';
import '../../../repositories/encounter_repository.dart';
import '../../../repositories/prescription_repository.dart';

class DoctorMedicalHistoryScreen extends StatefulWidget {
  final List<Map<String, dynamic>>? initialRecordsForTesting;
  final bool? initialLoadingForTesting;
  final void Function(Map<String, dynamic> record)? onRecordTapForTesting;

  const DoctorMedicalHistoryScreen({
    super.key,
    this.initialRecordsForTesting,
    this.initialLoadingForTesting,
    this.onRecordTapForTesting,
  });

  @override
  State<DoctorMedicalHistoryScreen> createState() =>
      _DoctorMedicalHistoryScreenState();
}

class _DoctorMedicalHistoryScreenState
    extends State<DoctorMedicalHistoryScreen> {
  final EncounterRepository _encounterRepo = EncounterRepository();
  final PrescriptionRepository _rxRepo = PrescriptionRepository();
  final TextEditingController _searchController = TextEditingController();

  bool _loading = true;
  bool _newestFirst = true;
  String _selectedCondition = 'All';
  String _searchQuery = '';
  List<Map<String, dynamic>> _records = [];

  static const List<String> _baseConditions = [
    'All',
    'Fever',
    'Cold',
    'Diabetes',
    'Cardiac',
    'General',
  ];

  @override
  void initState() {
    super.initState();
    if (widget.initialRecordsForTesting != null) {
      _records = widget.initialRecordsForTesting!
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      _loading = widget.initialLoadingForTesting ?? false;
    } else if (widget.initialLoadingForTesting == false) {
      _loading = false;
    } else {
      _fetch();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _fetch() async {
    setState(() => _loading = true);
    try {
      final client = Supabase.instance.client;
      final doctorId = client.auth.currentUser?.id;
      if (doctorId == null || doctorId.isEmpty) {
        if (mounted) setState(() => _loading = false);
        return;
      }

      final results = await Future.wait([
        _encounterRepo.list(doctorId: doctorId),
        _rxRepo.list(doctorId: doctorId),
        client
            .from('careflow_appointments')
            .select(
              'id, patient_id, clinic_id, appointment_date, time_slot, status, reason, notes, created_at',
            )
            .eq('doctor_id', doctorId)
            .inFilter('status', ['completed', 'checked_in', 'in_consultation'])
            .order('created_at', ascending: false)
            .limit(100),
      ]);

      final consultations = List<Map<String, dynamic>>.from(results[0] as List);
      final prescriptions = List<Map<String, dynamic>>.from(results[1] as List);
      final appointments = List<Map<String, dynamic>>.from(results[2] as List);

      final patientIds = <String>{
        ...consultations.map((c) => (c['patient_id'] ?? '').toString()),
        ...prescriptions.map((p) => (p['patient_id'] ?? '').toString()),
        ...appointments.map((a) => (a['patient_id'] ?? '').toString()),
      }..removeWhere((id) => id.isEmpty);

      final clinicIds = <String>{
        ...consultations.map((c) => (c['clinic_id'] ?? '').toString()),
        ...appointments.map((a) => (a['clinic_id'] ?? '').toString()),
      }..removeWhere((id) => id.isEmpty);

      final patientProfiles = <String, Map<String, dynamic>>{};
      if (patientIds.isNotEmpty) {
        try {
          final profs = await client
              .from('profiles')
              .select('id, full_name, phone')
              .inFilter('id', patientIds.toList());
          for (final p in List<Map<String, dynamic>>.from(profs)) {
            patientProfiles[p['id'].toString()] = p;
          }
        } catch (_) {}
      }

      final clinicNames = <String, String>{};
      if (clinicIds.isNotEmpty) {
        try {
          final clins = await client
              .from('clinics')
              .select('id, name')
              .inFilter('id', clinicIds.toList());
          for (final c in List<Map<String, dynamic>>.from(clins)) {
            clinicNames[c['id'].toString()] = (c['name'] ?? '').toString().trim();
          }
        } catch (_) {}
      }

      // Count prescriptions per consultation/patient
      final rxByConsultation = <String, int>{};
      final rxByPatient = <String, int>{};
      for (final rx in prescriptions) {
        final cid = (rx['consultation_id'] ?? '').toString();
        final pid = (rx['patient_id'] ?? '').toString();
        final meds = rx['medicines'];
        final count = meds is List && meds.isNotEmpty ? meds.length : 1;
        if (cid.isNotEmpty) {
          rxByConsultation[cid] = (rxByConsultation[cid] ?? 0) + count;
        }
        if (pid.isNotEmpty) {
          rxByPatient[pid] = (rxByPatient[pid] ?? 0) + count;
        }
      }

      final merged = <Map<String, dynamic>>[];
      final seenConsultationAppts = <String>{};

      for (final c in consultations) {
        final pid = (c['patient_id'] ?? '').toString();
        final cid = (c['id'] ?? '').toString();
        final apptId = (c['appointment_id'] ?? '').toString();
        if (apptId.isNotEmpty) seenConsultationAppts.add(apptId);
        final prof = patientProfiles[pid];
        final clinicId = (c['clinic_id'] ?? '').toString();
        final condition = _extractCondition(
          c['diagnosis'] ?? c['chief_complaint'] ?? c['condition_tag'],
        );
        final rawDate = (c['consultation_date'] ?? c['created_at'] ?? '').toString();
        merged.add({
          ...c,
          'record_source': 'consultation',
          'patient_id': pid,
          'patient_name': (c['patient_name'] ?? prof?['full_name'] ?? 'Patient')
              .toString()
              .trim(),
          'patient_phone': (prof?['phone'] ?? '').toString(),
          'clinic_id': clinicId,
          'clinic_name': (c['clinic_name'] ?? clinicNames[clinicId] ?? 'CareFlow Clinic')
              .toString(),
          'condition': condition,
          'visit_timestamp': rawDate,
          'medicines_count':
              rxByConsultation[cid] ?? rxByPatient[pid] ?? 0,
          'short_notes': (c['notes'] ?? c['advice'] ?? c['chief_complaint'] ?? '')
              .toString()
              .trim(),
        });
      }

      for (final a in appointments) {
        final apptId = (a['id'] ?? '').toString();
        if (seenConsultationAppts.contains(apptId)) continue;
        final pid = (a['patient_id'] ?? '').toString();
        final prof = patientProfiles[pid];
        final clinicId = (a['clinic_id'] ?? '').toString();
        final dateStr = (a['appointment_date'] ?? '').toString();
        final slotStr = (a['time_slot'] ?? '').toString();
        final combinedTs = dateStr.isNotEmpty && slotStr.isNotEmpty
            ? '$dateStr $slotStr'
            : (a['created_at'] ?? dateStr).toString();
        merged.add({
          ...a,
          'record_source': 'appointment',
          'appointment_id': apptId,
          'patient_id': pid,
          'patient_name': (prof?['full_name'] ?? 'Patient').toString().trim(),
          'patient_phone': (prof?['phone'] ?? '').toString(),
          'clinic_id': clinicId,
          'clinic_name': (clinicNames[clinicId] ?? 'CareFlow Clinic').toString(),
          'condition': _extractCondition(a['reason'] ?? a['notes']),
          'visit_timestamp': combinedTs,
          'medicines_count': rxByPatient[pid] ?? 0,
          'short_notes': (a['notes'] ?? a['reason'] ?? '').toString().trim(),
        });
      }

      if (mounted) {
        setState(() {
          _records = merged;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  static String _extractCondition(dynamic raw) {
    final text = (raw ?? '').toString().trim();
    if (text.isEmpty) return 'General';
    return text;
  }

  static DateTime _parseSortDate(Map<String, dynamic> record) {
    final candidates = [
      record['visit_timestamp'],
      record['consultation_date'],
      record['appointment_date'],
      record['created_at'],
    ];
    for (final c in candidates) {
      final s = (c ?? '').toString().trim();
      if (s.isEmpty) continue;
      final iso = DateTime.tryParse(s);
      if (iso != null) return iso;
      final dateOnly = DateTime.tryParse(s.split(' ').first);
      if (dateOnly != null) return dateOnly;
    }
    return DateTime.fromMillisecondsSinceEpoch(0);
  }

  static String formatDoctorHistoryHeading(Map<String, dynamic> record) {
    final patientName =
        (record['patient_name'] ?? record['full_name'] ?? 'Patient')
            .toString()
            .trim();
    final condition =
        (record['condition'] ?? record['diagnosis'] ?? record['chief_complaint'] ?? 'General')
            .toString()
            .trim();
    final formattedDate = formatVisitDateTime(
      (record['visit_timestamp'] ??
              record['consultation_date'] ??
              record['created_at'] ??
              '')
          .toString(),
      fallbackSlot: (record['time_slot'] ?? '').toString(),
    );
    return '$patientName — $formattedDate ($condition)';
  }

  static String formatVisitDateTime(String raw, {String fallbackSlot = ''}) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 'Recent Visit';
    final parsed = DateTime.tryParse(trimmed);
    if (parsed != null) {
      final local = parsed.toLocal();
      final datePart = '${local.day} ${months[local.month - 1]} ${local.year}';
      if (trimmed.contains('T') || trimmed.contains(':')) {
        final hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
        final min = local.minute.toString().padLeft(2, '0');
        final amPm = local.hour >= 12 ? 'PM' : 'AM';
        return '$datePart, $hour12:$min $amPm';
      }
      if (fallbackSlot.trim().isNotEmpty) {
        return '$datePart, ${fallbackSlot.trim()}';
      }
      return datePart;
    }
    return trimmed;
  }

  List<String> get _conditionOptions {
    final dynamicSet = <String>{..._baseConditions};
    for (final r in _records) {
      final cond = (r['condition'] ?? '').toString().trim();
      if (cond.isNotEmpty && cond.length <= 28) {
        dynamicSet.add(cond);
      }
    }
    return dynamicSet.toList();
  }

  List<Map<String, dynamic>> get _filteredRecords {
    final q = _searchQuery.trim().toLowerCase();
    final selectedLower = _selectedCondition.toLowerCase();

    final list = _records.where((r) {
      final name = (r['patient_name'] ?? '').toString().toLowerCase();
      final cond = (r['condition'] ?? '').toString().toLowerCase();
      final notes = (r['short_notes'] ?? '').toString().toLowerCase();
      final clinic = (r['clinic_name'] ?? '').toString().toLowerCase();

      if (q.isNotEmpty &&
          !name.contains(q) &&
          !cond.contains(q) &&
          !notes.contains(q) &&
          !clinic.contains(q)) {
        return false;
      }

      if (selectedLower != 'all') {
        if (!cond.contains(selectedLower) && !notes.contains(selectedLower)) {
          return false;
        }
      }
      return true;
    }).toList();

    list.sort((a, b) {
      final da = _parseSortDate(a);
      final db = _parseSortDate(b);
      return _newestFirst ? db.compareTo(da) : da.compareTo(db);
    });
    return list;
  }

  void _openPatientRecord(Map<String, dynamic> record) {
    if (widget.onRecordTapForTesting != null) {
      widget.onRecordTapForTesting!(record);
      return;
    }
    Navigator.pushNamed(
      context,
      '/doctor/patient_details',
      arguments: {
        'patient_id': record['patient_id'],
        'full_name': record['patient_name'],
        'phone': record['patient_phone'] ?? '--',
        'clinic_id': record['clinic_id'],
        'appointment_id': record['appointment_id'],
        'reason': record['condition'],
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredRecords;
    final conditions = _conditionOptions;

    return Scaffold(
      backgroundColor: ColorTokens.background,
      appBar: AppBar(
        title: const Text('Medical History'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh history',
            onPressed: _fetch,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const Key('doctor_history_search_field'),
                              controller: _searchController,
                              onChanged: (v) =>
                                  setState(() => _searchQuery = v),
                              decoration: InputDecoration(
                                hintText: 'Filter by patient name or condition...',
                                prefixIcon: const Icon(Icons.search, size: 20),
                                suffixIcon: _searchQuery.isNotEmpty
                                    ? IconButton(
                                        icon: const Icon(Icons.clear, size: 18),
                                        onPressed: () {
                                          _searchController.clear();
                                          setState(() => _searchQuery = '');
                                        },
                                      )
                                    : null,
                                isDense: true,
                                filled: true,
                                fillColor: ColorTokens.background,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide.none,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          DropdownButtonHideUnderline(
                            child: Container(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                              decoration: BoxDecoration(
                                color: ColorTokens.lightBlue,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: DropdownButton<bool>(
                                key: const Key('doctor_history_sort_dropdown'),
                                value: _newestFirst,
                                icon: const Icon(
                                  Icons.sort_rounded,
                                  size: 18,
                                  color: ColorTokens.primaryBlue,
                                ),
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: ColorTokens.primaryBlue,
                                ),
                                items: const [
                                  DropdownMenuItem(
                                    value: true,
                                    child: Text('Newest First'),
                                  ),
                                  DropdownMenuItem(
                                    value: false,
                                    child: Text('Oldest First'),
                                  ),
                                ],
                                onChanged: (val) {
                                  if (val != null) {
                                    setState(() => _newestFirst = val);
                                  }
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: conditions.map((cond) {
                          final selected = _selectedCondition == cond;
                          return ChoiceChip(
                            key: Key('doctor_history_filter_$cond'),
                            label: Text(cond),
                            selected: selected,
                            onSelected: (_) =>
                                setState(() => _selectedCondition = cond),
                            selectedColor: ColorTokens.primaryBlue,
                            backgroundColor: ColorTokens.background,
                            labelStyle: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: selected
                                  ? Colors.white
                                  : ColorTokens.textPrimary,
                            ),
                            visualDensity: VisualDensity.compact,
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: filtered.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: const [
                                Icon(
                                  Icons.folder_open_outlined,
                                  size: 56,
                                  color: Colors.grey,
                                ),
                                SizedBox(height: 14),
                                Text(
                                  'No Treated Patient History Found',
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                SizedBox(height: 6),
                                Text(
                                  'Completed consultations and treated patient visits will appear here.',
                                  style: TextStyle(color: Colors.grey),
                                  textAlign: TextAlign.center,
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(16),
                          itemCount: filtered.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 10),
                          itemBuilder: (context, i) {
                            final record = filtered[i];
                            final heading = formatDoctorHistoryHeading(record);
                            final clinicName =
                                (record['clinic_name'] ?? 'CareFlow Clinic')
                                    .toString();
                            final medCount =
                                (record['medicines_count'] as num?)?.toInt() ??
                                    0;
                            final notes =
                                (record['short_notes'] ?? '').toString().trim();
                            final visitTime = formatVisitDateTime(
                              (record['visit_timestamp'] ??
                                      record['consultation_date'] ??
                                      record['created_at'] ??
                                      '')
                                  .toString(),
                              fallbackSlot:
                                  (record['time_slot'] ?? '').toString(),
                            );

                            return Card(
                              key: Key('doctor_history_card_$i'),
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                                side:
                                    const BorderSide(color: ColorTokens.border),
                              ),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: () => _openPatientRecord(record),
                                child: Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.all(8),
                                            decoration: BoxDecoration(
                                              color: ColorTokens.lightBlue,
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                            ),
                                            child: const Icon(
                                              Icons.person_outline_rounded,
                                              color: ColorTokens.primaryBlue,
                                              size: 20,
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Text(
                                              heading,
                                              style: const TextStyle(
                                                fontSize: 14.5,
                                                fontWeight: FontWeight.w800,
                                                color: ColorTokens.textPrimary,
                                              ),
                                            ),
                                          ),
                                          const Icon(
                                            Icons.chevron_right_rounded,
                                            color: ColorTokens.textSecondary,
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 10),
                                      Wrap(
                                        spacing: 10,
                                        runSpacing: 6,
                                        children: [
                                          _metaChip(
                                            Icons.access_time_rounded,
                                            visitTime,
                                          ),
                                          _metaChip(
                                            Icons.local_hospital_outlined,
                                            clinicName,
                                          ),
                                          _metaChip(
                                            Icons.medication_outlined,
                                            '$medCount medicine${medCount == 1 ? '' : 's'}',
                                          ),
                                        ],
                                      ),
                                      if (notes.isNotEmpty) ...[
                                        const SizedBox(height: 8),
                                        Text(
                                          notes,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            color: ColorTokens.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }

  Widget _metaChip(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: ColorTokens.background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: ColorTokens.primaryBlue),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: ColorTokens.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
