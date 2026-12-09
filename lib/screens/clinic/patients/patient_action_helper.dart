import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/color_tokens.dart';
import '../../../repositories/clinic_repository.dart';
import '../../../repositories/doctor_repository.dart';
import '../../../repositories/notification_repository.dart';
import '../reports/upload_report_screen.dart';

/// Opens the clinic staff `+` action menu for a specific patient:
/// - Add Report (Blood Test / Lab PDF or Image)
/// - Add Prescription
/// - Add Patient Info / Notes
Future<void> showPatientPlusActionMenu({
  required BuildContext context,
  required String patientId,
  required String patientName,
  String? clinicId,
  List<Map<String, dynamic>>? clinicDoctors,
  VoidCallback? onSaved,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (sheetCtx) => SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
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
            const SizedBox(height: 14),
            Text(
              'Add for $patientName',
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: ColorTokens.darkNavy,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Saves directly to this patient\'s CareFlow account and notifies them.',
              style: TextStyle(fontSize: 12, color: ColorTokens.textSecondary),
            ),
            const SizedBox(height: 14),
            _PlusMenuOptionTile(
              key: const Key('plus_action_add_report'),
              icon: Icons.upload_file_rounded,
              title: 'Add Report',
              subtitle: 'Blood Test / Lab PDF or Image',
              color: ColorTokens.primaryBlue,
              bgColor: ColorTokens.lightBlue,
              onTap: () async {
                Navigator.pop(sheetCtx);
                final uploaded = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => UploadReportScreen(
                      initialPatientId: patientId,
                      initialPatientName: patientName,
                    ),
                  ),
                );
                if (uploaded == true) {
                  onSaved?.call();
                }
              },
            ),
            const SizedBox(height: 8),
            _PlusMenuOptionTile(
              key: const Key('plus_action_add_prescription'),
              icon: Icons.medication_rounded,
              title: 'Add Prescription',
              subtitle: 'Medicine, dosage, schedule & dose reminders',
              color: ColorTokens.careGreen,
              bgColor: ColorTokens.lightGreen,
              onTap: () async {
                Navigator.pop(sheetCtx);
                final saved = await showAddPrescriptionDialog(
                  context: context,
                  patientId: patientId,
                  clinicId: clinicId,
                  clinicDoctors: clinicDoctors,
                );
                if (saved) onSaved?.call();
              },
            ),
            const SizedBox(height: 8),
            _PlusMenuOptionTile(
              key: const Key('plus_action_add_notes'),
              icon: Icons.note_add_outlined,
              title: 'Add Patient Info / Notes',
              subtitle: 'Diagnosis, visit notes, vitals & clinical observations',
              color: ColorTokens.navy,
              bgColor: ColorTokens.lightBlue,
              onTap: () async {
                Navigator.pop(sheetCtx);
                final saved = await showAddPatientNotesDialog(
                  context: context,
                  patientId: patientId,
                  clinicId: clinicId,
                  clinicDoctors: clinicDoctors,
                );
                if (saved) onSaved?.call();
              },
            ),
          ],
        ),
        ),
      ),
    ),
  );
}

class _PlusMenuOptionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final Color bgColor;
  final VoidCallback onTap;

  const _PlusMenuOptionTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.bgColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: ColorTokens.border),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: bgColor,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: ColorTokens.darkNavy,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 12,
                        color: ColorTokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: ColorTokens.muted),
            ],
          ),
        ),
      ),
    );
  }
}

Future<List<Map<String, dynamic>>> _resolveClinicDoctors(
  String? clinicId,
  List<Map<String, dynamic>>? provided,
) async {
  if (provided != null && provided.isNotEmpty) return provided;
  if (clinicId == null || clinicId.isEmpty) return [];
  try {
    return await DoctorRepository().getByClinic(clinicId);
  } catch (_) {
    return [];
  }
}

Future<String?> _resolveClinicId(String? provided) async {
  if (provided != null && provided.isNotEmpty) return provided;
  try {
    final user = Supabase.instance.client.auth.currentUser;
    return await ClinicRepository().getCurrentUserClinicId() ?? user?.id;
  } catch (_) {
    return null;
  }
}

/// Dialog for clinic staff to add a prescription directly linked to `patient_id`.
Future<bool> showAddPrescriptionDialog({
  required BuildContext context,
  required String patientId,
  String? clinicId,
  List<Map<String, dynamic>>? clinicDoctors,
}) async {
  final medCtrl = TextEditingController();
  final dosageCtrl = TextEditingController();
  final durationCtrl = TextEditingController(text: '5 days');
  final instructionsCtrl = TextEditingController();
  String frequency = 'Twice Daily';
  final resolvedClinicId = await _resolveClinicId(clinicId);
  final doctors = await _resolveClinicDoctors(resolvedClinicId, clinicDoctors);
  String? selectedDoctorId =
      doctors.isNotEmpty ? doctors.first['id']?.toString() : null;
  bool saving = false;
  bool savedSuccess = false;

  if (!context.mounted) return false;

  List<String> timesForFrequency(String freq) {
    switch (freq) {
      case 'Once Daily':
        return ['08:00'];
      case 'Three Times Daily':
        return ['08:00', '14:00', '20:00'];
      case 'Twice Daily':
      default:
        return ['08:00', '20:00'];
    }
  }

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (dialogCtx, setDialogState) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Add Prescription'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (doctors.isNotEmpty) ...[
                DropdownButtonFormField<String>(
                  initialValue: selectedDoctorId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Prescribing Doctor',
                    border: OutlineInputBorder(),
                  ),
                  items: doctors.map((d) {
                    final dName = d['full_name'] ?? d['name'] ?? 'Doctor';
                    return DropdownMenuItem<String>(
                      value: d['id'].toString(),
                      child: Text('Dr. $dName'),
                    );
                  }).toList(),
                  onChanged: (val) =>
                      setDialogState(() => selectedDoctorId = val),
                ),
                const SizedBox(height: 10),
              ],
              TextField(
                controller: medCtrl,
                decoration: const InputDecoration(
                  labelText: 'Medicine Name *',
                  hintText: 'e.g., Paracetamol 500mg',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: dosageCtrl,
                decoration: const InputDecoration(
                  labelText: 'Dosage *',
                  hintText: 'e.g., 1 tablet',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: frequency,
                decoration: const InputDecoration(
                  labelText: 'Frequency',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'Once Daily', child: Text('Once Daily')),
                  DropdownMenuItem(value: 'Twice Daily', child: Text('Twice Daily')),
                  DropdownMenuItem(
                    value: 'Three Times Daily',
                    child: Text('Three Times Daily'),
                  ),
                ],
                onChanged: (val) {
                  if (val != null) setDialogState(() => frequency = val);
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: durationCtrl,
                decoration: const InputDecoration(
                  labelText: 'Duration',
                  hintText: 'e.g., 5 days',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: instructionsCtrl,
                decoration: const InputDecoration(
                  labelText: 'Instructions',
                  hintText: 'e.g., After food',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: saving
                ? null
                : () async {
                    final med = medCtrl.text.trim();
                    final dose = dosageCtrl.text.trim();
                    if (med.isEmpty || dose.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Please enter medicine name and dosage.'),
                        ),
                      );
                      return;
                    }
                    setDialogState(() => saving = true);
                    try {
                      final client = Supabase.instance.client;
                      final todayStr =
                          DateTime.now().toIso8601String().split('T').first;
                      final times = timesForFrequency(frequency);
                      final durationVal = durationCtrl.text.trim();
                      final instrVal = instructionsCtrl.text.trim();

                      final basePayload = <String, dynamic>{
                        'patient_id': patientId,
                        if (resolvedClinicId != null &&
                            resolvedClinicId.isNotEmpty)
                          'clinic_id': resolvedClinicId,
                        if (selectedDoctorId != null &&
                            selectedDoctorId!.isNotEmpty)
                          'doctor_id': selectedDoctorId,
                        'medicine_name': med,
                        'dosage': dose,
                        'frequency': frequency,
                        'duration': durationVal,
                        'instructions': instrVal,
                        'start_date': todayStr,
                        'administration_times': times,
                        'status': 'active',
                      };

                      Map<String, dynamic> createdRx;
                      try {
                        createdRx = await client
                            .from('careflow_prescriptions')
                            .insert({
                              ...basePayload,
                              'medicines': [
                                {
                                  'medicine_name': med,
                                  'dosage': dose,
                                  'frequency': frequency,
                                  'duration': durationVal,
                                  'instructions': instrVal,
                                },
                              ],
                            })
                            .select()
                            .single();
                      } catch (_) {
                        createdRx = await client
                            .from('careflow_prescriptions')
                            .insert(basePayload)
                            .select()
                            .single();
                      }

                      final rxId = createdRx['id']?.toString();
                      if (rxId != null && rxId.isNotEmpty) {
                        try {
                          await client.rpc(
                            'careflow_generate_doses_for_prescription',
                            params: {'p_prescription_id': rxId},
                          );
                        } catch (_) {}
                      }

                      await NotificationRepository().notifyPatient(
                        patientId: patientId,
                        title: 'New Prescription Added',
                        body:
                            '$med ($dose, $frequency) has been added to your CareFlow Medications.',
                        type: 'prescription',
                        referenceId: rxId,
                      );

                      savedSuccess = true;
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            backgroundColor: ColorTokens.careGreen,
                            content: Text(
                              'Prescription saved to patient account & patient notified.',
                            ),
                          ),
                        );
                      }
                    } catch (e) {
                      setDialogState(() => saving = false);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            backgroundColor: ColorTokens.error,
                            content: Text('Failed to save prescription: $e'),
                          ),
                        );
                      }
                    }
                  },
            child: saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Save Prescription'),
          ),
        ],
      ),
    ),
  );

  return savedSuccess;
}

/// Dialog for clinic staff to add patient info, visit summary, notes & vitals.
Future<bool> showAddPatientNotesDialog({
  required BuildContext context,
  required String patientId,
  String? clinicId,
  List<Map<String, dynamic>>? clinicDoctors,
}) async {
  final diagnosisCtrl = TextEditingController();
  final symptomsCtrl = TextEditingController();
  final notesCtrl = TextEditingController();
  final bpCtrl = TextEditingController();
  final hrCtrl = TextEditingController();
  final spo2Ctrl = TextEditingController();
  final resolvedClinicId = await _resolveClinicId(clinicId);
  final doctors = await _resolveClinicDoctors(resolvedClinicId, clinicDoctors);
  String? selectedDoctorId =
      doctors.isNotEmpty ? doctors.first['id']?.toString() : null;
  bool saving = false;
  bool savedSuccess = false;

  if (!context.mounted) return false;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (dialogCtx, setDialogState) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Add Patient Info / Notes'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (doctors.isNotEmpty) ...[
                DropdownButtonFormField<String>(
                  initialValue: selectedDoctorId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Attending Doctor',
                    border: OutlineInputBorder(),
                  ),
                  items: doctors.map((d) {
                    final dName = d['full_name'] ?? d['name'] ?? 'Doctor';
                    final spec = d['specialization'] ?? 'General';
                    return DropdownMenuItem<String>(
                      value: d['id'].toString(),
                      child: Text('Dr. $dName ($spec)'),
                    );
                  }).toList(),
                  onChanged: (val) =>
                      setDialogState(() => selectedDoctorId = val),
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: diagnosisCtrl,
                decoration: const InputDecoration(
                  labelText: 'Diagnosis / Assessment *',
                  hintText: 'e.g., Acute Viral Fever or Routine Checkup',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: symptomsCtrl,
                decoration: const InputDecoration(
                  labelText: 'Chief Complaint / Symptoms',
                  hintText: 'e.g., Fever, sore throat for 2 days',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: notesCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Patient Info, Clinical Notes & Advice',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: bpCtrl,
                      decoration: const InputDecoration(
                        labelText: 'BP',
                        hintText: '120/80',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: hrCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Pulse',
                        hintText: '76',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: spo2Ctrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'SpO2 %',
                        hintText: '98',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: saving
                ? null
                : () async {
                    final diag = diagnosisCtrl.text.trim();
                    if (diag.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Please enter a diagnosis or visit title.'),
                        ),
                      );
                      return;
                    }
                    setDialogState(() => saving = true);
                    try {
                      final client = Supabase.instance.client;
                      final todayStr =
                          DateTime.now().toIso8601String().split('T').first;
                      final payload = <String, dynamic>{
                        'patient_id': patientId,
                        if (resolvedClinicId != null &&
                            resolvedClinicId.isNotEmpty)
                          'clinic_id': resolvedClinicId,
                        if (selectedDoctorId != null &&
                            selectedDoctorId!.isNotEmpty)
                          'doctor_id': selectedDoctorId,
                        'consultation_date': todayStr,
                        'diagnosis': diag,
                        if (symptomsCtrl.text.trim().isNotEmpty)
                          'symptoms': symptomsCtrl.text.trim(),
                        if (notesCtrl.text.trim().isNotEmpty)
                          'notes': notesCtrl.text.trim(),
                      };

                      final created = await client
                          .from('careflow_consultations')
                          .insert(payload)
                          .select()
                          .single();
                      final consultationId = created['id']?.toString();

                      if (bpCtrl.text.trim().isNotEmpty ||
                          hrCtrl.text.trim().isNotEmpty ||
                          spo2Ctrl.text.trim().isNotEmpty) {
                        try {
                          await client
                              .from('careflow_consultation_vitals')
                              .insert({
                            'consultation_id': ?consultationId,
                            'patient_id': patientId,
                            'clinic_id': ?resolvedClinicId,
                            'doctor_id': ?selectedDoctorId,
                            if (bpCtrl.text.trim().isNotEmpty)
                              'blood_pressure': bpCtrl.text.trim(),
                            if (hrCtrl.text.trim().isNotEmpty)
                              'heart_rate': hrCtrl.text.trim(),
                            if (spo2Ctrl.text.trim().isNotEmpty)
                              'oxygen_saturation': spo2Ctrl.text.trim(),
                          });
                        } catch (_) {}
                      }

                      await NotificationRepository().notifyPatient(
                        patientId: patientId,
                        title: 'New Visit Record Added',
                        body:
                            'A clinic visit note ("$diag") has been saved to your permanent health records.',
                        type: 'consultation',
                        referenceId: consultationId,
                      );

                      savedSuccess = true;
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            backgroundColor: ColorTokens.careGreen,
                            content: Text('Patient info & notes saved permanently.'),
                          ),
                        );
                      }
                    } catch (e) {
                      setDialogState(() => saving = false);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            backgroundColor: ColorTokens.error,
                            content: Text('Failed to save notes: $e'),
                          ),
                        );
                      }
                    }
                  },
            child: saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Save Notes'),
          ),
        ],
      ),
    ),
  );

  return savedSuccess;
}
