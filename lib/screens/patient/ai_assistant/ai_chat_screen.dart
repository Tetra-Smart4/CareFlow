import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/local/careflow_local_db.dart';
import '../../../models/medication_reminder.dart';
import '../../../services/ai_health_service.dart';
import '../../../repositories/ai_daily_log_repository.dart';
import '../../../services/careflow_ai_preferences.dart';
import '../../../services/offline_sync_service.dart';
import '../../../services/report_analysis_service.dart';
import '../../../widgets/ai/careflow_ai_controls.dart';
import '../../../widgets/nextgen_preventive_widgets.dart';
import 'careflow_ai_widgets.dart';

class _StagedAttachment {
  const _StagedAttachment({
    required this.fileName,
    required this.bytes,
    required this.mimeType,
    required this.isImage,
  });

  final String fileName;
  final Uint8List bytes;
  final String mimeType;
  final bool isImage;
}

class AiChatScreen extends StatefulWidget {
  const AiChatScreen({
    super.key,
    this.initialPrompt,
    this.openUploadOnStart = false,
    this.startVoiceOnStart = false,
    this.aiServiceForTesting,
    this.initialLoadingForTesting,
    this.initialLogsForTesting,
    this.nearbyClinicsLoaderForTesting,
    this.launchUrlForTesting,
    this.uploadReportForTesting,
    this.initialStagedAttachmentForTesting,
  });

  final String? initialPrompt;
  final bool openUploadOnStart;
  final bool startVoiceOnStart;
  final AiHealthService? aiServiceForTesting;
  final bool? initialLoadingForTesting;
  final List<Map<String, dynamic>>? initialLogsForTesting;
  final Future<List<Map<String, dynamic>>> Function(String? query)?
  nearbyClinicsLoaderForTesting;
  final Future<bool> Function(Uri uri)? launchUrlForTesting;
  final Future<Map<String, dynamic>> Function()? uploadReportForTesting;
  final Map<String, dynamic>? initialStagedAttachmentForTesting;

  @override
  State<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends State<AiChatScreen> {
  late final AiHealthService _service =
      widget.aiServiceForTesting ?? AiHealthService();
  final ReportAnalysisService _reportService = ReportAnalysisService();
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _inputFocusNode = FocusNode();
  final SpeechToText _speech = SpeechToText();

  bool _loading = true;
  bool _sending = false;
  bool _listening = false;
  bool _argsHandled = false;
  bool _hasTypedText = false;
  bool _isNewChatView = false;
  bool _isViewingPastDate = false;
  String? _patientFirstName;
  String _language = 'en';
  String _detailLevel = 'simple';
  String? _uploadStage;
  DateTime? _selectedDate;
  List<Map<String, dynamic>> _logs = [];
  _StagedAttachment? _stagedAttachment;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_handleControllerChanged);
    CareFlowAiPreferences.loadLanguage().then((val) {
      if (mounted) setState(() => _language = val);
    });
    CareFlowAiPreferences.loadDetailLevel().then((val) {
      if (mounted) setState(() => _detailLevel = val);
    });
    // Default live chat view to TODAY (IST) so every new day opens fresh!
    if (widget.initialLogsForTesting == null) {
      final todayIst = AiDailyLogRepository.currentIstDateStr();
      _selectedDate = DateTime.tryParse(todayIst);
      final user = _currentUser();
      if (user != null) {
        _service.fetchPatientFirstName(user.id).then((name) {
          if (mounted && name != null && name.isNotEmpty) {
            setState(() => _patientFirstName = name);
          }
        });
      }
    }
    if (widget.initialStagedAttachmentForTesting != null) {
      final raw = widget.initialStagedAttachmentForTesting!;
      final rawBytes = raw['bytes'];
      // Valid 1x1 transparent PNG so Image.memory decodes cleanly in widget tests
      final bytes = rawBytes is Uint8List
          ? rawBytes
          : Uint8List.fromList(const <int>[
              0x89,
              0x50,
              0x4E,
              0x47,
              0x0D,
              0x0A,
              0x1A,
              0x0A,
              0x00,
              0x00,
              0x00,
              0x0D,
              0x49,
              0x48,
              0x44,
              0x52,
              0x00,
              0x00,
              0x00,
              0x01,
              0x00,
              0x00,
              0x00,
              0x01,
              0x08,
              0x06,
              0x00,
              0x00,
              0x00,
              0x1F,
              0x15,
              0xC4,
              0x89,
              0x00,
              0x00,
              0x00,
              0x0A,
              0x49,
              0x44,
              0x41,
              0x54,
              0x78,
              0x9C,
              0x63,
              0x00,
              0x01,
              0x00,
              0x00,
              0x05,
              0x00,
              0x01,
              0x0D,
              0x0A,
              0x2D,
              0xB4,
              0x00,
              0x00,
              0x00,
              0x00,
              0x49,
              0x45,
              0x4E,
              0x44,
              0xAE,
              0x42,
              0x60,
              0x82,
            ]);
      final mime = (raw['mime_type'] ?? 'image/png').toString();
      _stagedAttachment = _StagedAttachment(
        fileName: (raw['file_name'] ?? 'lab_report.png').toString(),
        bytes: bytes,
        mimeType: mime,
        isImage: mime.startsWith('image/'),
      );
    }
    if (widget.initialLogsForTesting != null) {
      _logs = widget.initialLogsForTesting!
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      _service.updateCachedLogs(_logs);
    }
    if (widget.initialLoadingForTesting == false) {
      _loading = false;
    } else {
      _fetchLogs();
    }
  }

  void _handleControllerChanged() {
    final hasText = _controller.text.trim().isNotEmpty;
    if (hasText != _hasTypedText && mounted) {
      setState(() => _hasTypedText = hasText);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_argsHandled) return;
    _argsHandled = true;

    String? prompt = widget.initialPrompt;
    var shouldOpenUpload = widget.openUploadOnStart;
    var shouldStartVoice = widget.startVoiceOnStart;

    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is Map) {
      prompt ??=
          args['initial_prompt']?.toString() ?? args['prompt']?.toString();
      if (args['open_upload'] == true) shouldOpenUpload = true;
      if (args['start_voice'] == true) shouldStartVoice = true;
    }

    if (prompt != null && prompt.trim().isNotEmpty) {
      final initialText = prompt.trim();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _prefillPrompt(initialText);
      });
    } else if (shouldOpenUpload) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _pickAndUploadReport();
      });
    } else if (shouldStartVoice) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _toggleVoiceInput();
      });
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_handleControllerChanged);
    _speech.stop();
    _controller.dispose();
    _scrollController.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  User? _currentUser() {
    try {
      return Supabase.instance.client.auth.currentUser;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _tryGetLocationContext() async {
    if (widget.aiServiceForTesting != null) return null;
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return null;
      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return null;
      }
      final pos =
          await Geolocator.getLastKnownPosition() ??
          await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.low,
              timeLimit: Duration(seconds: 3),
            ),
          );
      return {'latitude': pos.latitude, 'longitude': pos.longitude};
    } catch (_) {
      return null;
    }
  }

  Future<void> _toggleVoiceInput() async {
    if (_listening) {
      await _speech.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }

    try {
      final available = await _speech.initialize(
        onStatus: (status) {
          if (status == 'done' || status == 'notListening') {
            if (mounted) setState(() => _listening = false);
          }
        },
        onError: (_) {
          if (mounted) setState(() => _listening = false);
        },
      );
      if (!available) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Voice dictation is unavailable on this device. Please type your message.',
              ),
            ),
          );
        }
        return;
      }

      setState(() => _listening = true);
      await _speech.listen(
        onResult: (res) {
          if (!mounted) return;
          setState(() {
            _controller.text = res.recognizedWords;
            _controller.selection = TextSelection.collapsed(
              offset: _controller.text.length,
            );
          });
        },
      );
    } catch (_) {
      if (mounted) {
        setState(() => _listening = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not start microphone dictation.'),
          ),
        );
      }
    }
  }

  String? get _selectedDateStr {
    if (_selectedDate == null) return null;
    final y = _selectedDate!.year.toString().padLeft(4, '0');
    final m = _selectedDate!.month.toString().padLeft(2, '0');
    final d = _selectedDate!.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  String get _todayIstStr => AiDailyLogRepository.currentIstDateStr();

  Future<void> _fetchLogs() async {
    final user = _currentUser();
    if (user == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    // 1. Stale-while-revalidate: render cached Drift chat logs immediately.
    try {
      final db = await CareFlowLocalDb.getInstance();
      final cached = await db.getAiDailyLogs(
        user.id,
        logDate: _selectedDateStr,
      );
      if (cached.isNotEmpty && mounted) {
        setState(() {
          _logs = cached;
          _loading = false;
        });
        _service.updateCachedLogs(_logs);
        _scrollToBottom();
      }
    } catch (_) {}

    if (_logs.isEmpty && mounted) {
      setState(() => _loading = true);
    }

    // 2. Pull-after-push refresh when online.
    if (OfflineSyncService.instance.isOnline.value) {
      try {
        await OfflineSyncService.instance.drainOutbox(
          userId: user.id,
          entityType: 'careflow_ai_daily_logs',
        );
        final data = await _service
            .loadLogs(
              patientId: user.id,
              logDate: _selectedDateStr,
            )
            .timeout(OfflineSyncService.networkTimeout);
        try {
          final db = await CareFlowLocalDb.getInstance();
          if (data.isNotEmpty) {
            await db.upsertAiDailyLogs(user.id, data);
          }
          // Merge any still-pending offline messages so they stay visible.
          final pending = (await db.getAiDailyLogs(
            user.id,
            logDate: _selectedDateStr,
          ))
              .where((r) => r['_pending_sync'] == true)
              .toList();
          final merged = [...data, ...pending];
          if (mounted) {
            setState(() {
              _logs = merged;
              _loading = false;
            });
            _service.updateCachedLogs(_logs);
            _scrollToBottom();
          }
        } catch (_) {
          if (mounted) {
            setState(() {
              _logs = data;
              _loading = false;
            });
            _service.updateCachedLogs(_logs);
            _scrollToBottom();
          }
        }
        return;
      } catch (_) {}
    }

    if (mounted) setState(() => _loading = false);
  }

  void _backToToday() {
    setState(() {
      _selectedDate = DateTime.tryParse(_todayIstStr);
      _isViewingPastDate = false;
      _isNewChatView = false;
    });
    _fetchLogs();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _selectDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate ?? now,
      firstDate: DateTime(2018),
      lastDate: now,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(
              primary: AppColors.primaryBlue,
              onPrimary: Colors.white,
              onSurface: AppColors.textPrimary,
            ),
          ),
          child: child!,
        );
      },
    );

    if (picked != null) {
      final pickedStr =
          '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
      setState(() {
        _selectedDate = picked;
        _isViewingPastDate = pickedStr != _todayIstStr;
      });
      await _fetchLogs();
    }
  }

  void _clearDateFilter() {
    _backToToday();
  }

  void _prefillPrompt(String prefix) {
    _controller.text = prefix;
    _controller.selection = TextSelection.collapsed(offset: prefix.length);
    _inputFocusNode.requestFocus();
  }

  List<Map<String, String>> _buildHistory({int? excludeIndex}) {
    final history = <Map<String, String>>[];
    final start = _logs.length > 8 ? _logs.length - 8 : 0;
    for (int i = start; i < _logs.length; i++) {
      if (excludeIndex != null && i >= excludeIndex) break;
      final entry = _logs[i];
      if (entry['is_error'] == true || entry['is_optimistic'] == true) continue;
      final userMsg = entry['raw_message']?.toString().trim() ?? '';
      final aiMsg = entry['ai_reply']?.toString().trim() ?? '';
      if (userMsg.isNotEmpty) {
        history.add({'role': 'user', 'text': userMsg});
      }
      if (aiMsg.isNotEmpty) {
        history.add({'role': 'model', 'text': aiMsg});
      }
    }
    return history;
  }

  static final RegExp _thirdPersonEntityRegex = RegExp(
    r'\b(my\s+(?:sister|brother|mother|mom|mummy|amma|father|dad|papa|wife|husband|spouse|partner|daughter|son|kid|child|baby|niece|nephew|aunt|aunty|uncle|cousin|friend|roommate|colleague|neighbor|neighbour|grandmother|grandma|grandfather|grandpa|gf|bf|girlfriend|boyfriend|relative|patient)|(?:one|a|an|that|this|the|other|another)\s+(?:girl|boy|woman|man|lady|gentleman|person|friend|kid|child|baby|colleague|student)|(?:elder\s+|younger\s+)?(?:sister|brother|friend|mother|father|wife|husband|daughter|son)\s+(?:got|has|have|had|is|was|having|feels?|felt|suffers?)|someone|somebody|anyone\s+else)\b',
    caseSensitive: false,
  );

  static final RegExp _thirdPersonPronounRegex = RegExp(
    r'\b(?:he|she|they)\s+(?:got|has|have|had|is|was|are|were|feels?|felt|suffers?|complains?|took|takes|needs?|should)\b|\bfor\s+(?:her|him|them)\b|\b(?:his|her|their)\s+(?:fever|cold|cough|pain|ache|cramp|cramps|period|periods|menstruat\w*|stomach|tummy|headache|bp|blood\s+pressure|sugar|diabetes|thyroid|report|health|symptoms?|rash|bleeding|accident|vomit|vomiting|weakness|dizziness|temperature|medicine|medicines|tablet|tablets|leg|arm|chest|back|throat)\b|\b(?:what|how)\s+(?:should|can|does)\s+(?:she|he|they)\b',
    caseSensitive: false,
  );

  bool _isThirdPersonMessage({
    required String rawMessage,
    String? explicitPersonScope,
    Map<String, dynamic>? structuredTags,
  }) {
    final normScope =
        (explicitPersonScope ?? structuredTags?['person_scope'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
    if (normScope == 'third_person' ||
        structuredTags?['is_third_person'] == true) {
      return true;
    }
    if (normScope == 'first_person') {
      return false;
    }
    final text = rawMessage.trim();
    if (text.isEmpty) return false;
    return _thirdPersonEntityRegex.hasMatch(text) ||
        _thirdPersonPronounRegex.hasMatch(text);
  }

  Map<String, dynamic> _mapResultToLog({
    required String rawMessage,
    required Map<String, dynamic> result,
    String? fallbackId,
    bool isEdited = false,
  }) {
    final rawReply =
        (result['response'] ?? result['reply'])?.toString().trim() ?? '';
    final replyText = rawReply.isNotEmpty
        ? rawReply
        : 'I could not get a response right now. Please try again.';
    final savedMemories = result['saved_memories'] is List
        ? (result['saved_memories'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
        : <Map<String, dynamic>>[];
    final persistence = result['persistence'] is Map
        ? Map<String, dynamic>.from(result['persistence'] as Map)
        : <String, dynamic>{};
    final recDoctors = result['recommended_doctors'] is List
        ? (result['recommended_doctors'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
        : <Map<String, dynamic>>[];
    final medInfo = result['medicine_info'] is List
        ? (result['medicine_info'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
        : <Map<String, dynamic>>[];
    final careDiagram = result['care_diagram'] is Map
        ? Map<String, dynamic>.from(result['care_diagram'] as Map)
        : null;
    final generatedImageUrl = result['generated_image_url']?.toString();
    final savedLog = result['saved_log'] is Map
        ? Map<String, dynamic>.from(result['saved_log'] as Map)
        : null;

    final resolvedId = savedLog?['id'] ?? fallbackId;
    final tagsMap = result['structured_tags'] is Map
        ? Map<String, dynamic>.from(result['structured_tags'] as Map)
        : null;
    final rawScope = (result['person_scope'] ?? tagsMap?['person_scope'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final isThirdPerson = _isThirdPersonMessage(
      rawMessage: rawMessage,
      explicitPersonScope: rawScope,
      structuredTags: tagsMap,
    );
    final resolvedPersonScope = rawScope.isNotEmpty
        ? rawScope
        : (isThirdPerson ? 'third_person' : 'first_person');
    final isEmergency =
        result['is_emergency'] == true || tagsMap?['is_emergency'] == true;
    final emergencyInfo = result['emergency_info'] is Map
        ? Map<String, dynamic>.from(result['emergency_info'] as Map)
        : (tagsMap?['emergency_info'] is Map
              ? Map<String, dynamic>.from(tagsMap!['emergency_info'] as Map)
              : null);
    final rawHospitals =
        result['nearby_hospitals'] ?? tagsMap?['nearby_hospitals'];
    final nearbyHospitals = rawHospitals is List
        ? rawHospitals
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
        : <Map<String, dynamic>>[];

    return {
      'id': ?resolvedId,
      'raw_message': rawMessage,
      'ai_reply': replyText,
      'is_edited': isEdited,
      'intent': result['mode'] ?? result['intent'],
      'person_scope': resolvedPersonScope,
      'should_log_to_timeline': isThirdPerson
          ? false
          : (result['log_to_timeline'] ?? result['should_log_to_timeline']),
      'structured_tags': result['structured_tags'],
      'saved_memories': isThirdPerson
          ? const <Map<String, dynamic>>[]
          : savedMemories,
      'persistence': persistence,
      'recommended_doctors': recDoctors,
      'medicine_info': medInfo,
      'care_diagram': ?careDiagram,
      if (generatedImageUrl != null && generatedImageUrl.isNotEmpty)
        'generated_image_url': generatedImageUrl,
      if (isEmergency) 'is_emergency': true,
      'emergency_info': ?emergencyInfo,
      if (nearbyHospitals.isNotEmpty) 'nearby_hospitals': nearbyHospitals,
      if (result['early_risk_alert'] is Map)
        'early_risk_alert': Map<String, dynamic>.from(result['early_risk_alert'] as Map),
      if (result['biomarker_trends'] is List)
        'biomarker_trends': result['biomarker_trends'],
      'log_date': result['log_date'],
      if (result['route'] != null) 'route': result['route'],
      'created_at': savedLog?['created_at'] ?? DateTime.now().toIso8601String(),
      'is_error':
          result['is_error'] == true ||
          result['route'] == 'ai_error' ||
          persistence['db_saved'] == false,
    };
  }

  Future<Map<String, dynamic>> _enrichResultWithEmergencyAndHospitals(
    String userText,
    Map<String, dynamic> rawResult,
  ) async {
    final result = Map<String, dynamic>.from(rawResult);
    final tags = result['structured_tags'] is Map
        ? Map<String, dynamic>.from(result['structured_tags'] as Map)
        : <String, dynamic>{};

    final isEmergency =
        result['is_emergency'] == true ||
        tags['is_emergency'] == true ||
        CareFlowAiEmergencyHelper.isEmergencyText(userText);

    final rawNearby = result['nearby_hospitals'] ?? tags['nearby_hospitals'];
    var nearby = rawNearby is List
        ? rawNearby
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
        : <Map<String, dynamic>>[];

    final rawInfo = result['emergency_info'] ?? tags['emergency_info'];
    final emergencyInfo = rawInfo is Map
        ? Map<String, dynamic>.from(rawInfo)
        : <String, dynamic>{};

    if (isEmergency) {
      if (nearby.isEmpty) {
        try {
          if (widget.nearbyClinicsLoaderForTesting != null) {
            nearby = await widget.nearbyClinicsLoaderForTesting!('emergency');
          } else {
            nearby = await _service.fetchNearbyClinics(
              specialtyHint: 'emergency',
            );
          }
        } catch (_) {}
      }

      if (emergencyInfo['caretaker_notified'] != true) {
        try {
          final alertRes = await _service.notifyEmergencyContactIfConfigured(
            emergencyMessage: userText,
          );
          if (alertRes['notified'] == true ||
              alertRes['caretaker_notified'] == true) {
            emergencyInfo['caretaker_notified'] = true;
          }
          if (alertRes['caretaker_name'] != null &&
              alertRes['caretaker_name'].toString().isNotEmpty) {
            emergencyInfo['caretaker_name'] = alertRes['caretaker_name'];
          }
          if (alertRes['caretaker_phone'] != null &&
              alertRes['caretaker_phone'].toString().isNotEmpty) {
            emergencyInfo['caretaker_phone'] = alertRes['caretaker_phone'];
          }
        } catch (_) {}
      }

      final rawSteps = emergencyInfo['first_aid_steps'];
      if (rawSteps is! List || rawSteps.isEmpty) {
        emergencyInfo['first_aid_steps'] =
            CareFlowAiEmergencyHelper.firstAidStepsForEmergency(userText);
      }
      emergencyInfo['ambulance_number'] ??= '108';
      emergencyInfo['helpline_number'] ??= '112';
      result['is_emergency'] = true;
      result['emergency_info'] = emergencyInfo;
    }

    if (nearby.isNotEmpty) {
      result['nearby_hospitals'] = nearby;
    }
    return result;
  }

  Future<String?> _tryBuildOfflineInstantReply(String text) async {
    final lower = text.toLowerCase().trim();
    final nowUtc = DateTime.now().toUtc();
    final ist = nowUtc.add(const Duration(hours: 5, minutes: 30));

    // 1. IST time / date
    if (RegExp(r'\b(what\s+time|current\s+time|time\s+is\s+it|ist\s+time|what\s+date|today.?s\s+date|what\s+day)\b')
        .hasMatch(lower)) {
      final dateLabel = MedicationReminder.formatIstDate(nowUtc);
      final timeLabel = MedicationReminder.formatIstTime12h(nowUtc, padHour: true);
      return 'It is **$timeLabel IST** on **$dateLabel**.';
    }

    // 2. Warm greeting using cached first name
    if (RegExp(r'^(hi|hello|hey|good\s+morning|good\s+afternoon|good\s+evening|namaste)[!.? ]*$')
        .hasMatch(lower)) {
      final greeting = AiDailyLogRepository.istGreetingForNow(nowUtc);
      final name = (_patientFirstName != null && _patientFirstName!.isNotEmpty)
          ? ', $_patientFirstName'
          : '';
      return '$greeting$name! You are currently offline, so I can still show your saved IST time and today\'s medicines. Connect to the internet to ask medical questions.';
    }

    // 3. Cached today's medicines
    if (RegExp(r'\b(today.?s\s+medic|my\s+medic|my\s+pill|my\s+tablet|scheduled\s+dose|reminder)\b')
        .hasMatch(lower)) {
      final user = _currentUser();
      if (user == null) return null;
      try {
        final db = await CareFlowLocalDb.getInstance();
        final remMaps = await db.getReminders(user.id, activeOnly: true);
        if (remMaps.isEmpty) {
          return 'No saved medicines found on this device yet. Connect once to sync your reminders.';
        }
        final lines = <String>[];
        for (final m in remMaps) {
          final rem = MedicationReminder.fromJson(m);
          if (!rem.isDueOn(ist)) continue;
          final times = rem.reminderTimes
              .map((t) => MedicationReminder.formatTime12h(t))
              .join(', ');
          lines.add('- **${rem.medicineName}** (${rem.dosage}) — $times • ${rem.mealInstruction}');
        }
        if (lines.isEmpty) {
          return 'You have no active medicine reminders scheduled for today in your saved data.';
        }
        return '**Today\'s saved medicines (offline):**\n${lines.join('\n')}';
      } catch (_) {
        return null;
      }
    }

    return null;
  }

  Future<void> _sendMessage([String? presetMessage]) async {
    final text = (presetMessage ?? _controller.text).trim();
    if (text.isEmpty || _sending) return;

    // Offline-first handling: instant local answers for IST/greeting/saved meds;
    // otherwise queue the message with a clock icon (NEVER fabricate medical advice).
    if (!OfflineSyncService.instance.isOnline.value) {
      _controller.clear();
      final instantReply = await _tryBuildOfflineInstantReply(text);
      final nowIso = DateTime.now().toIso8601String();
      if (instantReply != null) {
        if (!mounted) return;
        setState(() {
          _isNewChatView = false;
          _logs.add({
            'raw_message': text,
            'ai_reply': instantReply,
            'structured_tags': const <String, dynamic>{'offline_local': true},
            'saved_memories': const <Map<String, dynamic>>[],
            'created_at': nowIso,
            'is_optimistic': false,
          });
        });
        _service.updateCachedLogs(_logs);
        _scrollToBottom();
        return;
      }

      final user = _currentUser();
      if (user != null) {
        final queuedRow = await OfflineSyncService.instance.queueAiChatMessage(
          userId: user.id,
          message: text,
          logDate: _selectedDateStr ?? _todayIstStr,
          language: _language,
          detailLevel: _detailLevel,
        );
        if (!mounted) return;
        setState(() {
          _isNewChatView = false;
          _logs.add(queuedRow);
        });
        _service.updateCachedLogs(_logs);
        _scrollToBottom();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              "You're offline — connect to ask CareFlow AI. Message queued to send automatically.",
            ),
          ),
        );
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("You're offline — connect to ask CareFlow AI."),
          ),
        );
      }
      return;
    }

    final history = _buildHistory();
    _service.updateCachedLogs(_logs);
    _controller.clear();
    final nowIso = DateTime.now().toIso8601String();
    setState(() {
      _sending = true;
      _isNewChatView = false;
      _logs.add({
        'raw_message': text,
        'ai_reply': null,
        'structured_tags': null,
        'saved_memories': const <Map<String, dynamic>>[],
        'created_at': nowIso,
        'is_optimistic': true,
      });
    });
    _scrollToBottom();

    try {
      final locationCtx = await _tryGetLocationContext();
      final rawResult = await _service.sendMessage(
        message: text,
        targetDate: _selectedDateStr,
        history: history,
        location: locationCtx,
        language: _language,
        detailLevel: _detailLevel,
      );
      final result = await _enrichResultWithEmergencyAndHospitals(
        text,
        rawResult,
      );

      if (mounted) {
        setState(() {
          _sending = false;
          final lastIdx = _logs.indexWhere((l) => l['is_optimistic'] == true);
          if (lastIdx != -1) {
            _logs[lastIdx] = _mapResultToLog(rawMessage: text, result: result);
          }
        });
        _service.updateCachedLogs(_logs);
        _scrollToBottom();
      }
    } catch (e) {
      if (AiHealthService.isPersonalHealthSummaryQuery(text)) {
        try {
          final fallbackResult = await _service.buildLocalPersonalSummary(
            targetDate: _selectedDateStr,
            history: history,
          );
          if (mounted) {
            setState(() {
              _sending = false;
              final lastIdx = _logs.indexWhere(
                (l) => l['is_optimistic'] == true,
              );
              if (lastIdx != -1) {
                _logs[lastIdx] = _mapResultToLog(
                  rawMessage: text,
                  result: fallbackResult,
                );
              }
            });
            _service.updateCachedLogs(_logs);
            _scrollToBottom();
            return;
          }
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _sending = false;
          final lastIdx = _logs.indexWhere((l) => l['is_optimistic'] == true);
          if (lastIdx != -1) {
            _logs[lastIdx] = {
              ..._logs[lastIdx],
              'ai_reply':
                  '$kAiAssistantName is taking a little extra time right now. Please tap Retry to try again.',
              'is_optimistic': false,
              'is_error': true,
              'persistence': const {'db_saved': false, 'chat_saved': false},
            };
          }
        });
        _service.updateCachedLogs(_logs);
        _scrollToBottom();
      }
    }
  }

  Future<void> _regenerateLogAtIndex({
    required int index,
    required Map<String, dynamic> previousLog,
    required String messageText,
    required bool isEdited,
  }) async {
    if (_sending || index < 0 || index >= _logs.length) return;
    final cleanMsg = messageText.trim();
    if (cleanMsg.isEmpty) return;

    final logId = previousLog['id']?.toString();
    final history = _buildHistory(excludeIndex: index);
    _service.updateCachedLogs(_logs);

    setState(() {
      _sending = true;
      _logs[index] = {
        ...previousLog,
        'raw_message': cleanMsg,
        'ai_reply': null,
        'is_edited': isEdited,
        'is_error': false,
        'persistence': null,
        'is_optimistic': true,
      };
    });

    try {
      final locationCtx = await _tryGetLocationContext();
      final rawResult = (logId != null && logId.isNotEmpty)
          ? await _service.editAndRegenerateMessage(
              logId: logId,
              updatedMessage: cleanMsg,
              targetDate: _selectedDateStr,
              history: history,
              location: locationCtx,
              language: _language,
              detailLevel: _detailLevel,
            )
          : await _service.sendMessage(
              message: cleanMsg,
              targetDate: _selectedDateStr,
              history: history,
              location: locationCtx,
              language: _language,
              detailLevel: _detailLevel,
            );
      final result = await _enrichResultWithEmergencyAndHospitals(
        cleanMsg,
        rawResult,
      );

      if (!mounted) return;
      setState(() {
        _sending = false;
        if (index < _logs.length) {
          _logs[index] = _mapResultToLog(
            rawMessage: cleanMsg,
            result: result,
            fallbackId: logId,
            isEdited: isEdited,
          );
        }
      });
      _service.updateCachedLogs(_logs);
    } catch (e) {
      if (AiHealthService.isPersonalHealthSummaryQuery(cleanMsg)) {
        try {
          final fallbackResult = await _service.buildLocalPersonalSummary(
            targetDate: _selectedDateStr,
            history: history,
          );
          if (!mounted) return;
          setState(() {
            _sending = false;
            if (index < _logs.length) {
              _logs[index] = _mapResultToLog(
                rawMessage: cleanMsg,
                result: fallbackResult,
                fallbackId: logId,
                isEdited: isEdited,
              );
            }
          });
          _service.updateCachedLogs(_logs);
          return;
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _sending = false;
        if (index < _logs.length) {
          _logs[index] = {
            ...previousLog,
            'is_error': true,
            'is_optimistic': false,
            'persistence': const {'db_saved': false, 'chat_saved': false},
          };
        }
      });
    }
  }

  Future<void> _retryFailedMessage(int index, Map<String, dynamic> log) async {
    final rawMessage = (log['raw_message'] ?? '').toString().trim();
    if (rawMessage.isEmpty) return;
    await _regenerateLogAtIndex(
      index: index,
      previousLog: Map<String, dynamic>.from(log),
      messageText: rawMessage,
      isEdited: log['is_edited'] == true,
    );
  }

  Future<void> _editUserMessage(int index, Map<String, dynamic> log) async {
    if (_sending) return;
    final originalText = log['raw_message']?.toString() ?? '';

    final updatedText = await showDialog<String>(
      context: context,
      builder: (dialogCtx) => _EditMessageDialog(initialText: originalText),
    );

    if (updatedText == null ||
        updatedText.trim().isEmpty ||
        updatedText.trim() == originalText.trim() ||
        !mounted) {
      return;
    }

    await _regenerateLogAtIndex(
      index: index,
      previousLog: Map<String, dynamic>.from(log),
      messageText: updatedText.trim(),
      isEdited: true,
    );
  }

  Future<void> _deleteSingleMessage(
    int index,
    Map<String, dynamic> log, {
    required String target,
  }) async {
    final logId = log['id']?.toString();
    if (logId != null && logId.isNotEmpty) {
      await _service.deleteMessage(logId: logId, target: target);
    }

    if (!mounted) return;
    setState(() {
      final rawMsg = (log['raw_message'] ?? '').toString().trim();
      final aiReply = (log['ai_reply'] ?? '').toString().trim();

      if (target == 'user') {
        if (aiReply.isEmpty) {
          _logs.removeAt(index);
        } else {
          _logs[index] = {...log, 'raw_message': ''};
        }
      } else if (target == 'ai') {
        if (rawMsg.isEmpty) {
          _logs.removeAt(index);
        } else {
          _logs[index] = {
            ...log,
            'ai_reply': null,
            'care_diagram': null,
            'generated_image_url': null,
          };
        }
      } else {
        _logs.removeAt(index);
      }
    });

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Message removed from chat.'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  Future<void> _confirmAndDeleteChat() async {
    if (_logs.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Chat History?'),
        content: Text(
          _selectedDateStr != null
              ? 'Delete all messages from $_selectedDateStr?'
              : 'Remove this entire CareFlow AI conversation thread from chat history?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('confirm_delete_chat_btn'),
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete Chat'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    final user = _currentUser();
    if (user != null) {
      await _service.deleteChatThread(
        patientId: user.id,
        logDate: _selectedDateStr,
      );
    }
    if (!mounted) return;
    setState(() => _logs.clear());
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Chat conversation deleted.')));
  }

  Future<void> _openNearestClinicsSheet({
    String? medicineName,
    String? clinicQuery,
  }) async {
    final isMed = medicineName != null && medicineName.trim().isNotEmpty;
    final title = isMed
        ? 'Nearest Clinics & Pharmacies'
        : 'Certified Clinics & Hospitals';
    final subtitle = isMed
        ? 'Confirm $medicineName or visit an approved clinic near you'
        : 'Approved CareFlow clinics & hospitals near you';
    final mapsQuery = isMed
        ? '$medicineName pharmacy clinic hospital near me'
        : (clinicQuery != null &&
                  clinicQuery.trim().isNotEmpty &&
                  clinicQuery != 'search'
              ? '$clinicQuery clinic hospital near me'
              : 'clinic hospital near me');

    var clinics = <Map<String, dynamic>>[];
    var sheetLoading = true;
    var loadStarted = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setSheetState) {
          if (sheetLoading && !loadStarted) {
            loadStarted = true;
            Future<void>.microtask(() async {
              final loaded = widget.nearbyClinicsLoaderForTesting != null
                  ? await widget.nearbyClinicsLoaderForTesting!(clinicQuery)
                  : await _service.fetchNearbyClinics(
                      specialtyHint: clinicQuery,
                    );
              if (sheetCtx.mounted) {
                setSheetState(() {
                  clinics = loaded;
                  sheetLoading = false;
                });
              }
            });
          }

          return CareFlowNearestClinicsSheet(
            title: title,
            subtitle: subtitle,
            searchQuery: mapsQuery,
            clinics: clinics,
            loading: sheetLoading,
            launchUrlCallback: widget.launchUrlForTesting,
            onBookClinicTap: () {
              Navigator.pop(sheetCtx);
              if (mounted) {
                Navigator.pushNamed(context, '/patient/doctors');
              }
            },
          );
        },
      ),
    );
  }

  Future<void> _openAttachmentSheet() async {
    if (_sending) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetCtx) => SafeArea(
        key: const Key('ai_attachment_sheet'),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Analyze Image or Document',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              const Text(
                'Upload a lab report, prescription, or photo to extract structured details and save permanently.',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 12),
              ListTile(
                key: const Key('attach_upload_image_opt'),
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFEFF6FF),
                  child: Icon(
                    Icons.image_outlined,
                    color: AppColors.primaryBlue,
                  ),
                ),
                title: const Text(
                  'Upload Medical Image / Lab Report',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                subtitle: const Text('JPG, PNG, or scan from gallery'),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _pickAttachmentOrUpload(isPdfOnly: false);
                },
              ),
              ListTile(
                key: const Key('attach_take_photo_opt'),
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFF5F3FF),
                  child: Icon(
                    Icons.camera_alt_outlined,
                    color: Color(0xFF7C3AED),
                  ),
                ),
                title: const Text(
                  'Take Photo',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                subtitle: const Text('Capture medical photo with camera'),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _capturePhotoFromCamera();
                },
              ),
              ListTile(
                key: const Key('attach_upload_pdf_opt'),
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFECFDF5),
                  child: Icon(
                    Icons.picture_as_pdf_outlined,
                    color: Color(0xFF047857),
                  ),
                ),
                title: const Text(
                  'Upload PDF',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                subtitle: const Text('Lab report or discharge summary PDF'),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _pickAttachmentOrUpload(isPdfOnly: true);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _capturePhotoFromCamera() async {
    if (kIsWeb) {
      await _pickAttachmentOrUpload(isPdfOnly: false);
      return;
    }
    try {
      final picker = ImagePicker();
      final XFile? photo = await picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 90,
      );
      if (photo == null) return;
      final bytes = await photo.readAsBytes();
      if (bytes.isEmpty) return;
      final mimeType = ReportAnalysisService.normalizeMimeType(
        photo.mimeType ?? 'image/jpeg',
        photo.name,
        bytes,
      );
      if (mounted) {
        setState(() {
          _stagedAttachment = _StagedAttachment(
            fileName: photo.name.isNotEmpty ? photo.name : 'camera_report.jpg',
            bytes: bytes,
            mimeType: mimeType,
            isImage: true,
          );
        });
      }
    } catch (e) {
      debugPrint('[AiChatScreen] Camera unavailable, falling back to file picker: $e');
      if (mounted) {
        await _pickAttachmentOrUpload(isPdfOnly: false);
      }
    }
  }

  Future<void> _pickAttachmentOrUpload({bool isPdfOnly = false}) async {
    try {
      if (widget.uploadReportForTesting != null) {
        await _analyzeAttachment(
          fileName: isPdfOnly ? 'lab_report.pdf' : 'lab_report.jpg',
          bytes: Uint8List.fromList(const [1, 2, 3]),
          mimeType: isPdfOnly ? 'application/pdf' : 'image/jpeg',
        );
        return;
      }

      final PlatformFile? file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: isPdfOnly
            ? ['pdf']
            : ['jpg', 'jpeg', 'png', 'webp', 'heic', 'heif', 'pdf'],
      );
      if (file == null) return;

      var bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        try {
          bytes = await file.xFile.readAsBytes();
        } catch (_) {}
      }
      if (bytes.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not read selected file.')),
          );
        }
        return;
      }

      final rawExt =
          file.extension?.toLowerCase() ??
          (file.name.contains('.')
              ? file.name.split('.').last.toLowerCase()
              : 'pdf');
      final guessMime = (file.xFile.mimeType ?? '').trim().isNotEmpty
          ? file.xFile.mimeType!
          : (rawExt == 'pdf'
                ? 'application/pdf'
                : rawExt == 'png'
                ? 'image/png'
                : rawExt == 'webp'
                ? 'image/webp'
                : 'image/jpeg');
      final mimeType = ReportAnalysisService.normalizeMimeType(
        guessMime,
        file.name,
        bytes,
      );

      if (mounted) {
        setState(() {
          _stagedAttachment = _StagedAttachment(
            fileName: file.name,
            bytes: bytes,
            mimeType: mimeType,
            isImage: mimeType.startsWith('image/'),
          );
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Could not attach file: $e')));
      }
    }
  }

  Future<void> _handleSendOrAnalyze() async {
    if (_sending) return;
    final staged = _stagedAttachment;
    final promptText = _controller.text.trim();
    if (staged != null) {
      if (!OfflineSyncService.instance.isOnline.value) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                "You're offline — connect to ask CareFlow AI to analyze a new report.",
              ),
            ),
          );
        }
        return;
      }
      setState(() => _stagedAttachment = null);
      await _analyzeAttachment(
        fileName: staged.fileName,
        bytes: staged.bytes,
        mimeType: staged.mimeType,
        userNote: promptText,
      );
      return;
    }
    await _sendMessage();
  }

  Future<void> _pickAndUploadReport() async {
    await _pickAttachmentOrUpload(isPdfOnly: false);
    if (_stagedAttachment != null) {
      await _handleSendOrAnalyze();
    }
  }

  Future<void> _retryReadingReport(int index, Map<String, dynamic> log) async {
    if (_sending) return;
    final tags = log['structured_tags'] is Map
        ? Map<String, dynamic>.from(log['structured_tags'] as Map)
        : <String, dynamic>{};
    final persistence = log['persistence'] is Map
        ? Map<String, dynamic>.from(log['persistence'] as Map)
        : <String, dynamic>{};

    final fileName =
        (log['file_name'] ?? tags['file_name'] ?? 'medical_report.png')
            .toString();
    final mimeType = (log['mime_type'] ?? tags['mime_type'] ?? 'image/jpeg')
        .toString();
    final storagePath = (log['storage_path'] ?? tags['storage_path'] ?? '')
        .toString();
    final localBytes = log['local_image_bytes'] is Uint8List
        ? log['local_image_bytes'] as Uint8List
        : Uint8List(0);
    final reportId = (tags['report_id'] ?? persistence['report_id'] ?? '')
        .toString();
    final extractionId =
        (tags['extraction_id'] ?? persistence['extraction_id'] ?? '')
            .toString();
    final logId = (log['id'] ?? persistence['log_id'] ?? '').toString();

    await _analyzeAttachment(
      fileName: fileName,
      bytes: localBytes,
      mimeType: mimeType,
      retryIndex: index,
      retryStoragePath: storagePath.isNotEmpty ? storagePath : null,
      retryReportId: reportId.isNotEmpty ? reportId : null,
      retryExtractionId: extractionId.isNotEmpty ? extractionId : null,
      retryLogId: logId.isNotEmpty ? logId : null,
    );
  }

  Future<void> _showFullScreenImage({
    Uint8List? bytes,
    String? imageUrl,
    required String title,
  }) async {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.9),
      builder: (dlgCtx) => Dialog.fullscreen(
        key: const Key('fullscreen_image_viewer'),
        backgroundColor: Colors.black,
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    IconButton(
                      key: const Key('close_fullscreen_image_btn'),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: Colors.white,
                      ),
                      onPressed: () => Navigator.pop(dlgCtx),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: InteractiveViewer(
                  minScale: 0.5,
                  maxScale: 4.5,
                  child: Center(
                    child: bytes != null && bytes.isNotEmpty
                        ? Image.memory(
                            bytes,
                            fit: BoxFit.contain,
                            errorBuilder: (_, _, _) => const Icon(
                              Icons.broken_image_outlined,
                              color: Colors.white54,
                              size: 56,
                            ),
                          )
                        : (imageUrl != null && imageUrl.isNotEmpty
                              ? Image.network(
                                  imageUrl,
                                  fit: BoxFit.contain,
                                  errorBuilder: (_, _, _) => const Icon(
                                    Icons.broken_image_outlined,
                                    color: Colors.white54,
                                    size: 56,
                                  ),
                                )
                              : const Icon(
                                  Icons.image_not_supported_outlined,
                                  color: Colors.white54,
                                  size: 56,
                                )),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _analyzeAttachment({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String userNote = '',
    int? retryIndex,
    String? retryStoragePath,
    String? retryReportId,
    String? retryExtractionId,
    String? retryLogId,
  }) async {
    final previousLogSnapshot =
        (retryIndex != null && retryIndex >= 0 && retryIndex < _logs.length)
        ? Map<String, dynamic>.from(_logs[retryIndex])
        : null;
    try {
      Map<String, dynamic> extraction;
      var displayFileName = fileName;
      final existingMessage =
          previousLogSnapshot?['raw_message']?.toString() ?? '';
      final bubbleMessage = existingMessage.isNotEmpty
          ? existingMessage
          : (userNote.isNotEmpty
                ? 'Uploaded $fileName: $userNote'
                : 'Uploaded medical report: $displayFileName');
      final localBytesForBubble =
          (bytes.isNotEmpty && mimeType.startsWith('image/'))
          ? bytes
          : (previousLogSnapshot?['local_image_bytes'] is Uint8List
                ? previousLogSnapshot!['local_image_bytes'] as Uint8List
                : null);
      final priorImageUrl = previousLogSnapshot?['image_url']?.toString();

      if (userNote.isNotEmpty) {
        _controller.clear();
      }

      if (widget.uploadReportForTesting != null) {
        setState(() {
          _sending = true;
          _isNewChatView = false;
          final optimisticEntry = <String, dynamic>{
            'id': ?retryLogId,
            'raw_message': bubbleMessage,
            'ai_reply': null,
            'structured_tags': previousLogSnapshot?['structured_tags'],
            'saved_memories': const <Map<String, dynamic>>[],
            'created_at':
                previousLogSnapshot?['created_at'] ??
                DateTime.now().toIso8601String(),
            'local_image_bytes': ?localBytesForBubble,
            'image_url': ?priorImageUrl,
            'storage_path': ?retryStoragePath,
            'file_name': displayFileName,
            'mime_type': mimeType,
            'is_optimistic': true,
          };
          if (retryIndex != null &&
              retryIndex >= 0 &&
              retryIndex < _logs.length) {
            _logs[retryIndex] = optimisticEntry;
          } else {
            _logs.add(optimisticEntry);
          }
        });
        extraction = await widget.uploadReportForTesting!();
        displayFileName = (extraction['file_name'] ?? displayFileName)
            .toString();
      } else {
        final user = _currentUser();
        if (user == null) return;

        setState(() {
          _sending = true;
          _isNewChatView = false;
          final optimisticEntry = <String, dynamic>{
            'id': ?retryLogId,
            'raw_message': bubbleMessage,
            'ai_reply': null,
            'structured_tags': previousLogSnapshot?['structured_tags'],
            'saved_memories': const <Map<String, dynamic>>[],
            'created_at':
                previousLogSnapshot?['created_at'] ??
                DateTime.now().toIso8601String(),
            'local_image_bytes': ?localBytesForBubble,
            'image_url': ?priorImageUrl,
            'storage_path': ?retryStoragePath,
            'file_name': displayFileName,
            'mime_type': mimeType,
            'is_optimistic': true,
          };
          if (retryIndex != null &&
              retryIndex >= 0 &&
              retryIndex < _logs.length) {
            _logs[retryIndex] = optimisticEntry;
          } else {
            _logs.add(optimisticEntry);
          }
        });
        _scrollToBottom();

        extraction = await _reportService.uploadAndAnalyze(
          patientId: user.id,
          fileName: displayFileName,
          bytes: bytes,
          mimeType: mimeType,
          userNote: userNote,
          existingStoragePath: retryStoragePath,
          retryReportId: retryReportId,
          retryExtractionId: retryExtractionId,
          retryLogId: retryLogId,
          language: _language,
          detailLevel: _detailLevel,
          onStageChanged: (stage) {
            if (mounted) setState(() => _uploadStage = stage);
          },
        );
      }

      final persistence = extraction['persistence'] is Map
          ? Map<String, dynamic>.from(extraction['persistence'] as Map)
          : <String, dynamic>{};
      final isVerifiedSaved =
          persistence['storage_saved'] == true &&
          persistence['db_saved'] == true;

      if (!isVerifiedSaved) {
        throw Exception(
          persistence['error']?.toString() ??
              'Report upload could not be verified in Storage and Database.',
        );
      }

      final rawStructured =
          extraction['extracted_data'] ?? extraction['structured_data'];
      final extractedData = rawStructured is Map
          ? Map<String, dynamic>.from(rawStructured)
          : <String, dynamic>{};

      final summary =
          (extraction['plain_summary'] ??
                  extractedData['summary'] ??
                  'Your file "$displayFileName" was analyzed and saved.')
              .toString()
              .trim();
      final type =
          (extraction['report_type'] ??
                  extractedData['report_type'] ??
                  'Medical Report')
              .toString();
      final date =
          (extraction['report_date'] ?? extractedData['report_date'] ?? '')
              .toString()
              .trim();
      final diagnosis =
          (extraction['diagnosis'] ?? extractedData['diagnosis'] ?? '')
              .toString()
              .trim();
      final labName =
          (extraction['lab_name'] ?? extractedData['lab_name'] ?? '')
              .toString()
              .trim();
      final rawMetrics =
          extraction['extracted_metrics'] ?? extractedData['extracted_metrics'];
      final metrics = rawMetrics is List
          ? rawMetrics
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
          : <Map<String, dynamic>>[];
      final rawMedicines =
          extraction['medicines'] ?? extractedData['medicines'];
      final medicines = rawMedicines is List
          ? rawMedicines
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
          : <Map<String, dynamic>>[];
      final rawBillItems =
          extraction['bill_items'] ?? extractedData['bill_items'];
      final billItems = rawBillItems is List
          ? rawBillItems
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
          : <Map<String, dynamic>>[];
      final totalAmount =
          (extraction['total_amount'] ?? extractedData['total_amount'] ?? '')
              .toString()
              .trim();
      final rawDocMeta =
          extraction['document_meta'] ?? extractedData['document_meta'];
      final documentMeta = rawDocMeta is Map
          ? Map<String, dynamic>.from(rawDocMeta)
          : <String, dynamic>{};
      if (labName.isNotEmpty) {
        documentMeta['lab_name'] ??= labName;
      }
      if (date.isNotEmpty) {
        documentMeta['report_date'] ??= date;
      }
      if (totalAmount.isNotEmpty) {
        documentMeta['total_amount'] ??= totalAmount;
      }

      final flagged = _cleanList(
        extraction['flagged_findings'] ?? extractedData['flagged_findings'],
      );
      final isRetryable =
          extraction['retryable'] == true ||
          extractedData['retryable'] == true ||
          persistence['retryable'] == true ||
          persistence['ai_fallback'] == true;
      final resolvedStoragePath =
          (extraction['storage_path'] ??
                  extractedData['storage_path'] ??
                  retryStoragePath ??
                  '')
              .toString()
              .trim();
      final resolvedMime =
          (extraction['mime_type'] ?? extractedData['mime_type'] ?? mimeType)
              .toString()
              .trim();
      final resolvedImageUrl = resolvedMime.startsWith('image/')
          ? (extraction['image_url'] ??
                    extraction['file_url'] ??
                    extraction['signed_url'] ??
                    extractedData['image_url'] ??
                    priorImageUrl ??
                    '')
                .toString()
                .trim()
          : '';
      final resolvedReportId = (persistence['report_id'] ?? retryReportId ?? '')
          .toString()
          .trim();
      final resolvedExtractionId =
          (persistence['extraction_id'] ??
                  extraction['id'] ??
                  retryExtractionId ??
                  '')
              .toString()
              .trim();
      final resolvedPersonScope =
          (extraction['person_scope'] ??
                  extractedData['person_scope'] ??
                  (_isThirdPersonMessage(rawMessage: userNote)
                      ? 'third_person'
                      : 'first_person'))
              .toString()
              .trim()
              .toLowerCase();
      final isThirdPersonReport = resolvedPersonScope == 'third_person';

      final lines = <String>[
        '**$type${labName.isNotEmpty ? ' • $labName' : ''}${date.isNotEmpty ? ' ($date)' : ''}**',
        summary,
      ];
      if (diagnosis.isNotEmpty &&
          !summary.toLowerCase().contains(diagnosis.toLowerCase())) {
        lines.add('**Diagnosis Noted:** $diagnosis');
      }
      if (flagged.isNotEmpty && metrics.isEmpty) {
        lines.add('**Key Highlights:** ${flagged.join(' • ')}');
      }

      final logId = persistence['log_id']?.toString() ?? retryLogId;

      if (mounted) {
        setState(() {
          _sending = false;
          final lastIdx =
              retryIndex ?? _logs.indexWhere((l) => l['is_optimistic'] == true);
          if (lastIdx != -1 && lastIdx < _logs.length) {
            _logs[lastIdx] = {
              'id': ?logId,
              'raw_message': bubbleMessage,
              'ai_reply': lines.join('\n\n'),
              'local_image_bytes': ?localBytesForBubble,
              if (resolvedImageUrl.isNotEmpty) 'image_url': resolvedImageUrl,
              if (resolvedStoragePath.isNotEmpty)
                'storage_path': resolvedStoragePath,
              'file_name': displayFileName,
              'mime_type': resolvedMime,
              'retryable': isRetryable,
              'person_scope': resolvedPersonScope,
              'structured_tags': {
                'person_scope': resolvedPersonScope,
                'is_third_person': isThirdPersonReport,
                'is_timeline_event': !isThirdPersonReport,
                'diagnosis': diagnosis,
                'lab_name': labName,
                'document_meta': documentMeta,
                'medicines': medicines,
                'extracted_metrics': metrics,
                'bill_items': billItems,
                'total_amount': totalAmount,
                if (resolvedStoragePath.isNotEmpty)
                  'storage_path': resolvedStoragePath,
                if (resolvedImageUrl.isNotEmpty) 'image_url': resolvedImageUrl,
                'file_name': displayFileName,
                'mime_type': resolvedMime,
                if (resolvedReportId.isNotEmpty) 'report_id': resolvedReportId,
                if (resolvedExtractionId.isNotEmpty)
                  'extraction_id': resolvedExtractionId,
                'overall_status': extraction['overall_status'] ??
                    extractedData['overall_status'],
                'confidence': extraction['confidence'] ??
                    extractedData['confidence'],
                'review_status': extraction['review_status'] ??
                    extractedData['review_status'] ??
                    'draft',
                'numbered_steps': extraction['numbered_steps'] ??
                    extractedData['numbered_steps'] ??
                    const <String>[],
                'medicine_drafts': extraction['medicine_drafts'] ?? medicines,
                'canonical_metrics': extraction['canonical_metrics'] ??
                    extractedData['canonical_metrics'] ??
                    const <Map<String, dynamic>>[],
                'early_risk_alert': extraction['early_risk_alert'],
                'retryable': isRetryable,
              },
              'early_risk_alert': extraction['early_risk_alert'],
              'saved_memories': const <Map<String, dynamic>>[],
              'persistence': persistence,
              'created_at':
                  previousLogSnapshot?['created_at'] ??
                  DateTime.now().toIso8601String(),
            };
          }
          _uploadStage = null;
        });
        _service.updateCachedLogs(_logs);
        _scrollToBottom();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _uploadStage = null;
          // Keep the optimistic upload bubble inline with an explicit Retry state!
          final targetIdx = retryIndex ??
              _logs.indexWhere((l) => l['is_optimistic'] == true);
          if (targetIdx != -1 && targetIdx < _logs.length) {
            _logs[targetIdx] = {
              ..._logs[targetIdx],
              'is_optimistic': false,
              'is_error': true,
              'retryable': true,
              'ai_reply':
                  'Could not finish analyzing "$fileName": $e\n\nTap **Retry Reading Report** below to try again.',
              'persistence': const {'db_saved': false, 'storage_saved': false},
            };
          }
        });
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Report upload error: $e')));
      }
    }
  }

  String _formatTimestamp(dynamic rawCreatedAt) {
    if (rawCreatedAt == null) return '';
    final parsed = DateTime.tryParse(rawCreatedAt.toString())?.toLocal();
    if (parsed == null) return '';

    final hour12 = parsed.hour % 12 == 0 ? 12 : parsed.hour % 12;
    final minute = parsed.minute.toString().padLeft(2, '0');
    final period = parsed.hour >= 12 ? 'PM' : 'AM';
    final timePart = '$hour12:$minute $period';

    final now = DateTime.now();
    final isToday =
        parsed.year == now.year &&
        parsed.month == now.month &&
        parsed.day == now.day;

    if (isToday) return timePart;

    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${months[parsed.month - 1]} ${parsed.day} • $timePart';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        titleSpacing: 0,
        backgroundColor: Colors.white,
        elevation: 0.5,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
          onPressed: () => Navigator.maybePop(context),
        ),
        title: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [AppColors.primaryBlue, Color(0xFF7C3AED)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.auto_awesome_rounded,
                color: Colors.white,
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    kAiAssistantName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  Text(
                    _isViewingPastDate && _selectedDateStr != null
                        ? 'Past Chat: $_selectedDateStr'
                        : (_isNewChatView
                              ? 'New Chat • Fresh Today'
                              : 'Today • Simple Health Assistant'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          PopupMenuButton<String>(
            key: const Key('ai_appbar_menu_btn'),
            tooltip: 'Chat Options',
            icon: const Icon(
              Icons.more_vert_rounded,
              color: AppColors.textPrimary,
            ),
            onSelected: (value) {
              if (value == 'new_chat') {
                setState(() {
                  _logs.clear();
                  _selectedDate = null;
                  _stagedAttachment = null;
                  _isNewChatView = true;
                });
              } else if (value == 'chat_history') {
                _openChatHistoryMenu();
              } else if (value == 'delete_chat') {
                _confirmAndDeleteChat();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem<String>(
                key: Key('menu_new_chat'),
                value: 'new_chat',
                child: Row(
                  children: [
                    Icon(
                      Icons.add_comment_outlined,
                      size: 18,
                      color: AppColors.primaryBlue,
                    ),
                    SizedBox(width: 10),
                    Text('New Chat'),
                  ],
                ),
              ),
              const PopupMenuItem<String>(
                key: Key('menu_chat_history'),
                value: 'chat_history',
                child: Row(
                  children: [
                    Icon(
                      Icons.history_rounded,
                      size: 18,
                      color: AppColors.textPrimary,
                    ),
                    SizedBox(width: 10),
                    Text('Chat History'),
                  ],
                ),
              ),
              PopupMenuItem<String>(
                key: const Key('menu_delete_chat'),
                value: 'delete_chat',
                enabled: _logs.isNotEmpty,
                child: Row(
                  children: [
                    Icon(
                      Icons.delete_outline_rounded,
                      size: 18,
                      color: _logs.isEmpty ? AppColors.muted : AppColors.error,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'Delete Chat',
                      style: TextStyle(
                        color: _logs.isEmpty
                            ? AppColors.muted
                            : AppColors.error,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          CareFlowLanguageAndDetailBar(
            language: _language,
            detailLevel: _detailLevel,
            onLanguageChanged: (code) async {
              setState(() => _language = code);
              await CareFlowAiPreferences.saveLanguage(code);
            },
            onDetailLevelChanged: (level) async {
              setState(() => _detailLevel = level);
              await CareFlowAiPreferences.saveDetailLevel(level);
            },
          ),
          if (_isViewingPastDate && _selectedDate != null)
            _buildDateFilterBanner(),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _logs.isEmpty
                ? _buildEmptyState()
                : _buildChatList(),
          ),
          _buildInputBar(),
          _buildDisclaimer(),
        ],
      ),
    );
  }

  Widget _buildDateFilterBanner() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: AppColors.lightBlue.withValues(alpha: 0.55),
      child: Row(
        children: [
          const Icon(
            Icons.filter_alt_outlined,
            size: 18,
            color: AppColors.primaryBlue,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Showing chat for $_selectedDateStr',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.primaryBlue,
              ),
            ),
          ),
          TextButton(
            onPressed: _clearDateFilter,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: const Size(48, 28),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text(
              'Back to Today',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    final greeting = AiDailyLogRepository.istGreetingForNow();
    final namePart =
        (_patientFirstName != null && _patientFirstName!.isNotEmpty)
            ? ', $_patientFirstName'
            : '';

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    AppColors.primaryBlue.withValues(alpha: 0.14),
                    const Color(0xFF7C3AED).withValues(alpha: 0.14),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.auto_awesome_rounded,
                size: 36,
                color: AppColors.primaryBlue,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              _isViewingPastDate && _selectedDateStr != null
                  ? 'No Chat on $_selectedDateStr'
                  : '$greeting$namePart!',
              key: const Key('ai_daily_welcome_greeting'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _isViewingPastDate && _selectedDateStr != null
                  ? 'No messages were saved on $_selectedDateStr.'
                  : 'Today is a fresh start. Tap a quick option below or ask me anything in simple words.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13.5,
                color: AppColors.textSecondary,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 22),
            if (!_isViewingPastDate) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  _buildQuickChip(
                    Icons.medication_rounded,
                    "Today's medicines",
                    () => _sendMessage("Today's medicines"),
                  ),
                  _buildQuickChip(
                    Icons.description_outlined,
                    'Explain my latest report',
                    () => _sendMessage('Explain my latest report'),
                  ),
                  _buildQuickChip(
                    Icons.access_time_rounded,
                    'What time is it?',
                    () => _sendMessage('What time is it?'),
                  ),
                  _buildQuickChip(
                    Icons.local_hospital_outlined,
                    'Find a nearby clinic',
                    () => _openNearestClinicsSheet(clinicQuery: 'search'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
            ],
            OutlinedButton.icon(
              key: const Key('ai_open_past_chats_btn'),
              onPressed: _openChatHistoryMenu,
              icon: const Icon(Icons.history_rounded, size: 18),
              label: const Text('Past Chats / History'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickChip(IconData icon, String label, VoidCallback onTap) {
    return ActionChip(
      avatar: Icon(icon, size: 16, color: AppColors.primaryBlue),
      label: Text(
        label,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: AppColors.textPrimary,
        ),
      ),
      backgroundColor: Colors.white,
      side: BorderSide(color: AppColors.primaryBlue.withValues(alpha: 0.2)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      onPressed: onTap,
    );
  }

  Widget _buildChatList() {
    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      itemCount: _logs.length,
      itemBuilder: (context, index) {
        final log = _logs[index];
        final rawMessage = log['raw_message']?.toString().trim() ?? '';
        final aiReply = log['ai_reply']?.toString();
        final isEdited = log['is_edited'] == true;
        final structuredTags = log['structured_tags'] is Map
            ? Map<String, dynamic>.from(log['structured_tags'] as Map)
            : null;
        final persistence = log['persistence'] is Map
            ? Map<String, dynamic>.from(log['persistence'] as Map)
            : null;
        final recDoctors = log['recommended_doctors'] is List
            ? (log['recommended_doctors'] as List)
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList()
            : <Map<String, dynamic>>[];
        final medInfo = log['medicine_info'] is List
            ? (log['medicine_info'] as List)
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList()
            : <Map<String, dynamic>>[];
        final careDiagram = log['care_diagram'] is Map
            ? Map<String, dynamic>.from(log['care_diagram'] as Map)
            : (structuredTags?['care_diagram'] is Map
                  ? Map<String, dynamic>.from(
                      structuredTags!['care_diagram'] as Map,
                    )
                  : null);
        final generatedImageUrl =
            (log['generated_image_url'] ??
                    structuredTags?['generated_image_url'])
                ?.toString();
        final emergencyInfo = log['emergency_info'] is Map
            ? Map<String, dynamic>.from(log['emergency_info'] as Map)
            : (structuredTags?['emergency_info'] is Map
                  ? Map<String, dynamic>.from(
                      structuredTags!['emergency_info'] as Map,
                    )
                  : null);
        final rawNearbyHospitals =
            log['nearby_hospitals'] ?? structuredTags?['nearby_hospitals'];
        final nearbyHospitals = rawNearbyHospitals is List
            ? rawNearbyHospitals
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList()
            : <Map<String, dynamic>>[];
        final isEmergency =
            log['is_emergency'] == true ||
            structuredTags?['is_emergency'] == true ||
            CareFlowAiEmergencyHelper.isEmergencyText(rawMessage);
        final emergencySteps =
            emergencyInfo?['first_aid_steps'] is List &&
                (emergencyInfo!['first_aid_steps'] as List).isNotEmpty
            ? (emergencyInfo['first_aid_steps'] as List)
                  .map((e) => e.toString())
                  .toList()
            : (isEmergency
                  ? CareFlowAiEmergencyHelper.firstAidStepsForEmergency(
                      rawMessage,
                    )
                  : const <String>[]);
        final localImageBytes = log['local_image_bytes'] is Uint8List
            ? log['local_image_bytes'] as Uint8List
            : null;
        final uploadImageUrl =
            (log['image_url'] ??
                    structuredTags?['image_url'] ??
                    structuredTags?['file_url'] ??
                    '')
                .toString()
                .trim();
        final uploadMimeType =
            (log['mime_type'] ?? structuredTags?['mime_type'] ?? '')
                .toString()
                .trim()
                .toLowerCase();
        final uploadFileName =
            (log['file_name'] ??
                    structuredTags?['file_name'] ??
                    'Uploaded Report')
                .toString();
        final isImageAttachment =
            localImageBytes != null ||
            (uploadImageUrl.isNotEmpty &&
                (uploadMimeType.isEmpty ||
                    uploadMimeType.startsWith('image/')));
        final isRetryableReport =
            log['retryable'] == true ||
            structuredTags?['retryable'] == true ||
            persistence?['retryable'] == true ||
            persistence?['ai_fallback'] == true;
        final isThirdPerson = _isThirdPersonMessage(
          rawMessage: rawMessage,
          explicitPersonScope: log['person_scope']?.toString(),
          structuredTags: structuredTags,
        );
        final timeLabel = _formatTimestamp(log['created_at']);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (rawMessage.isNotEmpty || isImageAttachment)
              Align(
                alignment: Alignment.centerRight,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Container(
                      margin: const EdgeInsets.only(top: 8, left: 48),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primaryBlue,
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(18),
                          topRight: Radius.circular(18),
                          bottomLeft: Radius.circular(18),
                          bottomRight: Radius.circular(4),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.primaryBlue.withValues(
                              alpha: 0.14,
                            ),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          if (isImageAttachment) ...[
                            GestureDetector(
                              key: Key('user_uploaded_image_$index'),
                              onTap: () => _showFullScreenImage(
                                bytes: localImageBytes,
                                imageUrl: uploadImageUrl,
                                title: uploadFileName,
                              ),
                              child: Stack(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 220,
                                        maxHeight: 165,
                                      ),
                                      child: localImageBytes != null
                                          ? Image.memory(
                                              localImageBytes,
                                              width: 220,
                                              height: 155,
                                              fit: BoxFit.cover,
                                              errorBuilder: (_, _, _) =>
                                                  Container(
                                                    width: 200,
                                                    height: 100,
                                                    color: Colors.white
                                                        .withValues(
                                                          alpha: 0.14,
                                                        ),
                                                    alignment: Alignment.center,
                                                    child: const Icon(
                                                      Icons.image_outlined,
                                                      color: Colors.white,
                                                      size: 32,
                                                    ),
                                                  ),
                                            )
                                          : Image.network(
                                              uploadImageUrl,
                                              width: 220,
                                              height: 155,
                                              fit: BoxFit.cover,
                                              loadingBuilder: (ctx, child, prog) {
                                                if (prog == null) return child;
                                                return Container(
                                                  width: 220,
                                                  height: 155,
                                                  color: Colors.white
                                                      .withValues(alpha: 0.14),
                                                  alignment: Alignment.center,
                                                  child:
                                                      const CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                        color: Colors.white,
                                                      ),
                                                );
                                              },
                                              errorBuilder: (_, _, _) =>
                                                  Container(
                                                    width: 200,
                                                    height: 90,
                                                    padding:
                                                        const EdgeInsets.all(
                                                          10,
                                                        ),
                                                    color: Colors.white
                                                        .withValues(
                                                          alpha: 0.14,
                                                        ),
                                                    alignment: Alignment.center,
                                                    child: const Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Icon(
                                                          Icons.image_outlined,
                                                          color: Colors.white,
                                                          size: 20,
                                                        ),
                                                        SizedBox(width: 6),
                                                        Flexible(
                                                          child: Text(
                                                            'Uploaded Report Image',
                                                            style: TextStyle(
                                                              color:
                                                                  Colors.white,
                                                              fontSize: 12,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w600,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                            ),
                                    ),
                                  ),
                                  Positioned(
                                    right: 6,
                                    bottom: 6,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withValues(
                                          alpha: 0.6,
                                        ),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.zoom_in_rounded,
                                            size: 13,
                                            color: Colors.white,
                                          ),
                                          SizedBox(width: 3),
                                          Text(
                                            'Tap to zoom',
                                            style: TextStyle(
                                              color: Colors.white,
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (rawMessage.isNotEmpty)
                              const SizedBox(height: 8),
                          ],
                          if (rawMessage.isNotEmpty)
                            Text(
                              rawMessage,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                height: 1.4,
                              ),
                            ),
                          if (isEdited)
                            const Padding(
                              padding: EdgeInsets.only(top: 3),
                              child: Text(
                                '(edited)',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 10,
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(
                        top: 3,
                        right: 4,
                        bottom: 4,
                      ),
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        children: [
                          if (timeLabel.isNotEmpty)
                            Text(
                              timeLabel,
                              style: const TextStyle(
                                fontSize: 10,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          InkWell(
                            key: Key('edit_msg_$index'),
                            onTap: _sending
                                ? null
                                : () => _editUserMessage(index, log),
                            child: const Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 2,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.edit_outlined,
                                    size: 13,
                                    color: AppColors.primaryBlue,
                                  ),
                                  SizedBox(width: 2),
                                  Text(
                                    'Edit',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.primaryBlue,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          InkWell(
                            key: Key('delete_user_msg_$index'),
                            onTap: () => _deleteSingleMessage(
                              index,
                              log,
                              target: 'user',
                            ),
                            child: const Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 2,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.delete_outline_rounded,
                                    size: 13,
                                    color: AppColors.error,
                                  ),
                                  SizedBox(width: 2),
                                  Text(
                                    'Delete',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.error,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            if (aiReply != null)
              Align(
                alignment: Alignment.centerLeft,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      margin: const EdgeInsets.only(top: 4, right: 24),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(4),
                          topRight: Radius.circular(18),
                          bottomLeft: Radius.circular(18),
                          bottomRight: Radius.circular(18),
                        ),
                        border: Border.all(
                          color: AppColors.border.withValues(alpha: 0.75),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.03),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.auto_awesome_rounded,
                                size: 15,
                                color: Color(0xFF7C3AED),
                              ),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text(
                                  kAiAssistantName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF7C3AED),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              CareFlowListenButton(
                                utteranceId: 'chat_ai_${log['id'] ?? index}',
                                text: aiReply,
                                languageCode: _language,
                              ),
                              const SizedBox(width: 4),
                              Tooltip(
                                message: 'Delete message',
                                child: InkWell(
                                  key: Key('delete_ai_msg_$index'),
                                  onTap: () => _deleteSingleMessage(
                                    index,
                                    log,
                                    target: 'ai',
                                  ),
                                  child: const Padding(
                                    padding: EdgeInsets.all(2),
                                    child: Icon(
                                      Icons.delete_outline_rounded,
                                      size: 16,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          if (isEmergency) ...[
                            CareFlowEmergencyActionCard(
                              firstAidSteps: emergencySteps,
                              nearestHospitals: nearbyHospitals,
                              caretakerNotified:
                                  emergencyInfo?['caretaker_notified'] == true,
                              caretakerName: emergencyInfo?['caretaker_name']
                                  ?.toString(),
                              caretakerPhone: emergencyInfo?['caretaker_phone']
                                  ?.toString(),
                              launchUrlCallback: widget.launchUrlForTesting,
                            ),
                            const SizedBox(height: 10),
                          ],
                          CareFlowFormattedMessageBody(
                            text: aiReply,
                            onMedicineTap: (medName) =>
                                _openNearestClinicsSheet(medicineName: medName),
                            onClinicTap: (query) =>
                                _openNearestClinicsSheet(clinicQuery: query),
                          ),
                          if (!isEmergency && nearbyHospitals.isNotEmpty)
                            CareFlowNearestHospitalsCard(
                              hospitals: nearbyHospitals,
                              launchUrlCallback: widget.launchUrlForTesting,
                            ),
                          if (careDiagram != null ||
                              (generatedImageUrl != null &&
                                  generatedImageUrl.isNotEmpty))
                            CareFlowVisualDiagramCard(
                              diagram:
                                  careDiagram ??
                                  const {
                                    'title': 'CareFlow Educational Visual Aid',
                                    'subtitle': 'Visual wellness overview',
                                    'steps': [],
                                  },
                              imageUrl: generatedImageUrl,
                            ),
                          if (log['early_risk_alert'] is Map) ...[
                            const SizedBox(height: 10),
                            EarlyRiskRadarCard(
                              alerts: [
                                Map<String, dynamic>.from(
                                  log['early_risk_alert'] as Map,
                                ),
                              ],
                              onBookSpecialist: () =>
                                  Navigator.pushNamed(context, '/patient/doctors/search'),
                            ),
                          ],
                          if (structuredTags != null)
                            _buildReportExtractionCard(structuredTags),
                          if (isRetryableReport) ...[
                            const SizedBox(height: 10),
                            FilledButton.icon(
                              key: Key('retry_reading_report_btn_$index'),
                              onPressed: _sending
                                  ? null
                                  : () => _retryReadingReport(index, log),
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFF4F46E5),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                              ),
                              icon: const Icon(Icons.refresh_rounded, size: 17),
                              label: const Text(
                                'Retry Reading Report',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                          if (persistence != null || log['is_error'] == true)
                            _buildPersistenceBadge(
                              persistence ??
                                  const <String, dynamic>{
                                    'db_saved': false,
                                    'chat_saved': false,
                                  },
                              suppressHealthTimelineBadge: isThirdPerson,
                              retryButtonKey: Key(
                                'retry_failed_msg_btn_$index',
                              ),
                              onRetry: (!_sending && rawMessage.isNotEmpty)
                                  ? () => _retryFailedMessage(index, log)
                                  : null,
                            ),
                        ],
                      ),
                    ),
                    if (medInfo.isNotEmpty) _buildMedicineCards(medInfo),
                    if (recDoctors.isNotEmpty)
                      _buildRecommendedDoctorCards(recDoctors),
                    if (timeLabel.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(
                          top: 4,
                          left: 4,
                          bottom: 8,
                        ),
                        child: Text(
                          timeLabel,
                          style: const TextStyle(
                            fontSize: 10,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      )
                    else
                      const SizedBox(height: 8),
                  ],
                ),
              )
            else if (log['is_optimistic'] == true && _sending)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 10),
                  child: _ThinkingIndicator(stageText: _uploadStage),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildReportExtractionCard(Map<String, dynamic> tags) {
    final docMeta = tags['document_meta'] is Map
        ? Map<String, dynamic>.from(tags['document_meta'] as Map)
        : <String, dynamic>{};
    final metrics = tags['extracted_metrics'] is List
        ? (tags['extracted_metrics'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
        : <Map<String, dynamic>>[];
    final medicines = tags['medicines'] is List
        ? (tags['medicines'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
        : <Map<String, dynamic>>[];
    final billItems = tags['bill_items'] is List
        ? (tags['bill_items'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
        : <Map<String, dynamic>>[];
    final totalAmount = (tags['total_amount'] ?? docMeta['total_amount'] ?? '')
        .toString()
        .trim();
    final labName = (tags['lab_name'] ?? docMeta['lab_name'] ?? '')
        .toString()
        .trim();

    if (metrics.isEmpty &&
        medicines.isEmpty &&
        billItems.isEmpty &&
        totalAmount.isEmpty &&
        labName.isEmpty) {
      return const SizedBox.shrink();
    }

    return _ReportExtractionAccordionCard(
      tags: tags,
      docMeta: docMeta,
      labName: labName,
      metrics: metrics,
      medicines: medicines,
      billItems: billItems,
      totalAmount: totalAmount,
      onMedicineTap: (med) => showAddMedicineDraftReminderSheet(
        context,
        medicineDraft: med,
      ),
      onViewFullSummary: () {
        Navigator.pushNamed(
          context,
          '/patient/reports/summary',
          arguments: {'report': tags},
        );
      },
    );
  }

  List<String> _cleanList(dynamic raw) {
    if (raw is! List) return [];
    return raw
        .map((e) => e?.toString().trim() ?? '')
        .where((s) => s.isNotEmpty)
        .toList();
  }

  Widget _buildPersistenceBadge(
    Map<String, dynamic> persistence, {
    bool suppressHealthTimelineBadge = false,
    Key? retryButtonKey,
    VoidCallback? onRetry,
  }) {
    final dbSaved = persistence['db_saved'] == true;

    if (!dbSaved) {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xFFFEF2F2),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppColors.error.withValues(alpha: 0.3)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 14, color: AppColors.error),
              const SizedBox(width: 6),
              const Text(
                'Save Failed',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppColors.error,
                ),
              ),
              if (onRetry != null) ...[
                const SizedBox(width: 8),
                InkWell(
                  key: retryButtonKey,
                  onTap: onRetry,
                  child: const Text(
                    'Retry',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: AppColors.primaryBlue,
                      decoration: TextDecoration.underline,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return const SizedBox.shrink();
  }

  Widget _buildMedicineCards(List<Map<String, dynamic>> meds) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, right: 24),
      child: Column(
        children: meds.map((m) {
          final medName = (m['name'] ?? 'Verified Medicine').toString();
          final uses = _cleanList(m['common_uses']).take(3).join(', ');
          final sides = _cleanList(m['side_effects']).take(3).join(', ');
          return InkWell(
            onTap: () => _openNearestClinicsSheet(medicineName: medName),
            borderRadius: BorderRadius.circular(14),
            child: Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF0FDF4),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFBBF7D0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.medication_rounded,
                        size: 16,
                        color: Color(0xFF15803D),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          medName,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                            decoration: TextDecoration.underline,
                            color: Color(0xFF065F46),
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'Nearest Clinics →',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF15803D),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${m['generic_name'] ?? ''} • ${m['strength'] ?? ''} • ${m['dosage_form'] ?? ''}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  if (uses.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text('Uses: $uses', style: const TextStyle(fontSize: 11.5)),
                  ],
                  if (sides.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      'Side effects: $sides',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildRecommendedDoctorCards(List<Map<String, dynamic>> docs) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, right: 24),
      child: Column(
        children: docs.map((d) {
          final dist = d['distance_km'];
          final rating = (d['rating'] as num?)?.toDouble() ?? 0.0;
          final fee = d['approved_fee'];
          return Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: AppColors.primaryBlue.withValues(alpha: 0.25),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.local_hospital_outlined,
                      size: 17,
                      color: AppColors.primaryBlue,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${d['doctor_name'] ?? 'Doctor'}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                    if (rating > 0)
                      Text(
                        '★ ${rating.toStringAsFixed(1)}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFD97706),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  '${d['specialization'] ?? ''} • ${d['clinic_name'] ?? ''}'
                  '${d['clinic_city'] != null && d['clinic_city'].toString().isNotEmpty ? ', ${d['clinic_city']}' : ''}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (dist != null)
                      Text(
                        '$dist km away',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    if (fee != null)
                      Text(
                        'Fee: ₹$fee',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primaryBlue,
                        ),
                      ),
                    if ((d['clinic_phone'] ?? '').toString().trim().isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: () => CareFlowAiEmergencyHelper.launchTel(
                          d['clinic_phone'].toString(),
                          context: context,
                          launchUrlCallback: widget.launchUrlForTesting,
                        ),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          minimumSize: Size.zero,
                        ),
                        icon: const Icon(Icons.call_rounded, size: 14),
                        label: Text(
                          'Call ${d['clinic_phone']}',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                      ),
                    FilledButton(
                      onPressed: () {
                        Navigator.pushNamed(
                          context,
                          '/patient/appointments/book',
                          arguments: {
                            'doctorId': d['doctor_id'],
                            'doctor_id': d['doctor_id'],
                            'doctorName': d['doctor_name'],
                            'clinicId': d['clinic_id'],
                            'clinic_id': d['clinic_id'],
                            'clinic_name': d['clinic_name'],
                            'approved_fee': d['approved_fee'],
                            'consultation_fee': d['approved_fee'],
                          },
                        );
                      },
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        minimumSize: Size.zero,
                      ),
                      child: const Text(
                        'Book Clinic Visit',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  Future<void> _openChatHistoryMenu() async {
    final user = _currentUser();
    var pastDates = <Map<String, dynamic>>[];
    var sheetLoading = user != null;
    var loadStarted = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          if (sheetLoading && !loadStarted && user != null) {
            loadStarted = true;
            Future<List<Map<String, dynamic>>> loadDates() async {
              if (!OfflineSyncService.instance.isOnline.value) {
                try {
                  final db = await CareFlowLocalDb.getInstance();
                  return await db.getAiPastChatDates(user.id);
                } catch (_) {
                  return const [];
                }
              }
              final remote = await _service.listPastChatDates(patientId: user.id);
              if (remote.isNotEmpty) return remote;
              try {
                final db = await CareFlowLocalDb.getInstance();
                return await db.getAiPastChatDates(user.id);
              } catch (_) {
                return const [];
              }
            }

            loadDates().then((list) {
              if (ctx.mounted) {
                setSheetState(() {
                  pastDates = list;
                  sheetLoading = false;
                });
              }
            });
          }

          return SafeArea(
            key: const Key('ai_past_chats_sheet'),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColors.border,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Past Chats / History',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _selectDate();
                        },
                        icon: const Icon(Icons.calendar_today_rounded, size: 16),
                        label: const Text('Pick Date'),
                      ),
                    ],
                  ),
                  if (_isViewingPastDate)
                    ListTile(
                      leading: const Icon(
                        Icons.today_rounded,
                        color: AppColors.primaryBlue,
                      ),
                      title: const Text(
                        "Back to Today's Fresh Chat",
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        _backToToday();
                      },
                    ),
                  if (sheetLoading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 20),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (pastDates.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        'No past conversations saved yet.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.textSecondary),
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 300),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: pastDates.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, idx) {
                          final item = pastDates[idx];
                          final dStr = item['date'].toString();
                          final count = item['count'] ?? 1;
                          final preview = item['preview'].toString();
                          final isToday = dStr == _todayIstStr;
                          return ListTile(
                            key: Key('past_chat_date_$dStr'),
                            leading: Icon(
                              isToday
                                  ? Icons.today_rounded
                                  : Icons.chat_bubble_outline_rounded,
                              color: isToday
                                  ? AppColors.primaryBlue
                                  : AppColors.textSecondary,
                            ),
                            title: Text(
                              isToday ? 'Today ($dStr)' : dStr,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                            subtitle: Text(
                              preview.isNotEmpty
                                  ? '$count message${count == 1 ? '' : 's'} • $preview'
                                  : '$count message${count == 1 ? '' : 's'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12),
                            ),
                            onTap: () {
                              Navigator.pop(ctx);
                              final parsed = DateTime.tryParse(dStr);
                              if (parsed != null) {
                                setState(() {
                                  _selectedDate = parsed;
                                  _isViewingPastDate = dStr != _todayIstStr;
                                  _isNewChatView = false;
                                });
                                _fetchLogs();
                              }
                            },
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildInputBar() {
    final canSend = !_sending && (_hasTypedText || _stagedAttachment != null);
    final staged = _stagedAttachment;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      color: const Color(0xFFF8FAFC),
      child: Container(
        key: const Key('ai_command_bar'),
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(
            color: _listening
                ? AppColors.error.withValues(alpha: 0.45)
                : AppColors.border.withValues(alpha: 0.9),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_listening)
              Container(
                key: const Key('voice_listening_indicator'),
                margin: const EdgeInsets.fromLTRB(8, 2, 8, 6),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.error.withValues(alpha: 0.3),
                  ),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.graphic_eq_rounded,
                      size: 15,
                      color: AppColors.error,
                    ),
                    SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'Listening... Speak now (tap mic to stop)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.error,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (staged != null)
              Container(
                key: const Key('attached_image_preview_chip'),
                margin: const EdgeInsets.fromLTRB(6, 2, 6, 8),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: AppColors.primaryBlue.withValues(alpha: 0.25),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: staged.isImage
                          ? Image.memory(
                              staged.bytes,
                              width: 34,
                              height: 34,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Container(
                                width: 34,
                                height: 34,
                                color: const Color(0xFFE0E7FF),
                                child: const Icon(
                                  Icons.image_outlined,
                                  size: 18,
                                  color: AppColors.primaryBlue,
                                ),
                              ),
                            )
                          : Container(
                              width: 34,
                              height: 34,
                              color: const Color(0xFFECFDF5),
                              child: const Icon(
                                Icons.picture_as_pdf_rounded,
                                size: 18,
                                color: Color(0xFF047857),
                              ),
                            ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            staged.fileName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const Text(
                            'Ready to analyze & save',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: Color(0xFF15803D),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    InkWell(
                      key: const Key('remove_staged_attachment_btn'),
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => setState(() => _stagedAttachment = null),
                      child: const Padding(
                        padding: EdgeInsets.all(4),
                        child: Icon(
                          Icons.close_rounded,
                          size: 16,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Material(
                  color: const Color(0xFFF1F5F9),
                  shape: const CircleBorder(),
                  child: IconButton(
                    key: const Key('ai_chat_plus_btn'),
                    constraints: const BoxConstraints.tightFor(
                      width: 38,
                      height: 38,
                    ),
                    padding: EdgeInsets.zero,
                    icon: const Icon(
                      Icons.add_rounded,
                      color: Color(0xFF0F172A),
                      size: 22,
                    ),
                    tooltip: 'Attach medical image or report',
                    onPressed: _sending ? null : _openAttachmentSheet,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const Key('ai_chat_input_field'),
                    controller: _controller,
                    focusNode: _inputFocusNode,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _handleSendOrAnalyze(),
                    minLines: 1,
                    maxLines: 5,
                    style: const TextStyle(
                      fontSize: 14,
                      color: AppColors.textPrimary,
                    ),
                    decoration: const InputDecoration(
                      hintText: 'Ask CareFlow AI...',
                      hintStyle: TextStyle(
                        fontSize: 14,
                        color: AppColors.textSecondary,
                      ),
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 9,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Material(
                  color: _listening
                      ? AppColors.error.withValues(alpha: 0.14)
                      : Colors.transparent,
                  shape: const CircleBorder(),
                  child: IconButton(
                    key: const Key('ai_chat_voice_btn'),
                    constraints: const BoxConstraints.tightFor(
                      width: 38,
                      height: 38,
                    ),
                    padding: EdgeInsets.zero,
                    icon: Icon(
                      _listening ? Icons.mic_rounded : Icons.mic_none_rounded,
                      color: _listening
                          ? AppColors.error
                          : AppColors.textSecondary,
                      size: 21,
                    ),
                    tooltip: _listening ? 'Stop voice input' : 'Voice input',
                    onPressed: _sending ? null : _toggleVoiceInput,
                  ),
                ),
                const SizedBox(width: 4),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    gradient: canSend
                        ? const LinearGradient(
                            colors: [AppColors.primaryBlue, Color(0xFF7C3AED)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          )
                        : null,
                    color: canSend ? null : const Color(0xFFE2E8F0),
                    shape: BoxShape.circle,
                  ),
                  child: IconButton(
                    key: const Key('ai_chat_send_btn'),
                    padding: EdgeInsets.zero,
                    icon: _sending
                        ? const SizedBox(
                            width: 17,
                            height: 17,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Icon(
                            Icons.arrow_upward_rounded,
                            color: canSend
                                ? Colors.white
                                : AppColors.textSecondary,
                            size: 20,
                          ),
                    onPressed: canSend ? _handleSendOrAnalyze : null,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDisclaimer() {
    return SafeArea(
      top: false,
      child: Container(
        key: const Key('careflow_ai_disclaimer'),
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        color: const Color(0xFFF8FAFC),
        child: const Text(
          'CareFlow AI can make mistakes. Check important health info with a doctor.',
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11, color: AppColors.muted),
        ),
      ),
    );
  }
}

class _EditMessageDialog extends StatefulWidget {
  const _EditMessageDialog({required this.initialText});

  final String initialText;

  @override
  State<_EditMessageDialog> createState() => _EditMessageDialogState();
}

class _EditMessageDialogState extends State<_EditMessageDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.initialText,
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Edit Message'),
      content: TextField(
        key: const Key('edit_message_field'),
        controller: _ctrl,
        maxLines: 4,
        minLines: 2,
        autofocus: true,
        decoration: const InputDecoration(
          border: OutlineInputBorder(),
          hintText: 'Update your health question or update...',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('save_edited_message_btn'),
          onPressed: () => Navigator.pop(context, _ctrl.text.trim()),
          child: const Text('Save & Regenerate'),
        ),
      ],
    );
  }
}

class _ThinkingIndicator extends StatefulWidget {
  const _ThinkingIndicator({this.stageText});

  final String? stageText;

  @override
  State<_ThinkingIndicator> createState() => _ThinkingIndicatorState();
}

class _ThinkingIndicatorState extends State<_ThinkingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(4),
          topRight: Radius.circular(18),
          bottomLeft: Radius.circular(18),
          bottomRight: Radius.circular(18),
        ),
        border: Border.all(color: AppColors.border.withValues(alpha: 0.75)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Transform.scale(
                scale: 0.9 + 0.15 * (0.5 - (_controller.value - 0.5).abs()),
                child: const Icon(
                  Icons.auto_awesome_rounded,
                  size: 16,
                  color: Color(0xFF7C3AED),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  widget.stageText ?? 'Checking…',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              for (int i = 0; i < 3; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1.5),
                  child: Opacity(
                    opacity: (((_controller.value * 3 - i) % 3) < 1.2)
                        ? 1.0
                        : 0.28,
                    child: Container(
                      width: 5,
                      height: 5,
                      decoration: const BoxDecoration(
                        color: Color(0xFF7C3AED),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _ReportExtractionAccordionCard extends StatefulWidget {
  const _ReportExtractionAccordionCard({
    required this.tags,
    required this.docMeta,
    required this.labName,
    required this.metrics,
    required this.medicines,
    required this.billItems,
    required this.totalAmount,
    required this.onMedicineTap,
    required this.onViewFullSummary,
  });

  final Map<String, dynamic> tags;
  final Map<String, dynamic> docMeta;
  final String labName;
  final List<Map<String, dynamic>> metrics;
  final List<Map<String, dynamic>> medicines;
  final List<Map<String, dynamic>> billItems;
  final String totalAmount;
  final void Function(Map<String, dynamic> medicineDraft) onMedicineTap;
  final VoidCallback onViewFullSummary;

  @override
  State<_ReportExtractionAccordionCard> createState() =>
      _ReportExtractionAccordionCardState();
}

class _ReportExtractionAccordionCardState
    extends State<_ReportExtractionAccordionCard> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    // Auto-expand when abnormal (HIGH/LOW) values exist so users spot them immediately.
    _expanded = widget.metrics.any((m) {
      final st = (m['status'] ?? m['flag'] ?? '').toString().trim().toLowerCase();
      return st == 'high' || st == 'low';
    });
  }

  @override
  Widget build(BuildContext context) {
    final docMeta = widget.docMeta;
    final metrics = widget.metrics;
    final medicines = widget.medicines;
    final billItems = widget.billItems;
    final totalAmount = widget.totalAmount;
    final labName = widget.labName;

    final abnormalCount = metrics.where((m) {
      final st = (m['status'] ?? m['flag'] ?? '')
          .toString()
          .trim()
          .toLowerCase();
      return st == 'high' || st == 'low';
    }).length;
    final overallStatus = (widget.tags['overall_status'] ??
            (abnormalCount >= 3
                ? 'red'
                : abnormalCount >= 1
                    ? 'amber'
                    : 'green'))
        .toString()
        .toLowerCase();
    final isDraft = (widget.tags['review_status'] ?? '').toString().toLowerCase() == 'draft';
    final statusColor = overallStatus == 'red'
        ? const Color(0xFFB91C1C)
        : overallStatus == 'amber'
            ? const Color(0xFFB45309)
            : const Color(0xFF047857);
    final statusBg = overallStatus == 'red'
        ? const Color(0xFFFEE2E2)
        : overallStatus == 'amber'
            ? const Color(0xFFFFFBEB)
            : const Color(0xFFECFDF5);
    final statusLabel = overallStatus == 'red'
        ? 'See Doctor'
        : overallStatus == 'amber'
            ? 'Watch'
            : 'Normal';

    final metaDetails = <String>[
      if (labName.isNotEmpty) labName,
      if ((docMeta['report_date'] ?? '').toString().trim().isNotEmpty)
        'Date: ${docMeta['report_date']}',
      if ((docMeta['lab_number'] ?? '').toString().trim().isNotEmpty)
        'No: ${docMeta['lab_number']}',
      if ((docMeta['bill_no'] ?? '').toString().trim().isNotEmpty)
        'Bill No: ${docMeta['bill_no']}',
      if ((docMeta['patient_name'] ?? '').toString().trim().isNotEmpty)
        'Patient: ${docMeta['patient_name']}',
      if ((docMeta['referred_by'] ?? '').toString().trim().isNotEmpty)
        'Ref By: ${docMeta['referred_by']}',
    ];

    final showMetaDirectly = metrics.isEmpty && metaDetails.isNotEmpty;

    return Container(
      key: const Key('report_structured_card'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (metrics.isNotEmpty) ...[
            InkWell(
              key: const Key('toggle_full_report_details_btn'),
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.assignment_outlined,
                          size: 16,
                          color: AppColors.primaryBlue,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'View Full Lab Report Details (${metrics.length} ${metrics.length == 1 ? 'test' : 'tests'})',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          _expanded
                              ? Icons.keyboard_arrow_up_rounded
                              : Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: AppColors.textSecondary,
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (isDraft)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFFBEB),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: const Color(0xFFFCD34D),
                              ),
                            ),
                            child: const Text(
                              'Draft',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF92400E),
                              ),
                            ),
                          ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: statusBg,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            statusLabel,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: statusColor,
                            ),
                          ),
                        ),
                        if (abnormalCount > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEE2E2),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '$abnormalCount Flagged',
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFFB91C1C),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (_expanded) ...[
              const Divider(height: 12),
              if (metaDetails.isNotEmpty) ...[
                const Text(
                  'Document & Clinic Details',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  metaDetails.join(' • '),
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              const Text(
                'Extracted Lab Values & Normal Ranges',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 6),
              for (final m in metrics) _buildMetricRow(m),
            ],
          ] else if (showMetaDirectly) ...[
            const Text(
              'Document & Clinic Details',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 3),
            Text(
              metaDetails.join(' • '),
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.textSecondary,
                height: 1.35,
              ),
            ),
          ],
          if (medicines.isNotEmpty) ...[
            if (metrics.isNotEmpty || showMetaDirectly)
              const SizedBox(height: 8),
            const Text(
              'Medicines Identified',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: medicines.map((m) {
                final medName = (m['name'] ?? 'Medicine').toString();
                final dose = (m['dosage'] ?? '').toString().trim();
                final timing = (m['timing'] ?? '').toString().trim();
                final duration = (m['duration'] ?? '').toString().trim();
                final details = [
                  dose,
                  timing,
                  duration,
                ].where((s) => s.isNotEmpty).join(' • ');
                return ActionChip(
                  avatar: const Icon(
                    Icons.alarm_add_rounded,
                    size: 14,
                    color: Color(0xFF047857),
                  ),
                  label: Text(
                    details.isNotEmpty
                        ? '$medName ($details) • Add Reminder'
                        : '$medName • Add Reminder',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF065F46),
                    ),
                  ),
                  backgroundColor: const Color(0xFFECFDF5),
                  side: const BorderSide(color: Color(0xFF6EE7B7)),
                  onPressed: () => widget.onMedicineTap(m),
                );
              }).toList(),
            ),
          ],
          if (billItems.isNotEmpty || totalAmount.isNotEmpty) ...[
            if (metrics.isNotEmpty || medicines.isNotEmpty || showMetaDirectly)
              const SizedBox(height: 8),
            const Text(
              'Bill & Receipt Charges',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 4),
            for (final item in billItems)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        (item['description'] ?? item['name'] ?? 'Charge')
                            .toString(),
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                    Text(
                      (item['amount'] ?? '').toString(),
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            if (totalAmount.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Total Paid',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    Text(
                      totalAmount,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: AppColors.primaryBlue,
                      ),
                    ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              key: const Key('view_full_report_summary_btn'),
              onPressed: widget.onViewFullSummary,
              icon: const Icon(Icons.open_in_new_rounded, size: 15),
              label: Text(
                isDraft ? 'Review & Confirm' : 'View Full Summary',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricRow(Map<String, dynamic> m) {
    final rawFlag = (m['status'] ?? m['flag'] ?? 'Normal').toString().trim();
    final lowerFlag = rawFlag.toLowerCase();
    final isHigh = lowerFlag == 'high';
    final isLow = lowerFlag == 'low';
    final valueColor = isHigh
        ? AppColors.error
        : isLow
            ? const Color(0xFFB45309)
            : const Color(0xFF15803D);
    final rangeText = (m['normal_range'] ?? m['reference_range'] ?? '')
        .toString()
        .trim();
    final meaning = (m['simple_meaning'] ?? '').toString().trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: Text(
                  (m['name'] ?? m['test_name'] ?? 'Test').toString(),
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                flex: 2,
                child: Text(
                  '${m['value'] ?? m['result'] ?? '-'} ${m['unit'] ?? ''} ($rawFlag)'
                      .trim(),
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: valueColor,
                  ),
                ),
              ),
              if (rangeText.isNotEmpty) ...[
                const SizedBox(width: 4),
                Expanded(
                  flex: 3,
                  child: Text(
                    'Ref: $rangeText',
                    style: const TextStyle(
                      fontSize: 10.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (meaning.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 1.5),
              child: Text(
                meaning,
                style: const TextStyle(
                  fontSize: 10.5,
                  color: Color(0xFF475569),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
