import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../repositories/clinic_repository.dart';
import '../../../repositories/doctor_repository.dart';
import '../../../services/appointment_service.dart';

class BookAppointmentScreen extends StatefulWidget {
  final Map<String, dynamic>? initialArgsForTesting;
  final Future<List<Map<String, dynamic>>> Function()?
      availableDoctorsLoaderForTesting;
  final Future<List<String>> Function(String doctorId, DateTime date, String? clinicId)?
      slotsLoaderForTesting;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> payload)?
      onBookForTesting;

  const BookAppointmentScreen({
    super.key,
    this.initialArgsForTesting,
    this.availableDoctorsLoaderForTesting,
    this.slotsLoaderForTesting,
    this.onBookForTesting,
  });

  @override
  State<BookAppointmentScreen> createState() => _BookAppointmentScreenState();
}

class _BookAppointmentScreenState extends State<BookAppointmentScreen> {
  final AppointmentService appointmentService = AppointmentService();
  final DoctorRepository doctorRepository = DoctorRepository();
  final TextEditingController reasonController = TextEditingController();

  String? doctorId;
  String doctorName = 'Select Doctor';
  String? clinicName;
  num? approvedFee;

  List<Map<String, dynamic>> _availableDoctors = [];
  bool _loadingDoctors = false;

  DateTime selectedDate = DateTime.now().add(const Duration(days: 1));
  String selectedTime = '';

  bool isBooking = false;
  bool isLoadingClinic = true;
  bool _loadingSlots = false;

  String? clinicId;
  List<int> _availableDays = const [];
  String? errorMessage;

  List<String> timeSlots = const [];

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readArguments();
    });
  }

  @override
  void dispose() {
    reasonController.dispose();
    super.dispose();
  }

  void _readArguments() {
    final arguments = widget.initialArgsForTesting ??
        ModalRoute.of(context)?.settings.arguments;

    if (arguments is Map) {
      final argsMap = Map<String, dynamic>.from(arguments);
      final receivedDoctorId =
          (argsMap['doctorId'] ?? argsMap['doctor_id'] ?? argsMap['id'])
              ?.toString();
      final receivedDoctorName = (argsMap['doctorName'] ??
              argsMap['doctor_name'] ??
              argsMap['full_name'] ??
              argsMap['name'])
          ?.toString();
      final receivedClinicId =
          (argsMap['clinicId'] ?? argsMap['clinic_id'])?.toString();
      final receivedClinicName =
          (argsMap['clinicName'] ?? argsMap['clinic_name'])?.toString();
      final receivedFee = ClinicRepository.extractFeeValue(argsMap);
      final receivedDays = argsMap['available_days'] is List
          ? List<int>.from(argsMap['available_days'] as List)
          : <int>[];

      if (receivedDoctorId != null && receivedDoctorId.isNotEmpty) {
        setState(() {
          doctorId = receivedDoctorId;
          if (receivedDoctorName != null &&
              receivedDoctorName.trim().isNotEmpty) {
            doctorName = receivedDoctorName.trim();
          }
          if (receivedClinicId != null && receivedClinicId.isNotEmpty) {
            clinicId = receivedClinicId;
          }
          if (receivedClinicName != null &&
              receivedClinicName.trim().isNotEmpty) {
            clinicName = receivedClinicName.trim();
          }
          if (receivedFee != null) {
            approvedFee = receivedFee;
          }
          if (receivedDays.isNotEmpty) {
            _availableDays = receivedDays;
            if (!_availableDays.contains(selectedDate.weekday)) {
              final upcoming = _nextSevenDays();
              selectedDate = upcoming.firstWhere(
                (d) => _availableDays.contains(d.weekday),
                orElse: () => selectedDate,
              );
            }
          }
        });
        if (receivedClinicId != null && receivedClinicId.isNotEmpty) {
          setState(() => isLoadingClinic = false);
          _loadSlots();
          if ((receivedFee == null || receivedFee == 0) &&
              widget.initialArgsForTesting == null) {
            _loadDoctorFeeAndSchedule(receivedDoctorId, receivedClinicId);
          }
        } else {
          _loadClinicForDoctor(receivedDoctorId);
        }
        return;
      }
    }

    _loadAvailableDoctors();
  }

  Future<void> _loadDoctorFeeAndSchedule(
    String targetDoctorId,
    String targetClinicId,
  ) async {
    try {
      final client = Supabase.instance.client;
      final feesMap = await ClinicRepository.safeLoadClinicDoctorFees(
        client: client,
        clinicId: targetClinicId,
        doctorIds: [targetDoctorId],
      );
      num? cdFee;
      num? docFee;
      String? resolvedCName = clinicName;
      try {
        final cd = await client
            .from('clinic_doctors')
            .select('consultation_fee')
            .eq('clinic_id', targetClinicId)
            .eq('doctor_id', targetDoctorId)
            .maybeSingle();
        if (cd != null) cdFee = ClinicRepository.extractFeeValue(cd);
      } catch (_) {}
      try {
        final d = await client
            .from('doctors')
            .select('consultation_fee')
            .eq('id', targetDoctorId)
            .maybeSingle();
        if (d != null) docFee = ClinicRepository.extractFeeValue(d);
      } catch (_) {}
      if (resolvedCName == null || resolvedCName.isEmpty) {
        try {
          final c = await client
              .from('clinics')
              .select('name')
              .eq('id', targetClinicId)
              .maybeSingle();
          resolvedCName = c?['name']?.toString();
        } catch (_) {}
      }
      final bestFee = ClinicRepository.pickPreferredFee([
        feesMap[targetDoctorId],
        cdFee,
        docFee,
        approvedFee,
      ]);
      if (!mounted) return;
      setState(() {
        clinicName = resolvedCName;
        if (bestFee > 0 || approvedFee == null) {
          approvedFee = bestFee;
        }
      });
    } catch (_) {}
  }

  Future<void> _loadAvailableDoctors() async {
    setState(() {
      _loadingDoctors = true;
      isLoadingClinic = true;
      errorMessage = null;
    });

    try {
      var docs = widget.availableDoctorsLoaderForTesting != null
          ? await widget.availableDoctorsLoaderForTesting!()
          : await doctorRepository.discoverApprovedClinicDoctors();
      if (docs.isEmpty && widget.availableDoctorsLoaderForTesting == null) {
        docs = await doctorRepository.list();
      }
      if (!mounted) return;

      if (docs.isEmpty) {
        setState(() {
          _availableDoctors = [];
          _loadingDoctors = false;
          isLoadingClinic = false;
          errorMessage = 'No active doctors are available in approved clinics yet.';
        });
        return;
      }

      final firstDoc = docs.first;
      final pickedAvailableDays = firstDoc['available_days'] is List
          ? List<int>.from(firstDoc['available_days'] as List)
          : <int>[];
      setState(() {
        _availableDoctors = docs;
        _loadingDoctors = false;
        doctorId = firstDoc['id']?.toString();
        doctorName = firstDoc['full_name']?.toString() ?? 'Doctor';
        clinicId = firstDoc['clinic_id']?.toString();
        clinicName = firstDoc['clinic_name']?.toString();
        approvedFee = ClinicRepository.extractFeeValue(firstDoc);
        _availableDays = pickedAvailableDays;
        if (_availableDays.isNotEmpty &&
            !_availableDays.contains(selectedDate.weekday)) {
          final upcoming = _nextSevenDays();
          final match = upcoming.firstWhere(
            (d) => _availableDays.contains(d.weekday),
            orElse: () => selectedDate,
          );
          selectedDate = match;
        }
      });

      if (clinicId != null && clinicId!.isNotEmpty) {
        setState(() => isLoadingClinic = false);
        await _loadSlots();
      } else if (doctorId != null && doctorId!.isNotEmpty) {
        await _loadClinicForDoctor(doctorId!);
      } else {
        setState(() => isLoadingClinic = false);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingDoctors = false;
        isLoadingClinic = false;
        errorMessage = 'Unable to load available doctors.';
      });
    }
  }

  Future<void> _loadClinicForDoctor(String selectedDoctorId) async {
    setState(() {
      isLoadingClinic = true;
      errorMessage = null;
    });

    try {
      final rowsRaw = await Supabase.instance.client
          .from('clinic_doctors')
          .select('clinic_id, consultation_fee, status, active')
          .eq('doctor_id', selectedDoctorId);
      final rows = List<Map<String, dynamic>>.from(rowsRaw);
      final blocked = {'rejected', 'suspended', 'removed', 'inactive'};
      final validRows = rows.where((r) {
        final st = (r['status'] ?? 'active').toString().toLowerCase();
        return !blocked.contains(st);
      }).toList();
      validRows.sort((a, b) {
        final aActive = a['active'] == true ? 0 : 1;
        final bActive = b['active'] == true ? 0 : 1;
        return aActive.compareTo(bActive);
      });
      var result = validRows.isNotEmpty ? validRows.first : null;

      if (!mounted) return;

      if (result == null || result['clinic_id'] == null) {
        setState(() {
          clinicId = null;
          isLoadingClinic = false;
          timeSlots = const [];
          selectedTime = '';
          errorMessage = 'This doctor does not currently have an active clinic association.';
        });
        return;
      }

      final resolvedCid = result['clinic_id'].toString();
      String? resolvedClinicName = clinicName;
      num? resolvedFee = approvedFee;
      try {
        final clin = await Supabase.instance.client
            .from('clinics')
            .select('name, status, is_approved')
            .eq('id', resolvedCid)
            .maybeSingle();
        if (clin != null) {
          final clinStatus = (clin['status'] ?? '').toString().toLowerCase();
          final clinApproved = clin['is_approved'] == true || clinStatus == 'approved';
          if (!clinApproved || clinStatus == 'rejected' || clinStatus == 'suspended') {
            setState(() {
              clinicId = null;
              isLoadingClinic = false;
              timeSlots = const [];
              selectedTime = '';
              errorMessage = 'The assigned clinic is not currently approved for bookings.';
            });
            return;
          }
          resolvedClinicName = clin['name']?.toString();
        }
        final safeFees = await ClinicRepository.safeLoadClinicDoctorFees(
          client: Supabase.instance.client,
          clinicId: resolvedCid,
          doctorIds: [selectedDoctorId],
        );
        if (safeFees[selectedDoctorId] != null) {
          resolvedFee = safeFees[selectedDoctorId];
        } else {
          resolvedFee ??= ClinicRepository.extractFeeValue(result) ?? 0;
        }
      } catch (_) {}

      if (!mounted) return;
      setState(() {
        clinicId = resolvedCid;
        clinicName = resolvedClinicName;
        approvedFee = resolvedFee;
        isLoadingClinic = false;
        errorMessage = null;
      });
      await _loadSlots();
    } catch (error) {
      if (!mounted) return;

      setState(() {
        clinicId = null;
        isLoadingClinic = false;
        errorMessage = 'Unable to load the doctor clinic.';
      });
    }
  }

  Future<void> _loadSlots() async {
    if (doctorId == null || doctorId!.isEmpty) return;
    setState(() {
      _loadingSlots = true;
    });

    try {
      final fetched = widget.slotsLoaderForTesting != null
          ? await widget.slotsLoaderForTesting!(
              doctorId!,
              selectedDate,
              clinicId,
            )
          : await appointmentService.getAvailableSlots(
              doctorId: doctorId!,
              date: selectedDate,
              clinicId: clinicId,
            );
      if (!mounted) return;
      setState(() {
        timeSlots = fetched;
        selectedTime = fetched.contains(selectedTime)
            ? selectedTime
            : (fetched.isNotEmpty ? fetched.first : '');
        _loadingSlots = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        timeSlots = const [];
        selectedTime = '';
        _loadingSlots = false;
      });
    }
  }

  Future<void> _bookAppointment() async {
    if (isBooking) {
      return;
    }

    if (doctorId == null || doctorId!.isEmpty) {
      _showMessage('Doctor information is missing.');
      return;
    }

    if (clinicId == null || clinicId!.isEmpty) {
      _showMessage('Clinic information is missing.');
      return;
    }

    if (selectedTime.isEmpty) {
      _showMessage('Please choose an available time slot.');
      return;
    }

    if (widget.onBookForTesting != null) {
      setState(() {
        isBooking = true;
        errorMessage = null;
      });
      try {
        final reason = reasonController.text.trim();
        final appointment = await widget.onBookForTesting!({
          'patient_id': 'test-patient',
          'doctor_id': doctorId!,
          'clinic_id': clinicId!,
          'appointment_date': _formatDateForDatabase(selectedDate),
          'appointment_time': _formatTimeForDatabase(selectedTime),
          'reason': reason.isEmpty ? null : reason,
          'fee': approvedFee ?? 0,
        });
        if (!mounted) return;
        Navigator.pushNamed(
          context,
          '/patient/appointments/success',
          arguments: {
            'appointment': appointment,
            'doctorId': doctorId,
            'doctorName': doctorName,
            'clinicName': clinicName,
            'fee': approvedFee ?? appointment['fee'],
            'appointmentDate': selectedDate,
            'appointmentTime': selectedTime,
          },
        );
      } catch (e) {
        if (!mounted) return;
        setState(() {
          isBooking = false;
          errorMessage = e.toString();
        });
      }
      return;
    }

    final user = Supabase.instance.client.auth.currentUser;

    if (user == null) {
      _showMessage('Please log in again before booking an appointment.');
      return;
    }

    setState(() {
      isBooking = true;
      errorMessage = null;
    });

    try {
      final appointment = await appointmentService.bookAppointment(
        patientId: user.id,
        doctorId: doctorId!,
        clinicId: clinicId!,
        appointmentDate: _formatDateForDatabase(selectedDate),
        appointmentTime: _formatTimeForDatabase(selectedTime),
        reason: reasonController.text.trim().isEmpty
            ? null
            : reasonController.text.trim(),
        fee: approvedFee,
      );

      if (!mounted) return;

      final bookedFee = ClinicRepository.pickPreferredFee([
        ClinicRepository.extractFeeValue(appointment),
        approvedFee,
      ]);

      Navigator.pushNamed(
        context,
        '/patient/appointments/success',
        arguments: {
          'appointment': appointment,
          'doctorId': doctorId,
          'doctorName': doctorName,
          'clinicName': clinicName,
          'fee': bookedFee,
          'appointmentDate': selectedDate,
          'appointmentTime': selectedTime,
        },
      );
    } on PostgrestException catch (error) {
      if (!mounted) return;

      setState(() {
        isBooking = false;
        errorMessage = error.message;
      });

      _showMessage(error.message);
    } catch (error) {
      if (!mounted) return;

      setState(() {
        isBooking = false;
        errorMessage = error.toString();
      });

      _showMessage('Unable to book the appointment. Please try again.');
    }
  }

  String _formatDateForDatabase(DateTime date) {
    final year = date.year.toString().padLeft(4, '0');
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');

    return '$year-$month-$day';
  }

  String _formatTimeForDatabase(String time) {
    final parts = time.split(' ');
    final hourMinute = parts[0].split(':');

    int hour = int.parse(hourMinute[0]);
    final minute = int.parse(hourMinute[1]);
    final period = parts[1];

    if (period == 'AM' && hour == 12) {
      hour = 0;
    }

    if (period == 'PM' && hour != 12) {
      hour += 12;
    }

    return '${hour.toString().padLeft(2, '0')}:'
        '${minute.toString().padLeft(2, '0')}:00';
  }

  String _formatDateForDisplay(DateTime date) {
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];

    return '${months[date.month - 1]} ${date.day}, ${date.year}';
  }

  String _formatWeekday(DateTime date) {
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

    return weekdays[date.weekday - 1];
  }

  String _formatShortDate(DateTime date) {
    return '${_formatWeekday(date)} ${date.day}';
  }

  List<DateTime> _nextSevenDays() {
    final today = DateTime.now();

    return List.generate(
      14,
      (index) => DateTime(
        today.year,
        today.month,
        today.day,
      ).add(Duration(days: index + 1)),
    );
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dates = _nextSevenDays();

    return Scaffold(
      appBar: AppBar(title: const Text('Book In-Clinic Visit')),
      body: _loadingDoctors
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_availableDoctors.isNotEmpty) ...[
                  const Text(
                    'Select Doctor',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                  ),
                  const SizedBox(height: 8),
                  InputDecorator(
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: doctorId,
                        isExpanded: true,
                        items: _availableDoctors.map((doc) {
                          final id = doc['id']?.toString() ?? '';
                          final name = doc['full_name']?.toString() ?? 'Doctor';
                          return DropdownMenuItem<String>(
                            value: id,
                            child: Text(
                              name.toLowerCase().startsWith('dr.')
                                  ? name
                                  : 'Dr. $name',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }).toList(),
                        onChanged: (newId) {
                          if (newId == null || newId == doctorId) return;
                          final picked = _availableDoctors.firstWhere(
                            (d) => d['id']?.toString() == newId,
                            orElse: () => {},
                          );
                          final pickedAvailableDays = picked['available_days'] is List
                              ? List<int>.from(picked['available_days'] as List)
                              : <int>[];
                          setState(() {
                            doctorId = newId;
                            doctorName =
                                picked['full_name']?.toString() ?? 'Doctor';
                            clinicName = picked['clinic_name']?.toString();
                            approvedFee =
                                ClinicRepository.extractFeeValue(picked);
                            _availableDays = pickedAvailableDays;
                            if (_availableDays.isNotEmpty &&
                                !_availableDays.contains(selectedDate.weekday)) {
                              final upcoming = _nextSevenDays();
                              selectedDate = upcoming.firstWhere(
                                (d) => _availableDays.contains(d.weekday),
                                orElse: () => selectedDate,
                              );
                            }
                          });
                          final pickedCid = picked['clinic_id']?.toString();
                          if (pickedCid != null && pickedCid.isNotEmpty) {
                            setState(() {
                              clinicId = pickedCid;
                              isLoadingClinic = false;
                            });
                            _loadSlots();
                          } else {
                            _loadClinicForDoctor(newId);
                          }
                        },
                      ),
                    ),
                  ),
                  if (clinicName != null && clinicName!.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      '$clinicName${approvedFee != null ? ' • Fee: ₹$approvedFee' : ''}',
                      style: const TextStyle(fontSize: 13, color: Colors.grey),
                    ),
                  ],
                  if (_availableDays.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Available Days: ${_availableDays.map((d) => const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][d - 1]).join(', ')}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.green,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                ] else ...[
                  Text(
                    doctorName,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (clinicName != null && clinicName!.isNotEmpty)
                        clinicName!
                      else
                        'CareFlow Doctor',
                      if (approvedFee != null) 'Fee: ₹$approvedFee',
                    ].join(' • '),
                    style: const TextStyle(color: Colors.grey, fontSize: 15),
                  ),
                  const SizedBox(height: 20),
                ],

                if (errorMessage != null)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          const Icon(Icons.info_outline),
                          const SizedBox(width: 10),
                          Expanded(child: Text(errorMessage!)),
                        ],
                      ),
                    ),
                  ),

          const SizedBox(height: 8),

          Text(
            _formatDateForDisplay(selectedDate),
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
          ),

          const SizedBox(height: 12),

          SizedBox(
            height: 58,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: dates.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final date = dates[index];

                final isSelected =
                    date.year == selectedDate.year &&
                    date.month == selectedDate.month &&
                    date.day == selectedDate.day;

                return ChoiceChip(
                  label: Text(_formatShortDate(date)),
                  selected: isSelected,
                  onSelected: (_) {
                    setState(() {
                      selectedDate = date;
                    });
                    _loadSlots();
                  },
                );
              },
            ),
          ),

          const SizedBox(height: 24),

          const Text(
            'Available Time Slots',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
          ),

          const SizedBox(height: 10),

          if (_loadingSlots)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (timeSlots.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'No available time slots for this date. Please select another day.',
                style: TextStyle(color: Colors.grey),
              ),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: timeSlots.map((time) {
                return ChoiceChip(
                  label: Text(time),
                  selected: selectedTime == time,
                  onSelected: (_) {
                    setState(() {
                      selectedTime = time;
                    });
                  },
                );
              }).toList(),
            ),

          const SizedBox(height: 20),

          TextField(
            controller: reasonController,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Reason for Visit (Optional)',
              hintText: 'E.g. fever, follow-up, general checkup',
              alignLabelWithHint: true,
              border: OutlineInputBorder(),
            ),
          ),

          const SizedBox(height: 16),

          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.blue.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.blue.withValues(alpha: 0.2)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Consultation Fee',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                Text(
                  approvedFee != null && approvedFee! > 0
                      ? '₹$approvedFee'
                      : '₹0 (Clinic Standard)',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                    color: Colors.blue,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          SizedBox(
            width: double.infinity,
            height: 52,
            child: FilledButton(
              onPressed: isBooking ||
                      isLoadingClinic ||
                      _loadingSlots ||
                      selectedTime.isEmpty ||
                      clinicId == null
                  ? null
                  : _bookAppointment,
              child: isBooking
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : Text(
                      isLoadingClinic
                          ? 'Loading Clinic...'
                          : 'Book Clinic Visit',
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
