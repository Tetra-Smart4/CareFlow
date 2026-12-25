import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/color_tokens.dart';
import '../../../models/medication_reminder.dart';
import '../../../repositories/medication_reminder_repository.dart';
import '../../../repositories/prescription_repository.dart';
import '../../../widgets/medication/doctor_reminder_timing_section.dart';
import '../../../widgets/medication/simple_medication_pickers.dart';

class DoctorPrescriptionScreen extends StatefulWidget {
  const DoctorPrescriptionScreen({super.key});

  @override
  State<DoctorPrescriptionScreen> createState() =>
      _DoctorPrescriptionScreenState();
}

class _DoctorPrescriptionScreenState extends State<DoctorPrescriptionScreen> {
  final List<Map<String, dynamic>> _medicines = [];
  final TextEditingController _medCtrl = TextEditingController();
  final TextEditingController _dosageCtrl =
      TextEditingController(text: '1 tablet');
  final TextEditingController _durationCtrl =
      TextEditingController(text: '5 Days');

  double _doseQuantity = 1.0;
  String _doseUnit = 'tablet';
  double _doseStep = 0.5;
  int _durationDays = 5;

  bool _addToReminders = true;
  List<String> _reminderTimes = ['09:00', '21:00'];
  String _mealInstruction = 'After food';
  bool _saving = false;

  String? _patientId;
  String _patientName = 'Patient';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is Map) {
      _patientId = (args['patient_id'] ?? args['patientId'])?.toString();
      final name = (args['patient_name'] ?? args['patientName'])?.toString();
      if (name != null && name.trim().isNotEmpty) {
        _patientName = name.trim();
      }
    } else if (args is String && args.isNotEmpty) {
      _patientId = args;
    }
  }

  void _add() {
    final text = _medCtrl.text.trim();
    if (text.isEmpty) return;

    setState(() {
      _medicines.add({
        'medicine_name': text,
        'dosage': _dosageCtrl.text.trim().isEmpty
            ? '1 tablet'
            : _dosageCtrl.text.trim(),
        'duration': _durationCtrl.text.trim().isEmpty
            ? '5 Days'
            : _durationCtrl.text.trim(),
        'meal_instruction': _mealInstruction,
        'add_to_reminders': _addToReminders,
        'reminder_times': List<String>.from(_reminderTimes),
      });
      _medCtrl.clear();
    });
  }

  Future<void> _savePrescription() async {
    if (_medicines.isEmpty) {
      if (_medCtrl.text.trim().isNotEmpty) {
        _add();
      } else {
        Navigator.pop(context);
        return;
      }
    }

    if (_patientId == null || _patientId!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Prescription updated locally (no patient selected).'),
        ),
      );
      Navigator.pop(context);
      return;
    }

    setState(() => _saving = true);
    try {
      final client = Supabase.instance.client;
      final doctor = client.auth.currentUser;
      if (doctor == null) {
        throw Exception('Please sign in as a doctor first.');
      }

      String docName = '';
      try {
        final prof = await client
            .from('profiles')
            .select('full_name')
            .eq('id', doctor.id)
            .maybeSingle();
        docName = (prof?['full_name'] ?? '').toString().trim();
      } catch (_) {}

      final reminderRepo = MedicationReminderRepository();
      final rxRepo = PrescriptionRepository();
      final now = DateTime.now();

      for (final med in _medicines) {
        final durationStr = (med['duration'] ?? '5 Days').toString();
        final durMatch = RegExp(r'(\d+)').firstMatch(durationStr);
        final durDays =
            durMatch != null ? (int.tryParse(durMatch.group(1)!) ?? 5) : 5;
        final endDate = DateTime(now.year, now.month, now.day)
            .add(Duration(days: (durDays - 1).clamp(0, 90)));
        final times = List<String>.from(med['reminder_times'] as List);
        final meal = (med['meal_instruction'] ?? 'After food').toString();
        final medName = (med['medicine_name'] ?? '').toString();
        final dosage = (med['dosage'] ?? '1 tablet').toString();

        final createdRx = await rxRepo.create({
          'patient_id': _patientId,
          'doctor_id': doctor.id,
          'added_by_role': 'doctor',
          'medicine_name': medName,
          'dosage': dosage,
          'timing_label': meal,
          'duration': durationStr,
          'instructions': meal,
          'start_date': MedicationReminder.formatDateIso(now),
          'end_date': MedicationReminder.formatDateIso(endDate),
          'administration_times': times,
          'status': 'active',
        });
        final rxId = createdRx['id']?.toString();
        if (rxId == null || rxId.isEmpty) {
          throw Exception('Prescription record could not be saved.');
        }

        if (med['add_to_reminders'] == true) {
          await reminderRepo.createReminder(
            patientId: _patientId!,
            addedByUserId: doctor.id,
            source: 'doctor',
            medicineName: medName,
            dosage: dosage,
            mealInstruction: meal,
            reminderTimes: times,
            startDate: now,
            endDate: endDate,
            prescriptionId: rxId,
            doctorName: docName.isNotEmpty ? docName : null,
          );
        }
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Prescription & reminders saved for $_patientName.'),
          backgroundColor: ColorTokens.careGreen,
        ),
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save prescription: $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _medCtrl.dispose();
    _dosageCtrl.dispose();
    _durationCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Prescription • $_patientName')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _medCtrl,
            decoration: const InputDecoration(
              labelText: 'Medicine Name',
              hintText: 'e.g. Amoxicillin 500mg',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          SimpleDoseQuantityStepper(
            quantity: _doseQuantity,
            unit: _doseUnit,
            step: _doseStep,
            onStepChanged: (s) => setState(() => _doseStep = s),
            onQuantityChanged: (q) => setState(() {
              _doseQuantity = q;
              _dosageCtrl.text =
                  SimpleDoseQuantityStepper.formatDoseSummary(q, _doseUnit);
            }),
            onUnitChanged: (u) => setState(() {
              _doseUnit = u;
              _dosageCtrl.text =
                  SimpleDoseQuantityStepper.formatDoseSummary(_doseQuantity, u);
            }),
          ),
          const SizedBox(height: 10),
          SimpleDaysStepperWheel(
            days: _durationDays,
            onChanged: (d) => setState(() {
              _durationDays = d;
              _durationCtrl.text = d == 1 ? '1 Day' : '$d Days';
            }),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('doctor_rx_dosage_field'),
                  controller: _dosageCtrl,
                  onChanged: (v) {
                    final parsed = SimpleDoseQuantityStepper.parseDoseText(v);
                    setState(() {
                      _doseQuantity = parsed.quantity;
                      _doseUnit = parsed.unit;
                    });
                  },
                  decoration: const InputDecoration(
                    labelText: 'Custom Dosage',
                    hintText: 'e.g. 1 tablet / 5 ml',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  key: const Key('doctor_rx_duration_field'),
                  controller: _durationCtrl,
                  onChanged: (v) {
                    final m = RegExp(r'(\d+)').firstMatch(v);
                    final parsed = m != null ? int.tryParse(m.group(1)!) : null;
                    if (parsed != null && parsed >= 1 && parsed <= 180) {
                      setState(() => _durationDays = parsed);
                    }
                  },
                  decoration: const InputDecoration(
                    labelText: 'Duration Label',
                    hintText: 'e.g. 5 Days',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          DoctorReminderTimingSection(
            addToReminders: _addToReminders,
            onToggleChanged: (v) => setState(() => _addToReminders = v),
            selectedTimes: _reminderTimes,
            onTimesChanged: (times) => setState(() => _reminderTimes = times),
            mealInstruction: _mealInstruction,
            onMealInstructionChanged: (m) =>
                setState(() => _mealInstruction = m),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _add,
            icon: const Icon(Icons.add_circle_outline),
            label: const Text('Add Medicine'),
          ),
          const SizedBox(height: 16),
          if (_medicines.isEmpty)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Column(
                  children: [
                    Icon(Icons.medication_outlined, size: 48, color: Colors.grey),
                    SizedBox(height: 12),
                    Text(
                      'No Medicines Added Yet',
                      style: TextStyle(
                        color: Colors.grey,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Enter a medicine, pick reminder times, and tap Add Medicine.',
                      style: TextStyle(color: Colors.grey, fontSize: 12),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            )
          else
            for (final med in _medicines)
              Card(
                child: ListTile(
                  leading: const Icon(
                    Icons.medication_outlined,
                    color: ColorTokens.careGreen,
                  ),
                  title: Text('${med['medicine_name']} (${med['dosage']})'),
                  subtitle: Text(
                    med['add_to_reminders'] == true
                        ? '${med['meal_instruction']} • ${med['duration']} • Reminders: ${(med['reminder_times'] as List).map((t) => MedicationReminder.formatTime12h(t.toString())).join(', ')}'
                        : '${med['meal_instruction']} • ${med['duration']} • No reminders',
                  ),
                  trailing: const Chip(
                    avatar: Icon(Icons.lock_outline_rounded, size: 14),
                    label: Text('Added', style: TextStyle(fontSize: 11)),
                  ),
                ),
              ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: _saving ? null : _savePrescription,
            style: ElevatedButton.styleFrom(
              backgroundColor: ColorTokens.primaryBlue,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            child: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Text(
                    'Save Prescription',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
          ),
        ],
      ),
    );
  }
}
