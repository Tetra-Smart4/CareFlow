import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/color_tokens.dart';
import '../../../repositories/follow_up_repository.dart';
import '../../../repositories/medication_adherence_repository.dart';
import '../../../repositories/medication_reminder_repository.dart';
import '../../../repositories/notification_repository.dart';
import '../../../repositories/patient_repository.dart';
import '../../../repositories/prescription_repository.dart';
import '../../../repositories/report_repository.dart';
import '../../../services/consultation_service.dart';
import '../../../services/queue_service.dart';
import '../../../widgets/medication/doctor_reminder_timing_section.dart';

/// Marks appointment/queue in-consultation (best-effort) and navigates to the
/// Doctor Consultation screen with all patient & booked symptom details prefilled.
Future<void> launchDoctorConsultationForPatient({
  required BuildContext context,
  required String patientId,
  required String patientName,
  String? clinicId,
  String? appointmentId,
  String? queueId,
  String? reason,
  VoidCallback? onCompleted,
}) async {
  try {
    final client = Supabase.instance.client;
    if (appointmentId != null && appointmentId.isNotEmpty) {
      await client
          .from('careflow_appointments')
          .update({'status': 'in_consultation'})
          .eq('id', appointmentId);
    }
    if (queueId != null && queueId.isNotEmpty) {
      await QueueService().updateStatus(queueId, 'IN_CONSULTATION');
    }
  } catch (_) {}

  if (!context.mounted) return;
  await Navigator.pushNamed(
    context,
    '/doctor/consultation',
    arguments: {
      'patient_id': patientId,
      'patient_name': patientName,
      if (clinicId != null && clinicId.isNotEmpty) 'clinic_id': clinicId,
      if (appointmentId != null && appointmentId.isNotEmpty)
        'appointment_id': appointmentId,
      if (queueId != null && queueId.isNotEmpty) 'queue_id': queueId,
      if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
    },
  );
  onCompleted?.call();
}

/// Opens the booked patient's clinical quick-sheet showing symptoms/reason
/// and a prominent "Treat Now" action alongside the `+` menu and record link.
Future<void> showDoctorPatientClinicalSheet({
  required BuildContext context,
  required Map<String, dynamic> patientOrAppt,
  VoidCallback? onUpdated,
}) async {
  final patientId = (patientOrAppt['patient_id'] ?? patientOrAppt['id'] ?? '')
      .toString();
  final patientName =
      (patientOrAppt['patient_name'] ??
              patientOrAppt['full_name'] ??
              patientOrAppt['name'] ??
              'Patient')
          .toString()
          .trim();
  final phone =
      (patientOrAppt['phone'] ?? patientOrAppt['patient_phone'] ?? '')
          .toString()
          .trim();
  final clinicId = (patientOrAppt['clinic_id'] ?? '').toString().trim();
  final clinicName = (patientOrAppt['clinic_name'] ?? '').toString().trim();
  final appointmentId =
      (patientOrAppt['latest_appointment_id'] ??
              patientOrAppt['appointment_id'] ??
              (patientOrAppt['appointment_date'] != null
                  ? patientOrAppt['id']
                  : '') ??
              '')
          .toString()
          .trim();
  final queueId =
      (patientOrAppt['latest_queue_id'] ?? patientOrAppt['queue_id'] ?? '')
          .toString()
          .trim();
  final reason =
      (patientOrAppt['latest_reason'] ??
              patientOrAppt['reason'] ??
              patientOrAppt['chief_complaint'] ??
              patientOrAppt['symptoms'] ??
              '')
          .toString()
          .trim();
  final apptDate =
      (patientOrAppt['latest_appointment_date'] ??
              patientOrAppt['appointment_date'] ??
              '')
          .toString()
          .trim();
  final apptTime =
      (patientOrAppt['latest_appointment_time'] ??
              patientOrAppt['appointment_time'] ??
              '')
          .toString()
          .trim();
  final statusRaw =
      (patientOrAppt['latest_status'] ??
              patientOrAppt['status'] ??
              'confirmed')
          .toString()
          .trim();

  final isActiveVisit = PatientRepository.isActiveAppointmentStatus(statusRaw) ||
      PatientRepository.isActiveQueueStatus(statusRaw);
  final badge = _statusStyle(statusRaw);

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (sheetCtx) {
      if (!isActiveVisit) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.lock_outline_rounded,
                  size: 42,
                  color: ColorTokens.primaryBlue,
                ),
                const SizedBox(height: 10),
                Text(
                  '$patientName • Access Closed',
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: ColorTokens.darkNavy,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'This consultation has ended. Patient health history and reports are locked unless a new appointment is booked.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: ColorTokens.textSecondary,
                  ),
                ),
                const SizedBox(height: 16),
                OutlinedButton(
                  onPressed: () => Navigator.pop(sheetCtx),
                  child: const Text('Close'),
                ),
              ],
            ),
          ),
        );
      }

      return SafeArea(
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
                    backgroundColor: ColorTokens.lightBlue,
                    child: Text(
                      patientName.isNotEmpty
                          ? patientName[0].toUpperCase()
                          : 'P',
                      style: const TextStyle(
                        color: ColorTokens.primaryBlue,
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
                          patientName,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: ColorTokens.darkNavy,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: badge.bg,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            badge.label,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: badge.color,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: Key('clinical_sheet_plus_btn_$patientId'),
                    tooltip: 'Add Prescription, Vitals or Follow-up',
                    onPressed: () {
                      Navigator.pop(sheetCtx);
                      showDoctorPatientPlusMenu(
                        context: context,
                        patientId: patientId,
                        patientName: patientName,
                        clinicId: clinicId.isEmpty ? null : clinicId,
                        appointmentId:
                            appointmentId.isEmpty ? null : appointmentId,
                        onSaved: onUpdated,
                      );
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

              // Symptoms / Booked Reason Highlight
              Container(
                key: const Key('clinical_sheet_reason_box'),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: ColorTokens.lightWarning,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: ColorTokens.warning.withValues(alpha: 0.3),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.sick_outlined,
                      color: ColorTokens.warning,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Booked Symptoms / Reason',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: ColorTokens.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            reason.isNotEmpty
                                ? reason
                                : 'General Outpatient Consultation',
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                              color: ColorTokens.darkNavy,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              if (apptDate.isNotEmpty || apptTime.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.schedule_rounded,
                        size: 15,
                        color: ColorTokens.primaryBlue,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          [
                            if (apptDate.isNotEmpty) apptDate,
                            if (apptTime.isNotEmpty) apptTime,
                          ].join(' at '),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: ColorTokens.darkNavy,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (clinicName.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    'Clinic: $clinicName',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: ColorTokens.textSecondary,
                    ),
                  ),
                ),
              if (phone.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    'Phone: $phone',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: ColorTokens.textSecondary,
                    ),
                  ),
                ),

              const SizedBox(height: 16),

              // Prominent "Treat Now" CTA
              ElevatedButton.icon(
                key: Key('treat_now_btn_$patientId'),
                onPressed: () {
                  Navigator.pop(sheetCtx);
                  launchDoctorConsultationForPatient(
                    context: context,
                    patientId: patientId,
                    patientName: patientName,
                    clinicId: clinicId.isEmpty ? null : clinicId,
                    appointmentId: appointmentId.isEmpty ? null : appointmentId,
                    queueId: queueId.isEmpty ? null : queueId,
                    reason: reason,
                    onCompleted: onUpdated,
                  );
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: ColorTokens.primaryBlue,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: const Icon(Icons.medical_services_rounded, size: 20),
                label: const Text(
                  'Treat Now',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(sheetCtx);
                        showDoctorPatientPlusMenu(
                          context: context,
                          patientId: patientId,
                          patientName: patientName,
                          clinicId: clinicId.isEmpty ? null : clinicId,
                          appointmentId:
                              appointmentId.isEmpty ? null : appointmentId,
                          onSaved: onUpdated,
                        );
                      },
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Add Rx / Vitals'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(sheetCtx);
                        Navigator.pushNamed(
                          context,
                          '/doctor/patients/detail',
                          arguments: {
                            ...patientOrAppt,
                            'id': patientId,
                            'patient_id': patientId,
                            'full_name': patientName,
                            if (reason.isNotEmpty) 'reason': reason,
                          },
                        ).then((_) => onUpdated?.call());
                      },
                      icon: const Icon(Icons.folder_shared_outlined, size: 18),
                      label: const Text('Full Record'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    },
  );
}

/// Opens the doctor `+` quick action menu for a patient:
/// - Add Prescription
/// - Add Info / Vitals
/// - Schedule Follow-up
Future<void> showDoctorPatientPlusMenu({
  required BuildContext context,
  required String patientId,
  required String patientName,
  String? clinicId,
  String? appointmentId,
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
                'Clinical Actions • $patientName',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: ColorTokens.darkNavy,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Updates sync directly to the patient\'s CareFlow account.',
                style: TextStyle(fontSize: 12, color: ColorTokens.textSecondary),
              ),
              const SizedBox(height: 14),
              _DoctorPlusOptionTile(
                key: const Key('doctor_plus_add_prescription'),
                icon: Icons.medication_rounded,
                title: 'Add Prescription',
                subtitle: 'Prescribe medicine, dosage, schedule & reminders',
                color: ColorTokens.careGreen,
                bgColor: ColorTokens.lightGreen,
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  final ok = await showDoctorAddPrescriptionDialog(
                    context: context,
                    patientId: patientId,
                    patientName: patientName,
                    clinicId: clinicId,
                    appointmentId: appointmentId,
                  );
                  if (ok) onSaved?.call();
                },
              ),
              const SizedBox(height: 8),
              _DoctorPlusOptionTile(
                key: const Key('doctor_plus_add_vitals'),
                icon: Icons.monitor_heart_outlined,
                title: 'Add Info / Vitals',
                subtitle: 'Record BP, temperature, SpO2, diagnosis & notes',
                color: ColorTokens.primaryBlue,
                bgColor: ColorTokens.lightBlue,
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  final ok = await showDoctorAddVitalsDialog(
                    context: context,
                    patientId: patientId,
                    patientName: patientName,
                    clinicId: clinicId,
                    appointmentId: appointmentId,
                  );
                  if (ok) onSaved?.call();
                },
              ),
              const SizedBox(height: 8),
              _DoctorPlusOptionTile(
                key: const Key('doctor_plus_upload_report'),
                icon: Icons.upload_file_rounded,
                title: 'Upload Report / Record',
                subtitle: 'Attach lab report, scan, or clinical document',
                color: ColorTokens.primaryBlue,
                bgColor: ColorTokens.lightBlue,
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  final ok = await showDoctorUploadReportDialog(
                    context: context,
                    patientId: patientId,
                    patientName: patientName,
                    clinicId: clinicId,
                    appointmentId: appointmentId,
                  );
                  if (ok) onSaved?.call();
                },
              ),
              const SizedBox(height: 8),
              _DoctorPlusOptionTile(
                key: const Key('doctor_plus_schedule_followup'),
                icon: Icons.event_repeat_rounded,
                title: 'Schedule Follow-up',
                subtitle: 'Set review date, reason & priority alert',
                color: ColorTokens.warning,
                bgColor: ColorTokens.lightWarning,
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  final ok = await showDoctorScheduleFollowUpDialog(
                    context: context,
                    patientId: patientId,
                    patientName: patientName,
                    clinicId: clinicId,
                  );
                  if (ok) onSaved?.call();
                },
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _DoctorPlusOptionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final Color bgColor;
  final VoidCallback onTap;

  const _DoctorPlusOptionTile({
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
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: ColorTokens.border),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: bgColor,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 14.5,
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
              const Icon(Icons.chevron_right_rounded, color: ColorTokens.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/// Modal dialog for the doctor to add a prescription directly for [patientId].
Future<bool> showDoctorAddPrescriptionDialog({
  required BuildContext context,
  required String patientId,
  required String patientName,
  String? clinicId,
  String? appointmentId,
}) async {
  final medCtrl = TextEditingController();
  final dosageCtrl = TextEditingController(text: '500 mg');
  final freqCtrl = TextEditingController(text: '1-0-1');
  final durCtrl = TextEditingController(text: '5 Days');
  final instrCtrl = TextEditingController(text: 'After Food');
  final caretakerNameCtrl = TextEditingController();
  final caretakerPhoneCtrl = TextEditingController();
  var selectedTiming = 'After food';
  var addToReminders = true;
  var reminderTimes = <String>['09:00', '21:00'];
  var saving = false;
  var saved = false;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        title: Text('Add Prescription • $patientName'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: medCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Medicine Name *',
                    hintText: 'e.g. Paracetamol 650mg',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: dosageCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Dosage',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: freqCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Frequency (1-0-1 / 1-0-0 / 0-0-1 / 1-1-1)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                DoctorReminderTimingSection(
                  addToReminders: addToReminders,
                  onToggleChanged: (v) =>
                      setDialogState(() => addToReminders = v),
                  selectedTimes: reminderTimes,
                  onTimesChanged: (times) =>
                      setDialogState(() => reminderTimes = times),
                  mealInstruction: selectedTiming,
                  onMealInstructionChanged: (meal) => setDialogState(() {
                    selectedTiming = meal;
                    instrCtrl.text = meal;
                  }),
                  compact: true,
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: durCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Duration',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: instrCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Instructions',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: caretakerNameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Emergency Contact / Caretaker (Optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: caretakerPhoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'Caretaker Phone (Optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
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
                    if (medCtrl.text.trim().isEmpty) {
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(content: Text('Medicine name is required.')),
                      );
                      return;
                    }
                    setDialogState(() => saving = true);
                    try {
                      final client = Supabase.instance.client;
                      final doctor = client.auth.currentUser;
                      if (doctor == null) {
                        throw Exception('Please sign in first.');
                      }
                      final medName = medCtrl.text.trim();
                      final dosage = dosageCtrl.text.trim();
                      final frequency = freqCtrl.text.trim();
                      final duration = durCtrl.text.trim();
                      final instructions = instrCtrl.text.trim();
                      final caretakerName = caretakerNameCtrl.text.trim();
                      final caretakerPhone = caretakerPhoneCtrl.text.trim();
                      final today = DateTime.now().toIso8601String().split('T').first;
                      final durMatch = RegExp(r'(\d+)').firstMatch(duration);
                      final durDays = durMatch != null
                          ? (int.tryParse(durMatch.group(1)!) ?? 5)
                          : 5;
                      final endDate = DateTime.now()
                          .add(Duration(days: (durDays - 1).clamp(0, 90)))
                          .toIso8601String()
                          .split('T')
                          .first;
                      final lowerFreq = frequency.toLowerCase();
                      final adminTimes = addToReminders &&
                              reminderTimes.isNotEmpty
                          ? reminderTimes
                          : ((lowerFreq.contains('1-1-1') ||
                                  lowerFreq.contains('thrice'))
                              ? const ['09:00', '14:00', '21:00']
                              : (lowerFreq.contains('0-0-1') ||
                                      lowerFreq.contains('night'))
                                  ? const ['21:00']
                                  : (lowerFreq.contains('1-0-0') ||
                                          lowerFreq.contains('once'))
                                      ? const ['09:00']
                                      : const ['09:00', '21:00']);

                      final rx = await PrescriptionRepository().create({
                        'patient_id': patientId,
                        'doctor_id': doctor.id,
                        'added_by_role': 'doctor',
                        if (clinicId != null && clinicId.isNotEmpty)
                          'clinic_id': clinicId,
                        if (appointmentId != null && appointmentId.isNotEmpty)
                          'appointment_id': appointmentId,
                        'medicine_name': medName,
                        'dosage': dosage,
                        'frequency': frequency,
                        'timing_label': selectedTiming,
                        'duration': duration,
                        'instructions': instructions,
                        'start_date': today,
                        'end_date': endDate,
                        'administration_times': adminTimes,
                        if (caretakerName.isNotEmpty)
                          'emergency_contact_name': caretakerName,
                        if (caretakerPhone.isNotEmpty)
                          'emergency_contact_phone': caretakerPhone,
                        'status': 'active',
                        'medicines': [
                          {
                            'medicine_name': medName,
                            'dosage': dosage,
                            'frequency': frequency,
                            'timing': selectedTiming,
                            'duration': duration,
                            'instructions': instructions,
                          },
                        ],
                      });

                      if (caretakerName.isNotEmpty && caretakerPhone.isNotEmpty) {
                        try {
                          await client.from('emergency_contacts').insert({
                            'patient_id': patientId,
                            'name': caretakerName,
                            'relationship': 'Caretaker',
                            'phone': caretakerPhone,
                            'notify_on_missed_dose': true,
                          });
                        } catch (_) {}
                      }

                      final rxId = rx['id']?.toString();
                      if (rxId != null && rxId.isNotEmpty) {
                        try {
                          await MedicationAdherenceRepository()
                              .generateDosesForPrescription(rxId);
                        } catch (_) {}
                      }

                      if (addToReminders && patientId.isNotEmpty) {
                        try {
                          String docName = '';
                          try {
                            final prof = await client
                                .from('profiles')
                                .select('full_name')
                                .eq('id', doctor.id)
                                .maybeSingle();
                            docName = (prof?['full_name'] ?? '').toString().trim();
                          } catch (_) {}
                          if (docName.isEmpty) {
                            docName = (doctor.userMetadata?['full_name'] ??
                                    doctor.userMetadata?['name'] ??
                                    '')
                                .toString()
                                .trim();
                          }
                          final startDt = DateTime.now();
                          final endDt = DateTime(
                            startDt.year,
                            startDt.month,
                            startDt.day,
                          ).add(Duration(days: (durDays - 1).clamp(0, 90)));

                          await MedicationReminderRepository().createReminder(
                            patientId: patientId,
                            addedByUserId: doctor.id,
                            source: 'doctor',
                            medicineName: medName,
                            dosage: dosage.isEmpty ? '1 tablet' : dosage,
                            mealInstruction: selectedTiming,
                            reminderTimes: adminTimes,
                            startDate: startDt,
                            endDate: endDt,
                            prescriptionId: rxId,
                            doctorName: docName.isNotEmpty ? docName : null,
                          );
                        } catch (_) {}
                      }

                      if (patientId.isNotEmpty) {
                        await NotificationRepository().notifyPatient(
                          patientId: patientId,
                          title: 'New Prescription Added',
                          body:
                              'Your doctor added a new prescription. Open CareFlow to view details.',
                          type: 'prescription',
                          referenceId: rxId,
                        );
                      }

                      saved = true;
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Prescription saved & patient notified.'),
                            backgroundColor: ColorTokens.careGreen,
                          ),
                        );
                      }
                    } catch (e) {
                      setDialogState(() => saving = false);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Error saving prescription: $e')),
                        );
                      }
                    }
                  },
            style: ElevatedButton.styleFrom(
              backgroundColor: ColorTokens.careGreen,
              foregroundColor: Colors.white,
            ),
            child: saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Text('Save Prescription'),
          ),
        ],
      ),
    ),
  );

  medCtrl.dispose();
  dosageCtrl.dispose();
  freqCtrl.dispose();
  durCtrl.dispose();
  instrCtrl.dispose();
  caretakerNameCtrl.dispose();
  caretakerPhoneCtrl.dispose();
  return saved;
}

/// Modal dialog for the doctor to record patient info, vitals, and visit notes.
Future<bool> showDoctorAddVitalsDialog({
  required BuildContext context,
  required String patientId,
  required String patientName,
  String? clinicId,
  String? appointmentId,
}) async {
  final bpCtrl = TextEditingController();
  final hrCtrl = TextEditingController();
  final tempCtrl = TextEditingController();
  final spo2Ctrl = TextEditingController();
  final weightCtrl = TextEditingController();
  final diagCtrl = TextEditingController();
  final notesCtrl = TextEditingController();
  var saving = false;
  var saved = false;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        title: Text('Add Info / Vitals • $patientName'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: bpCtrl,
                        decoration: const InputDecoration(
                          labelText: 'BP (mmHg)',
                          hintText: '120/80',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: hrCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Heart Rate',
                          hintText: '74 bpm',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: tempCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Temp (°F)',
                          hintText: '98.6',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: spo2Ctrl,
                        decoration: const InputDecoration(
                          labelText: 'SpO2 (%)',
                          hintText: '98%',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: weightCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Weight (kg)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: diagCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Assessment / Diagnosis',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: notesCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Clinical Info / Notes *',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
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
                    final hasVitals = bpCtrl.text.trim().isNotEmpty ||
                        hrCtrl.text.trim().isNotEmpty ||
                        tempCtrl.text.trim().isNotEmpty ||
                        spo2Ctrl.text.trim().isNotEmpty ||
                        weightCtrl.text.trim().isNotEmpty;
                    if (!hasVitals &&
                        diagCtrl.text.trim().isEmpty &&
                        notesCtrl.text.trim().isEmpty) {
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(
                          content: Text('Enter vitals or clinical notes to save.'),
                        ),
                      );
                      return;
                    }
                    setDialogState(() => saving = true);
                    try {
                      final client = Supabase.instance.client;
                      final doctor = client.auth.currentUser;
                      if (doctor == null) {
                        throw Exception('Please sign in first.');
                      }
                      final service = ConsultationService();
                      final consult = await service.create({
                        'patient_id': patientId,
                        'doctor_id': doctor.id,
                        if (clinicId != null && clinicId.isNotEmpty)
                          'clinic_id': clinicId,
                        if (appointmentId != null && appointmentId.isNotEmpty)
                          'appointment_id': appointmentId,
                        'diagnosis': diagCtrl.text.trim().isNotEmpty
                            ? diagCtrl.text.trim()
                            : 'Vitals & Clinical Assessment',
                        'notes': notesCtrl.text.trim(),
                      });
                      final cid = consult['id']?.toString();
                      if (hasVitals) {
                        await service.recordVitals({
                          'consultation_id': ?cid,
                          'patient_id': patientId,
                          'doctor_id': doctor.id,
                          if (bpCtrl.text.trim().isNotEmpty)
                            'blood_pressure': bpCtrl.text.trim(),
                          if (hrCtrl.text.trim().isNotEmpty)
                            'heart_rate': hrCtrl.text.trim(),
                          if (tempCtrl.text.trim().isNotEmpty)
                            'temperature': tempCtrl.text.trim(),
                          if (spo2Ctrl.text.trim().isNotEmpty)
                            'oxygen_saturation': spo2Ctrl.text.trim(),
                          if (weightCtrl.text.trim().isNotEmpty)
                            'weight': weightCtrl.text.trim(),
                        });
                      }
                      saved = true;
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Patient info & vitals saved.'),
                            backgroundColor: ColorTokens.primaryBlue,
                          ),
                        );
                      }
                    } catch (e) {
                      setDialogState(() => saving = false);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Error saving info/vitals: $e')),
                        );
                      }
                    }
                  },
            style: ElevatedButton.styleFrom(
              backgroundColor: ColorTokens.primaryBlue,
              foregroundColor: Colors.white,
            ),
            child: saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Text('Save Info & Vitals'),
          ),
        ],
      ),
    ),
  );

  bpCtrl.dispose();
  hrCtrl.dispose();
  tempCtrl.dispose();
  spo2Ctrl.dispose();
  weightCtrl.dispose();
  diagCtrl.dispose();
  notesCtrl.dispose();
  return saved;
}

/// Modal dialog for the doctor to schedule a patient follow-up visit.
Future<bool> showDoctorScheduleFollowUpDialog({
  required BuildContext context,
  required String patientId,
  required String patientName,
  String? clinicId,
}) async {
  final defaultDate = DateTime.now().add(const Duration(days: 7));
  final dateCtrl = TextEditingController(
    text: defaultDate.toIso8601String().split('T').first,
  );
  final reasonCtrl = TextEditingController(text: 'Post-consultation review');
  var priority = 'Normal';
  var saving = false;
  var saved = false;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        title: Text('Schedule Follow-up • $patientName'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: dateCtrl,
                  readOnly: true,
                  decoration: const InputDecoration(
                    labelText: 'Follow-up Date *',
                    suffixIcon: Icon(Icons.calendar_today_rounded),
                    border: OutlineInputBorder(),
                  ),
                  onTap: () async {
                    final now = DateTime.now();
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: defaultDate,
                      firstDate: now,
                      lastDate: now.add(const Duration(days: 365)),
                    );
                    if (picked != null) {
                      setDialogState(() {
                        dateCtrl.text = picked.toIso8601String().split('T').first;
                      });
                    }
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: reasonCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Reason / Review Notes',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Priority',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: ['Normal', 'High', 'Urgent'].map((p) {
                    return ChoiceChip(
                      label: Text(p),
                      selected: priority == p,
                      onSelected: (_) => setDialogState(() => priority = p),
                    );
                  }).toList(),
                ),
              ],
            ),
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
                    setDialogState(() => saving = true);
                    try {
                      final client = Supabase.instance.client;
                      final doctor = client.auth.currentUser;
                      if (doctor == null) {
                        throw Exception('Please sign in first.');
                      }
                      final dateStr = dateCtrl.text.trim();
                      final reasonStr = reasonCtrl.text.trim().isNotEmpty
                          ? reasonCtrl.text.trim()
                          : 'Follow-up consultation';

                      final created = await FollowUpRepository().create({
                        'patient_id': patientId,
                        'doctor_id': doctor.id,
                        if (clinicId != null && clinicId.isNotEmpty)
                          'clinic_id': clinicId,
                        'follow_up_date': dateStr,
                        'followup_date': dateStr,
                        'reason': reasonStr,
                        'notes': reasonStr,
                        'priority': priority,
                        'status': 'scheduled',
                      });

                      if (patientId.isNotEmpty) {
                        await NotificationRepository().notifyPatient(
                          patientId: patientId,
                          title: 'Follow-up Scheduled',
                          body:
                              'Follow-up review scheduled for $dateStr ($reasonStr).',
                          type: 'followup',
                          referenceId: created['id']?.toString(),
                        );
                      }

                      saved = true;
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Follow-up scheduled & patient notified.'),
                            backgroundColor: ColorTokens.careGreen,
                          ),
                        );
                      }
                    } catch (e) {
                      setDialogState(() => saving = false);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Error scheduling follow-up: $e')),
                        );
                      }
                    }
                  },
            style: ElevatedButton.styleFrom(
              backgroundColor: ColorTokens.warning,
              foregroundColor: Colors.white,
            ),
            child: saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Text('Save Follow-up'),
          ),
        ],
      ),
    ),
  );

  dateCtrl.dispose();
  reasonCtrl.dispose();
  return saved;
}

/// Dialog allowing a doctor to upload a lab report, scan, or clinical document
/// anytime for [patientId], tagged with `uploaded_by_role = 'doctor'` so patients
/// cannot delete doctor-uploaded records.
Future<bool> showDoctorUploadReportDialog({
  required BuildContext context,
  required String patientId,
  required String patientName,
  String? clinicId,
  String? appointmentId,
}) async {
  final titleCtrl = TextEditingController();
  final conditionCtrl = TextEditingController();
  final notesCtrl = TextEditingController();
  String reportType = 'Lab Report';
  PlatformFile? pickedFile;
  Uint8List? pickedBytes;
  var saving = false;
  var saved = false;

  await showDialog<void>(
    context: context,
    builder: (dialogCtx) => StatefulBuilder(
      builder: (ctx, setStateDialog) => AlertDialog(
        title: Text('Upload Report • $patientName'),
        content: SingleChildScrollView(
          child: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Report Title *',
                    hintText: 'e.g., Complete Blood Count (CBC)',
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: reportType,
                  decoration: const InputDecoration(labelText: 'Report Type'),
                  items: const [
                    'Lab Report',
                    'Blood Test',
                    'Radiology / Scan',
                    'Clinical Note',
                    'Discharge Summary',
                  ]
                      .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                      .toList(),
                  onChanged: (val) {
                    if (val != null) setStateDialog(() => reportType = val);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: conditionCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Condition Tag (optional)',
                    hintText: 'e.g., Fever, Diabetes, Routine Check',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: notesCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Doctor Notes / Summary (optional)',
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: saving
                      ? null
                      : () async {
                          final file = await FilePicker.pickFile(
                            type: FileType.custom,
                            allowedExtensions: ['pdf', 'png', 'jpg', 'jpeg'],
                          );
                          if (file != null) {
                            final bytes = await file.readAsBytes();
                            if (bytes.isNotEmpty) {
                              setStateDialog(() {
                                pickedFile = file;
                                pickedBytes = bytes;
                                if (titleCtrl.text.trim().isEmpty) {
                                  titleCtrl.text = file.name;
                                }
                              });
                            }
                          }
                        },
                  icon: const Icon(Icons.attach_file_rounded, size: 18),
                  label: Text(
                    pickedFile == null
                        ? 'Choose PDF or Image *'
                        : pickedFile!.name,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(dialogCtx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: saving
                ? null
                : () async {
                    if (titleCtrl.text.trim().isEmpty ||
                        pickedFile == null ||
                        pickedBytes == null) {
                      return;
                    }
                    setStateDialog(() => saving = true);
                    try {
                      final client = Supabase.instance.client;
                      final doctorId = client.auth.currentUser?.id;
                      String? doctorName;
                      if (doctorId != null && doctorId.isNotEmpty) {
                        try {
                          final prof = await client
                              .from('profiles')
                              .select('full_name')
                              .eq('id', doctorId)
                              .maybeSingle();
                          doctorName = prof?['full_name']?.toString().trim();
                        } catch (_) {}
                      }
                      final today =
                          DateTime.now().toIso8601String().split('T').first;
                      await ReportRepository().uploadAndCreateReport(
                        patientId: patientId,
                        title: titleCtrl.text.trim(),
                        reportType: reportType,
                        reportDate: today,
                        description: notesCtrl.text.trim(),
                        clinicId: clinicId,
                        doctorId: doctorId,
                        doctorName: doctorName,
                        conditionTag: conditionCtrl.text.trim(),
                        uploadedByRole: 'doctor',
                        appointmentId: appointmentId,
                        fileBytes: pickedBytes!,
                        fileName: pickedFile!.name,
                      );
                      saved = true;
                      if (dialogCtx.mounted) Navigator.pop(dialogCtx);
                    } catch (_) {
                      if (ctx.mounted) setStateDialog(() => saving = false);
                    }
                  },
            child: saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Text('Upload Report'),
          ),
        ],
      ),
    ),
  );

  titleCtrl.dispose();
  conditionCtrl.dispose();
  notesCtrl.dispose();
  return saved;
}

({String label, Color color, Color bg}) _statusStyle(String raw) {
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
  if (lower == 'cancelled') {
    return (
      label: 'Cancelled',
      color: ColorTokens.error,
      bg: ColorTokens.error.withValues(alpha: 0.12),
    );
  }
  return (
    label: 'Confirmed',
    color: ColorTokens.primaryBlue,
    bg: ColorTokens.lightBlue,
  );
}
