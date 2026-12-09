import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/color_tokens.dart';
import '../../../repositories/doctor_repository.dart';

class ManageDoctorAvailabilityScreen extends StatefulWidget {
  const ManageDoctorAvailabilityScreen({super.key});

  @override
  State<ManageDoctorAvailabilityScreen> createState() =>
      _ManageDoctorAvailabilityScreenState();
}

class _ManageDoctorAvailabilityScreenState
    extends State<ManageDoctorAvailabilityScreen> {
  final DoctorRepository _doctorRepo = DoctorRepository();

  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _availability = [];
  List<Map<String, dynamic>> _clinics = [];
  String? _clinicId;

  final List<String> _days = const [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  @override
  void initState() {
    super.initState();
    _loadAvailability();
  }

  Future<void> _loadAvailability() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final user = Supabase.instance.client.auth.currentUser;
      if (user == null) {
        if (mounted) setState(() => _loading = false);
        return;
      }

      final assocs = await _doctorRepo.getDoctorClinicAssociations(user.id);
      _clinics = assocs;
      if (_clinicId == null && assocs.isNotEmpty) {
        _clinicId = assocs.first['clinic_id']?.toString();
      }

      final data = await _doctorRepo.getConsultationSchedule(
        user.id,
        clinicId: _clinicId,
      );

      if (mounted) {
        setState(() {
          _availability = data;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error =
              'Unable to load availability. Please configure your Consultation Schedule in Doctor Profile.';
        });
      }
    }
  }

  Future<void> _saveDay(
    int dayIndex,
    bool enabled,
    TimeOfDay start,
    TimeOfDay end,
  ) async {
    User? user;
    try {
      user = Supabase.instance.client.auth.currentUser;
    } catch (_) {}
    if (user == null) return;

    try {
      final currentEnabled = _availability
          .map((a) => int.tryParse(a['day_of_week']?.toString() ?? ''))
          .whereType<int>()
          .toSet();
      if (enabled) {
        currentEnabled.add(dayIndex);
      } else {
        currentEnabled.remove(dayIndex);
      }

      final startStr =
          '${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')}:00';
      final endStr =
          '${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}:00';

      if (_clinicId != null && _clinicId!.isNotEmpty) {
        if (!enabled) {
          await Supabase.instance.client
              .from('careflow_doctor_availability')
              .delete()
              .eq('doctor_id', user.id)
              .eq('clinic_id', _clinicId!)
              .eq('day_of_week', dayIndex);
        } else {
          await Supabase.instance.client
              .from('careflow_doctor_availability')
              .upsert({
                'doctor_id': user.id,
                'clinic_id': _clinicId!,
                'day_of_week': dayIndex,
                'start_time': startStr,
                'end_time': endStr,
                'slot_duration_minutes': 30,
              }, onConflict: 'doctor_id, clinic_id, day_of_week');
        }
      } else {
        await _doctorRepo.saveConsultationSchedule(
          doctorId: user.id,
          enabledDays: currentEnabled,
          startTime24: startStr,
          endTime24: endStr,
        );
      }

      await _loadAvailability();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Availability updated')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to update availability')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ColorTokens.background,
      appBar: AppBar(title: const Text('Working Hours')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: ColorTokens.muted),
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (_clinics.length > 1) ...[
                      DropdownButtonFormField<String>(
                        initialValue: _clinicId,
                        decoration: const InputDecoration(
                          labelText: 'Clinic',
                          border: OutlineInputBorder(),
                          filled: true,
                          fillColor: Colors.white,
                        ),
                        items: _clinics
                            .map(
                              (c) => DropdownMenuItem(
                                value: c['clinic_id']?.toString(),
                                child: Text(
                                  c['clinic_name']?.toString() ?? 'Clinic',
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          setState(() => _clinicId = v);
                          _loadAvailability();
                        },
                      ),
                      const SizedBox(height: 12),
                    ],
                    for (int index = 0; index < 7; index++)
                      Builder(
                        builder: (context) {
                          final dayIndex = index + 1;
                          final dayRecord = _availability
                              .where((a) => a['day_of_week'] == dayIndex)
                              .firstOrNull;
                          final isEnabled = dayRecord != null;

                          var start = const TimeOfDay(hour: 9, minute: 0);
                          var end = const TimeOfDay(hour: 17, minute: 0);

                          if (dayRecord != null) {
                            try {
                              final s =
                                  dayRecord['start_time'].toString().split(':');
                              final e =
                                  dayRecord['end_time'].toString().split(':');
                              start = TimeOfDay(
                                hour: int.parse(s[0]),
                                minute: int.parse(s[1]),
                              );
                              end = TimeOfDay(
                                hour: int.parse(e[0]),
                                minute: int.parse(e[1]),
                              );
                            } catch (_) {}
                          }

                          return Card(
                            margin: const EdgeInsets.only(bottom: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: const BorderSide(color: ColorTokens.border),
                            ),
                            elevation: 0,
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Row(
                                children: [
                                  Switch(
                                    value: isEnabled,
                                    onChanged: (v) =>
                                        _saveDay(dayIndex, v, start, end),
                                  ),
                                  const SizedBox(width: 8),
                                  SizedBox(
                                    width: 90,
                                    child: Text(
                                      _days[index],
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  if (isEnabled) ...[
                                    Expanded(
                                      child: InkWell(
                                        onTap: () async {
                                          final t = await showTimePicker(
                                            context: context,
                                            initialTime: start,
                                          );
                                          if (t != null) {
                                            _saveDay(dayIndex, true, t, end);
                                          }
                                        },
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 8,
                                          ),
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            color: ColorTokens.lightBlue,
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            '${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')}',
                                          ),
                                        ),
                                      ),
                                    ),
                                    const Padding(
                                      padding: EdgeInsets.symmetric(horizontal: 8),
                                      child: Text('to'),
                                    ),
                                    Expanded(
                                      child: InkWell(
                                        onTap: () async {
                                          final t = await showTimePicker(
                                            context: context,
                                            initialTime: end,
                                          );
                                          if (t != null) {
                                            _saveDay(dayIndex, true, start, t);
                                          }
                                        },
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 8,
                                          ),
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            color: ColorTokens.lightBlue,
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            '${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}',
                                          ),
                                        ),
                                      ),
                                    ),
                                  ] else ...[
                                    const Expanded(
                                      child: Text(
                                        'Closed',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: ColorTokens.muted,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
    );
  }
}
