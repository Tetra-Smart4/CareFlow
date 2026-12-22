import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/color_tokens.dart';
import '../../../repositories/follow_up_repository.dart';
import '../../../repositories/inventory_repository.dart';
import '../../../repositories/medication_adherence_repository.dart';
import '../../../repositories/medication_reminder_repository.dart';
import '../../../repositories/medicine_repository.dart';
import '../../../repositories/notification_repository.dart';
import '../../../repositories/patient_repository.dart';
import '../../../repositories/prescription_repository.dart';
import '../../../services/consultation_service.dart';
import '../../../services/nextgen_preventive_service.dart';
import '../../../services/queue_service.dart';
import '../../../services/report_analysis_service.dart';
import '../../../widgets/doctor/doctor_clinical_brief_card.dart';
import '../../../widgets/medication/doctor_reminder_timing_section.dart';

/// 4-step guided "Treat Now" consultation workflow:
/// 1. Symptoms & Vitals (smart chips + booked reason + custom entry)
/// 2. Diagnosis & Clinical Notes (common chips + advice/care instructions)
/// 3. Prescription (clinic/catalog search + 1-tap frequency, timing & duration)
/// 4. Lab Tests (Optional) & Follow-up Date + Review Summary -> Submit
class ConsultationScreen extends StatefulWidget {
  final Map<String, dynamic>? initialArgsForTesting;
  final Future<void> Function(Map<String, dynamic> payload)? onSubmitForTesting;

  const ConsultationScreen({
    super.key,
    this.initialArgsForTesting,
    this.onSubmitForTesting,
  });

  @override
  State<ConsultationScreen> createState() => _ConsultationScreenState();
}

class _ConsultationScreenState extends State<ConsultationScreen> {
  final ConsultationService _consultationService = ConsultationService();
  final PrescriptionRepository _prescriptionRepo = PrescriptionRepository();
  final FollowUpRepository _followUpRepo = FollowUpRepository();
  final MedicationAdherenceRepository _adherenceRepo =
      MedicationAdherenceRepository();
  final MedicationReminderRepository _reminderRepo =
      MedicationReminderRepository();
  final NotificationRepository _notificationRepo = NotificationRepository();
  final MedicineRepository _medicineRepo = MedicineRepository();
  final InventoryRepository _inventoryRepo = InventoryRepository();
  final QueueService _queueService = QueueService();
  final ReportAnalysisService _reportService = ReportAnalysisService();
  final PatientRepository _patientRepo = PatientRepository();
  final NextGenPreventiveService _nextGenService = NextGenPreventiveService();
  final SpeechToText _speech = SpeechToText();

  int _step = 0;
  bool _saving = false;
  bool _argsParsed = false;
  bool _supabaseReady = false;

  List<String> _activeConditions = [];
  List<Map<String, dynamic>> _activeReports = [];

  String _patientId = '';
  String _patientName = 'Patient';
  String _clinicId = '';
  String _appointmentId = '';
  String _queueId = '';
  String _bookedReason = '';

  // Step 1: Symptoms & Vitals
  final _chiefComplaintCtrl = TextEditingController();
  final _hpiCtrl = TextEditingController();
  final _bpCtrl = TextEditingController();
  final _hrCtrl = TextEditingController();
  final _tempCtrl = TextEditingController();
  final _weightCtrl = TextEditingController();
  final _spo2Ctrl = TextEditingController();
  bool _showVitals = true;

  // Step 2: Diagnosis & Clinical Notes / Advice
  final _diagnosisCtrl = TextEditingController();
  final _clinicalNotesCtrl = TextEditingController();
  final _examFindingsCtrl = TextEditingController();
  final _icdCtrl = TextEditingController();

  // Step 3: Prescription
  final _medNameCtrl = TextEditingController();
  final _medDosageCtrl = TextEditingController(text: '1 Tablet');
  final _medFrequencyCtrl = TextEditingController(text: '1-0-1');
  final _medDurationCtrl = TextEditingController(text: '5 Days');
  final _medInstructionsCtrl = TextEditingController();
  final _caretakerNameCtrl = TextEditingController();
  final _caretakerPhoneCtrl = TextEditingController();
  String _selectedTiming = 'After food';
  bool _addToPatientReminders = true;
  List<String> _reminderTimes = ['09:00', '21:00'];
  final List<Map<String, dynamic>> _medicines = [];
  List<Map<String, String>> _catalogMedicines = [];
  String _medSearchFilter = '';
  final _dictationCtrl = TextEditingController();
  bool _listeningDictation = false;
  bool _convertingDictation = false;
  bool _createdViaVoice = false;
  List<String> _patientNumberedCareSteps = [];

  // Step 4: Lab Tests, Follow-up & Summary
  final _labTestsCtrl = TextEditingController();
  bool _scheduleFollowUp = false;
  final _followUpDateCtrl = TextEditingController();
  final _followUpReasonCtrl = TextEditingController();
  String _followUpPriority = 'Normal';

  static const _stepTitles = [
    'Symptoms & Vitals',
    'Diagnosis & Notes',
    'Prescription',
    'Labs & Summary',
  ];

  static const _symptomChips = [
    'Cold',
    'Cough',
    'Fever',
    'Headache',
    'Body Ache',
    'Sore Throat',
    'Acidity',
    'Weakness',
  ];

  static const _diagnosisChips = [
    'Viral Upper Respiratory Infection',
    'Acute Pharyngitis',
    'Seasonal Allergy',
    'Gastritis',
    'Viral Fever',
  ];

  static const _frequencyChips = ['1-0-1', '1-0-0', '0-0-1', '1-1-1'];
  static const _durationChips = ['3 Days', '5 Days', '7 Days'];

  static const _labChips = [
    'CBC',
    'Blood Sugar',
    'Chest X-Ray',
    'Lipid Profile',
    'Thyroid Profile',
    'Urine Routine',
  ];

  static const _defaultCatalogSuggestions = <Map<String, String>>[
    {'name': 'Dolo 650', 'dosage': '650 mg'},
    {'name': 'Augmentin 625 Duo', 'dosage': '625 mg'},
    {'name': 'Azithromycin 500', 'dosage': '500 mg'},
    {'name': 'Cetirizine 10mg', 'dosage': '10 mg'},
    {'name': 'Pan-40 (Pantoprazole)', 'dosage': '40 mg'},
    {'name': 'Montair LC', 'dosage': '1 Tablet'},
  ];

  @override
  void initState() {
    super.initState();
    _catalogMedicines = List<Map<String, String>>.from(_defaultCatalogSuggestions);
    try {
      Supabase.instance.client;
      _supabaseReady = true;
    } catch (_) {
      _supabaseReady = false;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_argsParsed) return;
    _argsParsed = true;

    final rawArgs =
        widget.initialArgsForTesting ?? ModalRoute.of(context)?.settings.arguments;
    if (rawArgs is Map) {
      _patientId =
          (rawArgs['patient_id'] ?? rawArgs['patientId'] ?? rawArgs['id'] ?? '')
              .toString();
      _patientName = (rawArgs['patient_name'] ??
              rawArgs['patientName'] ??
              rawArgs['full_name'] ??
              rawArgs['name'] ??
              'Patient')
          .toString();
      _clinicId = (rawArgs['clinic_id'] ?? rawArgs['clinicId'] ?? '').toString();
      _appointmentId =
          (rawArgs['appointment_id'] ?? rawArgs['appointmentId'] ?? '')
              .toString();
      _queueId = (rawArgs['queue_id'] ?? rawArgs['queueId'] ?? '').toString();
      if (_queueId.isEmpty &&
          rawArgs['token_no'] != null &&
          rawArgs['id'] != null &&
          rawArgs['patient_id'] != null) {
        _queueId = rawArgs['id'].toString();
      }
      final reason = (rawArgs['reason'] ??
              rawArgs['chief_complaint'] ??
              rawArgs['symptoms'] ??
              '')
          .toString()
          .trim();
      if (reason.isNotEmpty) {
        _bookedReason = reason;
        if (_chiefComplaintCtrl.text.isEmpty) {
          _chiefComplaintCtrl.text = reason;
        }
      }

      if (rawArgs['clinic_medicines'] is List) {
        final injected = (rawArgs['clinic_medicines'] as List)
            .whereType<Map>()
            .map(
              (m) => {
                'name': (m['medicine_name'] ?? m['name'] ?? '').toString(),
                'dosage': (m['strength'] ?? m['dosage'] ?? '1 Tablet').toString(),
              },
            )
            .where((m) => m['name']!.isNotEmpty)
            .toList();
        if (injected.isNotEmpty) {
          _mergeCatalogSuggestions(injected);
        }
      }
      if (rawArgs['active_conditions'] is List) {
        _activeConditions = List<String>.from(
          rawArgs['active_conditions'] as List,
        );
      }
      if (rawArgs['active_reports'] is List) {
        _activeReports = List<Map<String, dynamic>>.from(
          rawArgs['active_reports'] as List,
        );
      }
    } else if (rawArgs is String && rawArgs.isNotEmpty) {
      _patientId = rawArgs;
    }

    if (_supabaseReady) {
      _loadClinicAndCatalogMedicines();
      if (_patientId.isNotEmpty) {
        _loadActivePatientContext();
      }
    }
  }

  Future<void> _loadActivePatientContext() async {
    try {
      final ctx = await _patientRepo.loadActivePatientClinicalContext(_patientId);
      if (!mounted || ctx['has_access'] != true) return;
      final labels = <String>{};
      final hm = List<Map<String, dynamic>>.from(
        ctx['health_memory'] as List? ?? const [],
      );
      for (final m in hm) {
        final lbl = (m['condition_label'] ?? m['condition_key'] ?? '').toString().trim();
        if (lbl.isNotEmpty) labels.add(lbl);
      }
      final conds = List<Map<String, dynamic>>.from(
        ctx['conditions'] as List? ?? const [],
      );
      for (final c in conds) {
        final lbl = (c['condition_name'] ?? c['name'] ?? '').toString().trim();
        if (lbl.isNotEmpty) labels.add(lbl);
      }
      final aiMem = List<Map<String, dynamic>>.from(
        ctx['ai_memory'] as List? ?? const [],
      );
      for (final m in aiMem) {
        if ((m['category'] ?? '').toString().toLowerCase() == 'condition') {
          final v = (m['fact_value'] ?? m['fact_key'] ?? '').toString().trim();
          if (v.isNotEmpty) labels.add(v);
        }
      }
      final exts = List<Map<String, dynamic>>.from(
        ctx['report_extractions'] as List? ?? const [],
      );
      final reps = exts.isNotEmpty
          ? exts
          : List<Map<String, dynamic>>.from(
              ctx['reports'] as List? ?? const [],
            );
      setState(() {
        _activeConditions = labels.toList();
        _activeReports = reps.take(3).toList();
      });
    } catch (_) {}
  }

  Future<void> _loadClinicAndCatalogMedicines() async {
    try {
      final loaded = <Map<String, String>>[];
      if (_clinicId.isNotEmpty) {
        final stock = await _inventoryRepo.listItems(_clinicId);
        for (final item in stock) {
          final name = (item['medicine_name'] ?? '').toString().trim();
          final strength =
              (item['dosage_form'] ?? item['pack_size'] ?? '1 Tablet')
                  .toString()
                  .trim();
          if (name.isNotEmpty) {
            loaded.add({'name': name, 'dosage': strength});
          }
        }
      }
      final verified = await _medicineRepo.searchMedicines(query: '');
      for (final m in verified) {
        loaded.add({
          'name': m.name,
          'dosage': m.strength.isNotEmpty ? m.strength : '1 Tablet',
        });
      }
      if (loaded.isNotEmpty && mounted) {
        setState(() => _mergeCatalogSuggestions(loaded));
      }
    } catch (_) {}
  }

  void _mergeCatalogSuggestions(List<Map<String, String>> extras) {
    final seen = <String>{};
    final merged = <Map<String, String>>[];
    for (final item in [...extras, ..._catalogMedicines]) {
      final key = (item['name'] ?? '').trim().toLowerCase();
      if (key.isEmpty || seen.contains(key)) continue;
      seen.add(key);
      merged.add(item);
    }
    _catalogMedicines = merged;
  }

  @override
  void dispose() {
    _chiefComplaintCtrl.dispose();
    _hpiCtrl.dispose();
    _bpCtrl.dispose();
    _hrCtrl.dispose();
    _tempCtrl.dispose();
    _weightCtrl.dispose();
    _spo2Ctrl.dispose();
    _diagnosisCtrl.dispose();
    _clinicalNotesCtrl.dispose();
    _examFindingsCtrl.dispose();
    _icdCtrl.dispose();
    _medNameCtrl.dispose();
    _medDosageCtrl.dispose();
    _medFrequencyCtrl.dispose();
    _medDurationCtrl.dispose();
    _medInstructionsCtrl.dispose();
    _dictationCtrl.dispose();
    _caretakerNameCtrl.dispose();
    _caretakerPhoneCtrl.dispose();
    _labTestsCtrl.dispose();
    _followUpDateCtrl.dispose();
    _followUpReasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _toggleSpeakToPrescribeMic() async {
    if (_listeningDictation) {
      await _speech.stop();
      if (mounted) setState(() => _listeningDictation = false);
      return;
    }
    try {
      final ok = await _speech.initialize(
        onStatus: (status) {
          if ((status == 'done' || status == 'notListening') && mounted) {
            setState(() => _listeningDictation = false);
          }
        },
        onError: (_) {
          if (mounted) setState(() => _listeningDictation = false);
        },
      );
      if (!ok || !mounted) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Microphone unavailable. Type your notes directly below.'),
            ),
          );
        }
        return;
      }
      setState(() => _listeningDictation = true);
      await _speech.listen(
        onResult: (res) {
          if (mounted && res.recognizedWords.trim().isNotEmpty) {
            setState(() {
              _dictationCtrl.text = res.recognizedWords.trim();
            });
          }
        },
      );
    } catch (_) {
      if (mounted) setState(() => _listeningDictation = false);
    }
  }

  Future<void> _convertDictatedNotes() async {
    final notes = _dictationCtrl.text.trim();
    if (notes.isEmpty || _convertingDictation) return;
    setState(() => _convertingDictation = true);
    try {
      final parsed = await _nextGenService.structureSpokenPrescription(
        dictatedNotes: notes,
        patientName: _patientName,
        diagnosis: _diagnosisCtrl.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _convertingDictation = false;
        _createdViaVoice = true;
        for (final m in parsed.medicines) {
          final name = (m['medicine_name'] ?? '').toString().trim();
          if (name.isEmpty) continue;
          final freq = (m['frequency'] ?? '1-0-1').toString();
          final timing = (m['timing'] ?? 'After Food').toString();
          final dur = (m['duration'] ?? '5 Days').toString();
          _medicines.add({
            'medicine_name': name,
            'dosage': (m['dosage'] ?? '1 Tablet').toString(),
            'frequency': freq,
            'timing': timing,
            'duration': dur,
            'instructions': (m['instructions'] ?? '$freq • $timing • $dur').toString(),
            'administration_times': _inferAdminTimes(freq),
          });
        }
        if (parsed.patientNumberedCareSteps.isNotEmpty) {
          _patientNumberedCareSteps = parsed.patientNumberedCareSteps;
          if (_clinicalNotesCtrl.text.trim().isEmpty) {
            _clinicalNotesCtrl.text =
                parsed.patientNumberedCareSteps.join('\n');
          }
        }
        if (_diagnosisCtrl.text.trim().isEmpty &&
            parsed.diagnosis.trim().isNotEmpty) {
          _diagnosisCtrl.text = parsed.diagnosis.trim();
        }
      });
    } catch (_) {
      if (mounted) setState(() => _convertingDictation = false);
    }
  }

  List<String> _parseCommaTokens(String text) {
    return text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  void _toggleCommaSuggestion(TextEditingController ctrl, String item) {
    final tokens = _parseCommaTokens(ctrl.text);
    final idx = tokens.indexWhere((t) => t.toLowerCase() == item.toLowerCase());
    if (idx >= 0) {
      tokens.removeAt(idx);
    } else {
      tokens.add(item);
    }
    setState(() {
      ctrl.text = tokens.join(', ');
    });
  }

  bool _containsSuggestion(String text, String item) {
    return _parseCommaTokens(text)
        .any((t) => t.toLowerCase() == item.toLowerCase());
  }

  List<String> _inferAdminTimes(String freq) {
    final lower = freq.toLowerCase();
    if (lower.contains('1-1-1') || lower.contains('thrice')) {
      return const ['08:00', '14:00', '20:00'];
    }
    if (lower.contains('0-0-1') ||
        lower.contains('night') ||
        lower.contains('bed')) {
      return const ['21:00'];
    }
    if (lower.contains('1-0-0') || lower.contains('once')) {
      return const ['08:00'];
    }
    return const ['08:00', '20:00'];
  }

  void _addMedicine() {
    final name = _medNameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter or pick a medicine name first.')),
      );
      return;
    }

    final dosage = _medDosageCtrl.text.trim().isEmpty
        ? '1 Tablet'
        : _medDosageCtrl.text.trim();
    final frequency = _medFrequencyCtrl.text.trim().isEmpty
        ? '1-0-1'
        : _medFrequencyCtrl.text.trim();
    final duration = _medDurationCtrl.text.trim().isEmpty
        ? '5 Days'
        : _medDurationCtrl.text.trim();
    final customInstr = _medInstructionsCtrl.text.trim();
    final instructions = customInstr.isEmpty
        ? _selectedTiming
        : '$_selectedTiming • $customInstr';

    setState(() {
      _medicines.add({
        'medicine_name': name,
        'dosage': dosage,
        'frequency': frequency,
        'timing': _selectedTiming,
        'duration': duration,
        'instructions': instructions,
        'add_to_reminders': _addToPatientReminders,
        'administration_times':
            _addToPatientReminders && _reminderTimes.isNotEmpty
                ? List<String>.from(_reminderTimes)
                : _inferAdminTimes(frequency),
      });
      _medNameCtrl.clear();
      _medSearchFilter = '';
      _medInstructionsCtrl.clear();
    });
  }

  Future<void> _pickFollowUpDate([int? daysFromNow]) async {
    final now = DateTime.now();
    DateTime? picked;
    if (daysFromNow != null) {
      picked = now.add(Duration(days: daysFromNow));
    } else {
      picked = await showDatePicker(
        context: context,
        initialDate: now.add(const Duration(days: 5)),
        firstDate: now,
        lastDate: now.add(const Duration(days: 365)),
      );
    }
    if (picked != null && mounted) {
      setState(() {
        _scheduleFollowUp = true;
        _followUpDateCtrl.text = picked!.toIso8601String().split('T').first;
      });
    }
  }

  String _formatDoctorTitle(String rawName) {
    final trimmed = rawName.trim();
    if (trimmed.isEmpty) return 'your doctor';
    final clean = trimmed.replaceFirst(
      RegExp(r'^dr\.?\s*', caseSensitive: false),
      '',
    );
    return clean.isEmpty ? 'your doctor' : 'Dr. $clean';
  }

  Future<void> _saveAndCompleteVisit() async {
    if (_saving) return;

    final diagnosisText = _diagnosisCtrl.text.trim().isNotEmpty
        ? _diagnosisCtrl.text.trim()
        : 'Clinical Evaluation';
    final symptomsText = _chiefComplaintCtrl.text.trim();
    final adviceText = _clinicalNotesCtrl.text.trim();
    final labTestsText = _labTestsCtrl.text.trim();
    final followUpDateText = _followUpDateCtrl.text.trim();
    final hasFollowUp = _scheduleFollowUp && followUpDateText.isNotEmpty;

    final combinedNotes = [
      if (adviceText.isNotEmpty) 'Advice & Care: $adviceText',
      if (labTestsText.isNotEmpty) 'Recommended Lab Tests: $labTestsText',
      if (hasFollowUp)
        'Next Follow-up: $followUpDateText (${_followUpReasonCtrl.text.trim().isNotEmpty ? _followUpReasonCtrl.text.trim() : _followUpPriority})',
    ].join('\n');

    final vitalsMap = <String, String>{
      if (_bpCtrl.text.trim().isNotEmpty) 'blood_pressure': _bpCtrl.text.trim(),
      if (_tempCtrl.text.trim().isNotEmpty) 'temperature': _tempCtrl.text.trim(),
      if (_hrCtrl.text.trim().isNotEmpty) 'heart_rate': _hrCtrl.text.trim(),
      if (_spo2Ctrl.text.trim().isNotEmpty)
        'oxygen_saturation': _spo2Ctrl.text.trim(),
      if (_weightCtrl.text.trim().isNotEmpty) 'weight': _weightCtrl.text.trim(),
    };

    if (widget.onSubmitForTesting != null) {
      setState(() => _saving = true);
      try {
        await widget.onSubmitForTesting!({
          'patient_id': _patientId,
          'patient_name': _patientName,
          'clinic_id': _clinicId,
          'appointment_id': _appointmentId,
          'symptoms': symptomsText,
          'hpi': _hpiCtrl.text.trim(),
          'vitals': vitalsMap,
          'diagnosis': diagnosisText,
          'exam_findings': _examFindingsCtrl.text.trim(),
          'advice': adviceText,
          'medicines': List<Map<String, dynamic>>.from(_medicines),
          'dictated_notes': _dictationCtrl.text.trim(),
          'patient_numbered_care_steps': List<String>.from(_patientNumberedCareSteps),
          'created_via_voice': _createdViaVoice,
          'lab_tests': labTestsText,
          if (hasFollowUp) 'follow_up_date': followUpDateText,
          'follow_up_priority': _followUpPriority,
          'notes': combinedNotes,
        });
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Consultation & prescription submitted to patient account.'),
            backgroundColor: ColorTokens.careGreen,
          ),
        );
      } finally {
        if (mounted) setState(() => _saving = false);
      }
      return;
    }

    if (!_supabaseReady) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Connect to backend to submit consultation.')),
      );
      return;
    }

    final client = Supabase.instance.client;
    final doctor = client.auth.currentUser;
    if (doctor == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please log in as a doctor before saving.')),
      );
      return;
    }

    if (_patientId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Select a patient appointment or queue entry before saving a consultation.',
          ),
        ),
      );
      return;
    }

    setState(() => _saving = true);

    try {
      String? resolvedClinicId = _clinicId.isNotEmpty ? _clinicId : null;
      if (resolvedClinicId == null && _appointmentId.isNotEmpty) {
        try {
          final appt = await client
              .from('careflow_appointments')
              .select('clinic_id')
              .eq('id', _appointmentId)
              .maybeSingle();
          resolvedClinicId = appt?['clinic_id']?.toString();
        } catch (_) {}
      }
      if (resolvedClinicId == null) {
        try {
          final assoc = await client
              .from('clinic_doctors')
              .select('clinic_id')
              .eq('doctor_id', doctor.id)
              .eq('active', true)
              .limit(1)
              .maybeSingle();
          resolvedClinicId = assoc?['clinic_id']?.toString();
        } catch (_) {}
      }

      // Resolve doctor name for notification
      String rawDoctorName = '';
      try {
        final prof = await client
            .from('profiles')
            .select('full_name')
            .eq('id', doctor.id)
            .maybeSingle();
        rawDoctorName = (prof?['full_name'] ?? '').toString().trim();
      } catch (_) {}
      if (rawDoctorName.isEmpty) {
        final meta = doctor.userMetadata ?? {};
        rawDoctorName = (meta['full_name'] ?? meta['name'] ?? '').toString();
      }
      final doctorTitle = _formatDoctorTitle(rawDoctorName);

      // 1. Save consultation record in careflow_consultations
      final fullSymptomNotes = [
        if (symptomsText.isNotEmpty) symptomsText,
        if (_hpiCtrl.text.trim().isNotEmpty) _hpiCtrl.text.trim(),
      ].join('\n');

      final consultPayload = <String, dynamic>{
        'patient_id': _patientId,
        'doctor_id': doctor.id,
        'clinic_id': ?resolvedClinicId,
        if (_appointmentId.isNotEmpty) 'appointment_id': _appointmentId,
        'chief_complaint': symptomsText,
        'symptoms': fullSymptomNotes,
        'examination_findings': _examFindingsCtrl.text.trim(),
        'diagnosis': diagnosisText,
        if (_icdCtrl.text.trim().isNotEmpty) 'icd_code': _icdCtrl.text.trim(),
        'notes': combinedNotes,
        if (hasFollowUp) 'follow_up_date': followUpDateText,
      };

      Map<String, dynamic> createdConsult;
      try {
        createdConsult = await _consultationService.create(consultPayload);
      } catch (_) {
        createdConsult = await _consultationService.create({
          'patient_id': _patientId,
          'doctor_id': doctor.id,
          if (_appointmentId.isNotEmpty) 'appointment_id': _appointmentId,
          'diagnosis': diagnosisText,
          'notes': [fullSymptomNotes, combinedNotes]
              .where((s) => s.isNotEmpty)
              .join('\n\n'),
        });
      }
      final consultationId = createdConsult['id']?.toString();

      // 2. Save vitals in careflow_consultation_vitals
      if (vitalsMap.isNotEmpty) {
        try {
          await _consultationService.recordVitals({
            'consultation_id': ?consultationId,
            'patient_id': _patientId,
            'doctor_id': doctor.id,
            ...vitalsMap,
          });
        } catch (_) {}
      }

      // 3. Save prescriptions and generate adherence reminders
      final todayStr = DateTime.now().toIso8601String().split('T').first;
      final caretakerName = _caretakerNameCtrl.text.trim();
      final caretakerPhone = _caretakerPhoneCtrl.text.trim();

      if (caretakerName.isNotEmpty && caretakerPhone.isNotEmpty) {
        try {
          await client.from('emergency_contacts').insert({
            'patient_id': _patientId,
            'name': caretakerName,
            'relationship': 'Caretaker',
            'phone': caretakerPhone,
            'notify_on_missed_dose': true,
          });
        } catch (_) {}
      }

      for (final med in _medicines) {
        final durMatch =
            RegExp(r'(\d+)').firstMatch((med['duration'] ?? '').toString());
        final durDays =
            durMatch != null ? (int.tryParse(durMatch.group(1)!) ?? 5) : 5;
        final endDateStr = DateTime.now()
            .add(Duration(days: (durDays - 1).clamp(0, 90)))
            .toIso8601String()
            .split('T')
            .first;
        final rxPayload = <String, dynamic>{
          'patient_id': _patientId,
          'doctor_id': doctor.id,
          'added_by_role': 'doctor',
          'clinic_id': ?resolvedClinicId,
          if (_appointmentId.isNotEmpty) 'appointment_id': _appointmentId,
          'consultation_id': ?consultationId,
          'medicine_name': med['medicine_name'],
          'dosage': med['dosage'],
          'frequency': med['frequency'],
          'timing_label': med['timing'] ?? _selectedTiming,
          'duration': med['duration'],
          'instructions': med['instructions'],
          'start_date': todayStr,
          'end_date': endDateStr,
          'administration_times': med['administration_times'],
          if (caretakerName.isNotEmpty) 'emergency_contact_name': caretakerName,
          if (caretakerPhone.isNotEmpty)
            'emergency_contact_phone': caretakerPhone,
          if (_dictationCtrl.text.trim().isNotEmpty)
            'dictated_notes': _dictationCtrl.text.trim(),
          if (_patientNumberedCareSteps.isNotEmpty)
            'patient_numbered_care_steps': _patientNumberedCareSteps,
          'created_via_voice': _createdViaVoice,
          'medicines': [med],
          'status': 'active',
        };

        Map<String, dynamic>? savedRx;
        try {
          savedRx = await _prescriptionRepo.create(rxPayload);
        } catch (_) {
          try {
            savedRx = await _prescriptionRepo.create({
              'patient_id': _patientId,
              'doctor_id': doctor.id,
              if (_appointmentId.isNotEmpty) 'appointment_id': _appointmentId,
              'medicine_name': med['medicine_name'],
              'dosage': med['dosage'],
              'frequency': med['frequency'],
              'duration': med['duration'],
              'instructions': med['instructions'],
            });
          } catch (_) {}
        }

        final rxId = savedRx?['id']?.toString();
        if (rxId != null && rxId.isNotEmpty) {
          try {
            await _adherenceRepo.generateDosesForPrescription(rxId);
          } catch (_) {}
        }

        // Automatically create doctor-prescribed daily reminder when toggle is ON
        if (med['add_to_reminders'] != false) {
          try {
            final startDt = DateTime.now();
            final endDt = DateTime(
              startDt.year,
              startDt.month,
              startDt.day,
            ).add(Duration(days: (durDays - 1).clamp(0, 90)));
            final times = med['administration_times'] is List
                ? (med['administration_times'] as List)
                    .map((e) => e.toString())
                    .toList()
                : _inferAdminTimes((med['frequency'] ?? '1-0-1').toString());
            await _reminderRepo.createReminder(
              patientId: _patientId,
              addedByUserId: doctor.id,
              source: 'doctor',
              medicineName: (med['medicine_name'] ?? 'Medicine').toString(),
              dosage: (med['dosage'] ?? '1 tablet').toString(),
              mealInstruction:
                  (med['timing'] ?? _selectedTiming).toString(),
              reminderTimes: times,
              startDate: startDt,
              endDate: endDt,
              prescriptionId: rxId,
              doctorName: rawDoctorName.isNotEmpty ? rawDoctorName : null,
            );
          } catch (_) {}
        }
      }

      // 4. Save follow-up if scheduled
      if (hasFollowUp) {
        final fReason = _followUpReasonCtrl.text.trim().isNotEmpty
            ? _followUpReasonCtrl.text.trim()
            : 'Post-consultation review';
        try {
          await _followUpRepo.create({
            'patient_id': _patientId,
            'doctor_id': doctor.id,
            'clinic_id': ?resolvedClinicId,
            'consultation_id': ?consultationId,
            'follow_up_date': followUpDateText,
            'followup_date': followUpDateText,
            'reason': fReason,
            'notes': fReason,
            'priority': _followUpPriority,
            'status': 'scheduled',
          });
        } catch (_) {}
      }

      // 5. Archive structured summary into careflow_reports + careflow_report_extractions
      //    and notify patient BEFORE revoking active consultation access.
      try {
        final vitalMetrics = <Map<String, dynamic>>[
          if (_bpCtrl.text.trim().isNotEmpty)
            {
              'name': 'Blood Pressure',
              'value': _bpCtrl.text.trim(),
              'unit': 'mmHg',
              'status': 'Info',
            },
          if (_hrCtrl.text.trim().isNotEmpty)
            {
              'name': 'Pulse Rate',
              'value': _hrCtrl.text.trim(),
              'unit': 'bpm',
              'status': 'Info',
            },
          if (_tempCtrl.text.trim().isNotEmpty)
            {
              'name': 'Temperature',
              'value': _tempCtrl.text.trim(),
              'unit': '°F',
              'status': 'Info',
            },
          if (_spo2Ctrl.text.trim().isNotEmpty)
            {
              'name': 'SpO2',
              'value': _spo2Ctrl.text.trim(),
              'unit': '%',
              'status': 'Info',
            },
        ];
        final rxListText = _medicines
            .map(
              (m) =>
                  '${m['medicine_name']} ${m['dosage']} (${m['frequency']}, ${m['instructions']}, ${m['duration']})',
            )
            .join('; ');
        final consultSummary = [
          'Consulted with $doctorTitle.',
          if (symptomsText.isNotEmpty) 'Symptoms: $symptomsText.',
          'Diagnosis: $diagnosisText.',
          if (rxListText.isNotEmpty) 'Prescribed: $rxListText.',
          if (labTestsText.isNotEmpty) 'Recommended Lab Tests: $labTestsText.',
          if (adviceText.isNotEmpty) 'Advice: $adviceText.',
          if (hasFollowUp) 'Follow-up Date: $followUpDateText.',
        ].join(' ');

        await _reportService.archiveConsultationSummary(
          patientId: _patientId,
          clinicId: resolvedClinicId,
          doctorProfileId: doctor.id,
          consultationId: consultationId,
          appointmentId: _appointmentId.isNotEmpty ? _appointmentId : null,
          diagnosis: diagnosisText,
          summaryText: consultSummary,
          metrics: vitalMetrics,
        );
      } catch (_) {}

      // 6. Notify Patient immediately in careflow_notifications
      try {
        await _notificationRepo.notifyPatient(
          patientId: _patientId,
          title: 'Consultation Summary Ready',
          body:
              'Your consultation summary & prescription from $doctorTitle is ready',
          type: 'consultation',
          referenceId:
              consultationId ?? (_appointmentId.isNotEmpty ? _appointmentId : null),
        );
      } catch (_) {}

      // 7. Mark appointment and queue entry completed & revoke detailed medical access
      if (_appointmentId.isNotEmpty) {
        try {
          await client.from('careflow_appointments').update({
            'status': 'completed',
            'consultation_completed_at':
                DateTime.now().toUtc().toIso8601String(),
          }).eq('id', _appointmentId);
        } catch (_) {}
        try {
          await client.rpc(
            'careflow_revoke_doctor_access',
            params: {'p_appointment_id': _appointmentId},
          );
        } catch (_) {}
      }
      if (_queueId.isNotEmpty) {
        try {
          await _queueService.updateStatus(_queueId, 'COMPLETED');
        } catch (_) {}
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Consultation summary & prescription sent to patient.'),
          backgroundColor: ColorTokens.careGreen,
        ),
      );
      Navigator.pushNamedAndRemoveUntil(
        context,
        '/doctor/dashboard',
        (_) => false,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to submit consultation: $e'),
          backgroundColor: ColorTokens.error,
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ColorTokens.background,
      appBar: AppBar(
        title: Text('Treat Now • $_patientName'),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: Column(
              children: [
                if (_patientId.isNotEmpty && _supabaseReady)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: DoctorClinicalBriefCard(
                      patientId: _patientId,
                      patientName: _patientName,
                    ),
                  ),

                // Step Progress Header
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              'Step ${_step + 1} of 4 • ${_stepTitles[_step]}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                color: ColorTokens.darkNavy,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${(((_step + 1) / 4) * 100).round()}%',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: ColorTokens.primaryBlue,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: (_step + 1) / 4,
                          minHeight: 6,
                          backgroundColor: ColorTokens.divider,
                          valueColor: const AlwaysStoppedAnimation(
                            ColorTokens.primaryBlue,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (var i = 0; i < _stepTitles.length; i++)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  avatar: CircleAvatar(
                                    radius: 11,
                                    backgroundColor: i == _step
                                        ? Colors.white
                                        : (i < _step
                                            ? ColorTokens.careGreen
                                            : ColorTokens.lightBlue),
                                    child: Text(
                                      '${i + 1}',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: i < _step
                                            ? Colors.white
                                            : ColorTokens.primaryBlue,
                                      ),
                                    ),
                                  ),
                                  label: Text(
                                    _stepTitles[i],
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: i == _step
                                          ? Colors.white
                                          : ColorTokens.darkNavy,
                                    ),
                                  ),
                                  selected: i == _step,
                                  selectedColor: ColorTokens.primaryBlue,
                                  backgroundColor: ColorTokens.background,
                                  onSelected: (_) => setState(() => _step = i),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: ColorTokens.border),

                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: _buildStepBody(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStepBody() {
    switch (_step) {
      case 0:
        return _buildStep1SymptomsAndVitals();
      case 1:
        return _buildStep2DiagnosisAndNotes();
      case 2:
        return _buildStep3Prescription();
      default:
        return _buildStep4LabsFollowUpAndSummary();
    }
  }

  Widget _buildStep1SymptomsAndVitals() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_bookedReason.isNotEmpty) ...[
          Container(
            key: const Key('booked_symptoms_banner'),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: ColorTokens.lightWarning,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: ColorTokens.warning.withValues(alpha: 0.35),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.assignment_late_outlined,
                  color: ColorTokens.warning,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Patient Booked Complaint / Symptoms',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: ColorTokens.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _bookedReason,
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
          const SizedBox(height: 14),
        ],

        if (_activeConditions.isNotEmpty || _activeReports.isNotEmpty) ...[
          Container(
            key: const Key('consultation_active_health_context'),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: ColorTokens.lightBlue,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: ColorTokens.primaryBlue.withValues(alpha: 0.25),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Patient Health Memory & Past Lab Reports',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: ColorTokens.primaryBlue,
                  ),
                ),
                if (_activeConditions.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: _activeConditions
                        .map(
                          (c) => Chip(
                            visualDensity: VisualDensity.compact,
                            label: Text(c, style: const TextStyle(fontSize: 12)),
                          ),
                        )
                        .toList(),
                  ),
                ],
                if (_activeReports.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  ..._activeReports.map((r) {
                    final rTitle =
                        (r['file_name'] ?? r['title'] ?? 'Lab Report').toString();
                    final rSummary =
                        (r['plain_summary'] ?? r['diagnosis'] ?? '').toString().trim();
                    return Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        rSummary.isNotEmpty ? '• $rTitle: $rSummary' : '• $rTitle',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: ColorTokens.darkNavy,
                        ),
                      ),
                    );
                  }),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],

        const Text(
          'Symptoms / Chief Complaints',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        const Text(
          'Tap smart suggestions below or type custom complaints',
          style: TextStyle(fontSize: 12, color: ColorTokens.textSecondary),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: _symptomChips.map((symptom) {
            final selected =
                _containsSuggestion(_chiefComplaintCtrl.text, symptom);
            return FilterChip(
              key: Key('symptom_chip_$symptom'),
              label: Text(
                selected ? symptom : '+ $symptom',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : ColorTokens.darkNavy,
                ),
              ),
              selected: selected,
              selectedColor: ColorTokens.primaryBlue,
              checkmarkColor: Colors.white,
              backgroundColor: Colors.white,
              onSelected: (_) =>
                  _toggleCommaSuggestion(_chiefComplaintCtrl, symptom),
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('consultation_symptoms_field'),
          controller: _chiefComplaintCtrl,
          onChanged: (_) => setState(() {}),
          maxLines: 2,
          decoration: InputDecoration(
            filled: true,
            fillColor: Colors.white,
            labelText: 'Symptoms / Chief Complaints *',
            hintText: 'e.g. Cold, Cough, Fever for 2 days',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _hpiCtrl,
          maxLines: 2,
          decoration: InputDecoration(
            filled: true,
            fillColor: Colors.white,
            labelText: 'Duration / History of Present Illness (Optional)',
            hintText: 'Onset, severity, aggravating factors',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        const SizedBox(height: 16),

        // Vitals Entry (Optional)
        Card(
          elevation: 0,
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: ColorTokens.border),
          ),
          child: Column(
            children: [
              ListTile(
                leading: const Icon(
                  Icons.monitor_heart_outlined,
                  color: ColorTokens.primaryBlue,
                ),
                title: const Text(
                  'Vitals (Optional)',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                ),
                trailing: Icon(
                  _showVitals
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                ),
                onTap: () => setState(() => _showVitals = !_showVitals),
              ),
              if (_showVitals)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const Key('consultation_bp_field'),
                              controller: _bpCtrl,
                              decoration: const InputDecoration(
                                labelText: 'BP (mmHg)',
                                hintText: '120/80',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              key: const Key('consultation_temp_field'),
                              controller: _tempCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Temp (°F)',
                                hintText: '98.6',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const Key('consultation_pulse_field'),
                              controller: _hrCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Pulse (bpm)',
                                hintText: '76',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              key: const Key('consultation_spo2_field'),
                              controller: _spo2Ctrl,
                              decoration: const InputDecoration(
                                labelText: 'SpO2 (%)',
                                hintText: '98',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              key: const Key('consultation_weight_field'),
                              controller: _weightCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Weight (kg)',
                                hintText: '65',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        ElevatedButton(
          key: const Key('step_1_next_btn'),
          onPressed: () => setState(() => _step = 1),
          style: ElevatedButton.styleFrom(
            backgroundColor: ColorTokens.primaryBlue,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: const Text(
            'Next: Diagnosis & Notes',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );
  }

  Widget _buildStep2DiagnosisAndNotes() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Diagnosis & Clinical Notes',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: _diagnosisChips.map((diag) {
            final selected =
                _diagnosisCtrl.text.trim().toLowerCase() == diag.toLowerCase();
            return ChoiceChip(
              key: Key('diag_chip_$diag'),
              label: Text(
                diag,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : ColorTokens.darkNavy,
                ),
              ),
              selected: selected,
              selectedColor: ColorTokens.primaryBlue,
              backgroundColor: Colors.white,
              onSelected: (_) => setState(() {
                _diagnosisCtrl.text = selected ? '' : diag;
              }),
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('consultation_diagnosis_field'),
          controller: _diagnosisCtrl,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            filled: true,
            fillColor: Colors.white,
            labelText: 'Primary Diagnosis *',
            hintText: 'e.g. Viral Upper Respiratory Infection',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('consultation_advice_field'),
          controller: _clinicalNotesCtrl,
          maxLines: 3,
          decoration: InputDecoration(
            filled: true,
            fillColor: Colors.white,
            labelText: 'Doctor Advice / Diet & Care Instructions',
            hintText:
                'e.g. Hydration, warm saline gargles, light warm meals, rest for 2 days',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              flex: 2,
              child: TextField(
                controller: _examFindingsCtrl,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Colors.white,
                  labelText: 'Exam Findings (Optional)',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _icdCtrl,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Colors.white,
                  labelText: 'ICD (Optional)',
                  hintText: 'J06.9',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        _navRow(
          backStep: 0,
          nextStep: 2,
          nextLabel: 'Next: Prescription',
          nextKey: const Key('step_2_next_btn'),
        ),
      ],
    );
  }

  Widget _buildStep3Prescription() {
    final matchingMeds = _catalogMedicines
        .where((m) {
          final q = _medSearchFilter.trim().toLowerCase();
          if (q.isEmpty) return true;
          return m['name']!.toLowerCase().contains(q);
        })
        .take(6)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Prescription',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),

        // Speak-to-Prescribe Assistant
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: ColorTokens.lightBlue.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: ColorTokens.primaryBlue.withValues(alpha: 0.25),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.mic_none_rounded,
                    color: ColorTokens.primaryBlue,
                    size: 20,
                  ),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: Text(
                      'Speak-to-Prescribe Assistant',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13.5,
                        color: ColorTokens.darkNavy,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('speak_to_prescribe_mic_btn'),
                    tooltip: _listeningDictation ? 'Stop Dictation' : 'Start Mic',
                    onPressed: _toggleSpeakToPrescribeMic,
                    icon: Icon(
                      _listeningDictation ? Icons.stop_circle : Icons.mic,
                      color: _listeningDictation
                          ? ColorTokens.error
                          : ColorTokens.primaryBlue,
                    ),
                  ),
                ],
              ),
              TextField(
                key: const Key('speak_to_prescribe_input_field'),
                controller: _dictationCtrl,
                maxLines: 2,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Colors.white,
                  isDense: true,
                  hintText:
                      'Dictate or type notes: e.g. Dolo 650 twice daily after food for 5 days and rest well',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  key: const Key('speak_to_prescribe_convert_btn'),
                  onPressed: _convertingDictation ? null : _convertDictatedNotes,
                  style: FilledButton.styleFrom(
                    backgroundColor: ColorTokens.primaryBlue,
                    foregroundColor: Colors.white,
                  ),
                  icon: _convertingDictation
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.auto_fix_high_rounded, size: 16),
                  label: Text(
                    _convertingDictation ? 'Converting...' : 'Auto-Fill Prescription',
                  ),
                ),
              ),
              if (_patientNumberedCareSteps.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Text(
                  'Patient Home-Care Steps (Plain Language):',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                    color: ColorTokens.darkNavy,
                  ),
                ),
                const SizedBox(height: 4),
                ..._patientNumberedCareSteps.map(
                  (s) => Text(
                    s,
                    style: const TextStyle(fontSize: 12, height: 1.35),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        const Text(
          'Pick from Clinic / Medicine Catalog or enter custom medicine',
          style: TextStyle(fontSize: 12, color: ColorTokens.textSecondary),
        ),
        const SizedBox(height: 10),

        TextField(
          key: const Key('consultation_med_name_field'),
          controller: _medNameCtrl,
          onChanged: (v) => setState(() => _medSearchFilter = v),
          decoration: InputDecoration(
            filled: true,
            fillColor: Colors.white,
            prefixIcon: const Icon(Icons.medication_outlined),
            labelText: 'Medicine Name *',
            hintText: 'e.g. Dolo 650 (Paracetamol)',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        if (matchingMeds.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: matchingMeds.map((m) {
              final medName = m['name']!;
              return ActionChip(
                key: Key('catalog_med_chip_$medName'),
                avatar: const Icon(
                  Icons.local_pharmacy_outlined,
                  size: 15,
                  color: ColorTokens.primaryBlue,
                ),
                label: Text(
                  medName,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                backgroundColor: Colors.white,
                side: const BorderSide(color: ColorTokens.border),
                onPressed: () {
                  setState(() {
                    _medNameCtrl.text = medName;
                    _medSearchFilter = '';
                    final d = m['dosage'] ?? '';
                    if (d.isNotEmpty) _medDosageCtrl.text = d;
                  });
                },
              );
            }).toList(),
          ),
        ],
        const SizedBox(height: 10),

        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('consultation_med_dosage_field'),
                controller: _medDosageCtrl,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Colors.white,
                  labelText: 'Dosage',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                key: const Key('consultation_med_duration_field'),
                controller: _medDurationCtrl,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Colors.white,
                  labelText: 'Duration',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        const Text(
          'Frequency',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: _frequencyChips.map((freq) {
            final selected = _medFrequencyCtrl.text.trim() == freq;
            return ChoiceChip(
              key: Key('freq_chip_$freq'),
              label: Text(freq),
              selected: selected,
              selectedColor: ColorTokens.primaryBlue,
              labelStyle: TextStyle(
                fontWeight: FontWeight.w700,
                color: selected ? Colors.white : ColorTokens.darkNavy,
              ),
              onSelected: (_) => setState(() {
                _medFrequencyCtrl.text = freq;
                _reminderTimes = List<String>.from(_inferAdminTimes(freq));
              }),
            );
          }).toList(),
        ),
        const SizedBox(height: 10),

        const Text(
          'Duration Presets',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: _durationChips.map((dur) {
            final selected = _medDurationCtrl.text.trim() == dur;
            return ChoiceChip(
              key: Key('duration_chip_$dur'),
              label: Text(dur),
              selected: selected,
              selectedColor: ColorTokens.primaryBlue,
              labelStyle: TextStyle(
                fontWeight: FontWeight.w700,
                color: selected ? Colors.white : ColorTokens.darkNavy,
              ),
              onSelected: (_) => setState(() => _medDurationCtrl.text = dur),
            );
          }).toList(),
        ),
        const SizedBox(height: 10),
        DoctorReminderTimingSection(
          addToReminders: _addToPatientReminders,
          onToggleChanged: (v) => setState(() => _addToPatientReminders = v),
          selectedTimes: _reminderTimes,
          onTimesChanged: (times) => setState(() => _reminderTimes = times),
          mealInstruction: _selectedTiming,
          onMealInstructionChanged: (meal) =>
              setState(() => _selectedTiming = meal),
        ),
        const SizedBox(height: 10),

        TextField(
          controller: _medInstructionsCtrl,
          decoration: InputDecoration(
            filled: true,
            fillColor: Colors.white,
            labelText: 'Extra Notes (Optional)',
            hintText: 'e.g. With lukewarm water',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('consultation_caretaker_name_field'),
                controller: _caretakerNameCtrl,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Colors.white,
                  labelText: 'Caretaker / Emergency Name',
                  hintText: 'Optional',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                key: const Key('consultation_caretaker_phone_field'),
                controller: _caretakerPhoneCtrl,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Colors.white,
                  labelText: 'Caretaker Phone',
                  hintText: 'Optional',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          key: const Key('consultation_add_med_btn'),
          onPressed: _addMedicine,
          style: OutlinedButton.styleFrom(
            foregroundColor: ColorTokens.primaryBlue,
            side: const BorderSide(color: ColorTokens.primaryBlue),
            padding: const EdgeInsets.symmetric(vertical: 12),
          ),
          icon: const Icon(Icons.add_circle_outline),
          label: const Text(
            'Add Medicine to Prescription',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 12),

        if (_medicines.isEmpty)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: ColorTokens.border),
            ),
            child: const Center(
              child: Text(
                'No medicines added yet. Add above or proceed to summary.',
                style: TextStyle(color: ColorTokens.textSecondary, fontSize: 12.5),
              ),
            ),
          )
        else
          for (int i = 0; i < _medicines.length; i++)
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: ColorTokens.border),
              ),
              child: ListTile(
                leading: const CircleAvatar(
                  backgroundColor: ColorTokens.lightGreen,
                  child: Icon(Icons.medication, color: ColorTokens.careGreen),
                ),
                title: Text(
                  '${_medicines[i]['medicine_name']} (${_medicines[i]['dosage']})',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  '${_medicines[i]['frequency']} • ${_medicines[i]['duration']} • ${_medicines[i]['instructions']}',
                ),
                trailing: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: ColorTokens.lightGreen,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.lock_outline_rounded,
                        size: 13,
                        color: ColorTokens.careGreen,
                      ),
                      SizedBox(width: 4),
                      Text(
                        'Added',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: ColorTokens.careGreen,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

        const SizedBox(height: 20),
        _navRow(
          backStep: 1,
          nextStep: 3,
          nextLabel: 'Next: Labs & Summary',
          nextKey: const Key('step_3_next_btn'),
        ),
      ],
    );
  }

  Widget _buildStep4LabsFollowUpAndSummary() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Lab Tests (Optional)',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: _labChips.map((lab) {
            final selected = _containsSuggestion(_labTestsCtrl.text, lab);
            return FilterChip(
              key: Key('lab_chip_$lab'),
              label: Text(
                selected ? lab : '+ $lab',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : ColorTokens.darkNavy,
                ),
              ),
              selected: selected,
              selectedColor: ColorTokens.primaryBlue,
              checkmarkColor: Colors.white,
              backgroundColor: Colors.white,
              onSelected: (_) => _toggleCommaSuggestion(_labTestsCtrl, lab),
            );
          }).toList(),
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('consultation_lab_tests_field'),
          controller: _labTestsCtrl,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            filled: true,
            fillColor: Colors.white,
            labelText: 'Recommended Lab / Diagnostic Tests',
            hintText: 'e.g. CBC, Blood Sugar, Chest X-Ray',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        const SizedBox(height: 16),

        // Follow-up Date Card
        Card(
          elevation: 0,
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: ColorTokens.border),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  key: const Key('consultation_followup_toggle'),
                  contentPadding: EdgeInsets.zero,
                  value: _scheduleFollowUp,
                  onChanged: (v) {
                    setState(() {
                      _scheduleFollowUp = v;
                      if (v && _followUpDateCtrl.text.trim().isEmpty) {
                        _followUpDateCtrl.text = DateTime.now()
                            .add(const Duration(days: 5))
                            .toIso8601String()
                            .split('T')
                            .first;
                      }
                    });
                  },
                  title: const Text(
                    'Next Follow-up Date (Optional)',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ActionChip(
                      label: const Text('In 3 Days'),
                      onPressed: () => _pickFollowUpDate(3),
                    ),
                    ActionChip(
                      key: const Key('followup_quick_5d'),
                      label: const Text('In 5 Days'),
                      onPressed: () => _pickFollowUpDate(5),
                    ),
                    ActionChip(
                      label: const Text('In 7 Days'),
                      onPressed: () => _pickFollowUpDate(7),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('consultation_followup_date_field'),
                  controller: _followUpDateCtrl,
                  readOnly: true,
                  onTap: () => _pickFollowUpDate(),
                  decoration: InputDecoration(
                    labelText: 'Follow-up Date (YYYY-MM-DD)',
                    hintText: 'Tap to pick date',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.calendar_today_rounded),
                      onPressed: () => _pickFollowUpDate(),
                    ),
                  ),
                ),
                if (_scheduleFollowUp) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: _followUpReasonCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Follow-up Notes / Review Focus',
                      hintText: 'Review symptom improvement or lab results',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: ['Normal', 'Urgent', 'As needed'].map((p) {
                      return ChoiceChip(
                        label: Text(p),
                        selected: _followUpPriority == p,
                        onSelected: (_) => setState(() => _followUpPriority = p),
                      );
                    }).toList(),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Summary Review Card
        Card(
          key: const Key('consultation_review_summary_card'),
          elevation: 0,
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: ColorTokens.border),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Consultation Summary Preview',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: ColorTokens.darkNavy,
                  ),
                ),
                const Divider(height: 16),
                _summaryRow(
                  'Symptoms',
                  _chiefComplaintCtrl.text.trim().ifEmpty('Not entered'),
                ),
                _summaryRow(
                  'Diagnosis',
                  _diagnosisCtrl.text.trim().ifEmpty('Clinical Evaluation'),
                ),
                _summaryRow(
                  'Care Advice',
                  _clinicalNotesCtrl.text.trim().ifEmpty('Standard care'),
                ),
                _summaryRow(
                  'Prescriptions',
                  _medicines.isEmpty
                      ? 'None added'
                      : _medicines
                          .map((m) =>
                              '${m['medicine_name']} (${m['frequency']}, ${m['duration']})')
                          .join(', '),
                ),
                _summaryRow(
                  'Lab Tests',
                  _labTestsCtrl.text.trim().ifEmpty('None'),
                ),
                _summaryRow(
                  'Follow-up Date',
                  _scheduleFollowUp && _followUpDateCtrl.text.trim().isNotEmpty
                      ? _followUpDateCtrl.text.trim()
                      : 'Not scheduled',
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),

        Row(
          children: [
            OutlinedButton(
              onPressed: _saving ? null : () => setState(() => _step = 2),
              child: const Text('Back'),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ElevatedButton.icon(
                key: const Key('complete_submit_consultation_btn'),
                onPressed: _saving ? null : _saveAndCompleteVisit,
                style: ElevatedButton.styleFrom(
                  backgroundColor: ColorTokens.careGreen,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.check_circle_outline_rounded, size: 20),
                label: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'Complete & Submit Consultation',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _summaryRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: ColorTokens.textSecondary,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: ColorTokens.darkNavy,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _navRow({
    required int backStep,
    required int nextStep,
    required String nextLabel,
    Key? nextKey,
  }) {
    return Row(
      children: [
        OutlinedButton(
          onPressed: () => setState(() => _step = backStep),
          child: const Text('Back'),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: ElevatedButton(
            key: nextKey,
            onPressed: () => setState(() => _step = nextStep),
            style: ElevatedButton.styleFrom(
              backgroundColor: ColorTokens.primaryBlue,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Text(
              nextLabel,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ),
      ],
    );
  }
}

extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}
