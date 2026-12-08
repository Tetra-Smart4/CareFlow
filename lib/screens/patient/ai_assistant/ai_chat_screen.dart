import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_colors.dart';
import '../../../services/ai_health_service.dart';
import '../../../services/report_analysis_service.dart';

class AiChatScreen extends StatefulWidget {
  const AiChatScreen({
    super.key,
    this.initialPrompt,
    this.openUploadOnStart = false,
    this.startVoiceOnStart = false,
  });

  final String? initialPrompt;
  final bool openUploadOnStart;
  final bool startVoiceOnStart;

  @override
  State<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends State<AiChatScreen> {
  final AiHealthService _service = AiHealthService();
  final ReportAnalysisService _reportService = ReportAnalysisService();
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _inputFocusNode = FocusNode();
  final SpeechToText _speech = SpeechToText();

  bool _loading = true;
  bool _sending = false;
  bool _listening = false;
  bool _argsHandled = false;
  DateTime? _selectedDate;
  List<Map<String, dynamic>> _logs = [];

  @override
  void initState() {
    super.initState();
    _fetchLogs();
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
      prompt ??= args['initial_prompt']?.toString() ?? args['prompt']?.toString();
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
    _speech.stop();
    _controller.dispose();
    _scrollController.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>?> _tryGetLocationContext() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return null;
      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return null;
      }
      final pos = await Geolocator.getLastKnownPosition() ??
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
    return _selectedDate!.toIso8601String().split('T')[0];
  }

  Future<void> _fetchLogs() async {
    setState(() => _loading = true);
    final user = Supabase.instance.client.auth.currentUser;
    if (user != null) {
      final data = await _service.loadLogs(
        patientId: user.id,
        logDate: _selectedDateStr,
      );
      if (mounted) {
        setState(() {
          _logs = data;
          _loading = false;
        });
        _scrollToBottom();
      }
    } else {
      if (mounted) setState(() => _loading = false);
    }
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
      setState(() => _selectedDate = picked);
      await _fetchLogs();
    }
  }

  void _clearDateFilter() {
    setState(() => _selectedDate = null);
    _fetchLogs();
  }

  void _prefillPrompt(String prefix) {
    _controller.text = prefix;
    _controller.selection = TextSelection.collapsed(offset: prefix.length);
    _inputFocusNode.requestFocus();
  }

  Future<void> _sendMessage([String? presetMessage]) async {
    final text = (presetMessage ?? _controller.text).trim();
    if (text.isEmpty || _sending) return;

    final history = <Map<String, String>>[];
    final recentTurns = _logs.length > 6 ? _logs.sublist(_logs.length - 6) : _logs;
    for (final entry in recentTurns) {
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

    _controller.clear();
    final nowIso = DateTime.now().toIso8601String();
    setState(() {
      _sending = true;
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

    final locationCtx = await _tryGetLocationContext();
    final result = await _service.sendMessage(
      message: text,
      targetDate: _selectedDateStr,
      history: history,
      location: locationCtx,
    );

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

    if (mounted) {
      setState(() {
        _sending = false;
        final lastIdx = _logs.indexWhere((l) => l['is_optimistic'] == true);
        if (lastIdx != -1) {
          _logs[lastIdx] = {
            'raw_message': text,
            'ai_reply': replyText,
            'intent': result['mode'] ?? result['intent'],
            'should_log_to_timeline':
                result['log_to_timeline'] ?? result['should_log_to_timeline'],
            'structured_tags': result['structured_tags'],
            'saved_memories': savedMemories,
            'persistence': persistence,
            'recommended_doctors': recDoctors,
            'medicine_info': medInfo,
            'log_date': result['log_date'],
            'created_at':
                result['saved_log']?['created_at'] ?? DateTime.now().toIso8601String(),
            'is_error': result['is_error'] == true ||
                persistence['db_saved'] == false,
          };
        }
      });
      _scrollToBottom();
    }
  }

  Future<void> _pickAndUploadReport() async {
    try {
      final PlatformFile? file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
      );

      if (file == null) return;

      final Uint8List bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not read selected file.')),
          );
        }
        return;
      }

      final user = Supabase.instance.client.auth.currentUser;
      if (user == null) return;

      final rawExt = file.extension?.toLowerCase() ??
          (file.name.contains('.') ? file.name.split('.').last.toLowerCase() : 'pdf');
      final mimeType = rawExt == 'pdf'
          ? 'application/pdf'
          : rawExt == 'png'
              ? 'image/png'
              : 'image/jpeg';

      setState(() {
        _sending = true;
        _logs.add({
          'raw_message': 'Uploaded medical report: ${file.name}',
          'ai_reply': null,
          'structured_tags': null,
          'saved_memories': const <Map<String, dynamic>>[],
          'created_at': DateTime.now().toIso8601String(),
          'is_optimistic': true,
        });
      });
      _scrollToBottom();

      final extraction = await _reportService.uploadAndAnalyze(
        patientId: user.id,
        fileName: file.name,
        bytes: bytes,
        mimeType: mimeType,
      );

      final persistence = extraction['persistence'] is Map
          ? Map<String, dynamic>.from(extraction['persistence'] as Map)
          : <String, dynamic>{};
      final isVerifiedSaved = persistence['storage_saved'] == true &&
          persistence['db_saved'] == true;

      if (!isVerifiedSaved) {
        throw Exception(
          persistence['error']?.toString() ??
              'Report upload could not be verified in Storage and Database.',
        );
      }

      final summary = (extraction['plain_summary'] ??
              'Your report "${file.name}" was analyzed.')
          .toString()
          .trim();
      final type = (extraction['report_type'] ?? 'Medical Report').toString();
      final date = (extraction['report_date'] ?? '').toString().trim();
      final dateLabel = date.isNotEmpty ? ' ($date)' : '';
      final flagged = _cleanList(extraction['flagged_findings']);
      final flaggedSection = flagged.isNotEmpty
          ? '\n\nKey highlights:\n• ${flagged.join('\n• ')}'
          : '';

      final aiText = '$type$dateLabel\n\n$summary$flaggedSection';

      if (mounted) {
        setState(() {
          _sending = false;
          final lastIdx = _logs.indexWhere((l) => l['is_optimistic'] == true);
          if (lastIdx != -1) {
            _logs[lastIdx] = {
              'raw_message': 'Uploaded medical report: ${file.name}',
              'ai_reply': aiText,
              'structured_tags': null,
              'saved_memories': const <Map<String, dynamic>>[],
              'persistence': persistence,
              'created_at': DateTime.now().toIso8601String(),
            };
          }
        });
        _scrollToBottom();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _logs.removeWhere((l) => l['is_optimistic'] == true);
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Report upload error: $e')),
        );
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
    final isToday = parsed.year == now.year &&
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
          onPressed: () => Navigator.pop(context),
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
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const Text(
                    'Health Companion & Multi-Year History',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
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
          IconButton(
            tooltip: 'Filter by date',
            icon: Icon(
              _selectedDate != null
                  ? Icons.event_available_rounded
                  : Icons.calendar_today_rounded,
              color: _selectedDate != null
                  ? AppColors.primaryBlue
                  : AppColors.textSecondary,
              size: 22,
            ),
            onPressed: _selectDate,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          if (_selectedDate != null) _buildDateFilterBanner(),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _logs.isEmpty
                    ? _buildEmptyState()
                    : _buildChatList(),
          ),
          _buildDisclaimer(),
          _buildInputBar(),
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
              'Showing logs for $_selectedDateStr',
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
              'Clear',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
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
              'Chat with $kAiAssistantName',
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _selectedDate != null
                  ? 'No messages or health logs found for $_selectedDateStr.'
                  : 'Ask health questions, log medicines or symptoms, or review years of uploaded medical reports in plain language.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.textSecondary,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 22),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                _buildQuickChip(
                  Icons.healing_outlined,
                  'How to recover from cold?',
                  () => _sendMessage('How to recover from cold?'),
                ),
                _buildQuickChip(
                  Icons.description_outlined,
                  'Explain my last report',
                  () => _sendMessage('Explain my last report in simple terms.'),
                ),
                _buildQuickChip(
                  Icons.local_hospital_outlined,
                  'Find a nearby doctor',
                  () => _sendMessage('Find an approved doctor at a nearby clinic.'),
                ),
                _buildQuickChip(
                  Icons.edit_note_rounded,
                  'Log how I feel today',
                  () => _prefillPrompt('Today I feel '),
                ),
                _buildQuickChip(
                  Icons.upload_file_rounded,
                  'Upload report (PDF/Photo)',
                  _pickAndUploadReport,
                ),
                _buildQuickChip(
                  Icons.calendar_today_rounded,
                  'Check a past date',
                  _selectDate,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickChip(IconData icon, String label, VoidCallback onTap) {
    return ActionChip(
      avatar: Icon(
        icon,
        size: 16,
        color: AppColors.primaryBlue,
      ),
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
        final rawMessage = log['raw_message']?.toString() ?? '';
        final aiReply = log['ai_reply']?.toString();
        final structuredTags = log['structured_tags'];
        final rawMemories = log['saved_memories'];
        final savedMemories = rawMemories is List
            ? rawMemories
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : <Map<String, dynamic>>[];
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
        final timeLabel = _formatTimestamp(log['created_at']);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (rawMessage.isNotEmpty)
              Align(
                alignment: Alignment.centerRight,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Container(
                      margin: const EdgeInsets.only(top: 8, left: 52),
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
                            color: AppColors.primaryBlue.withValues(alpha: 0.14),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Text(
                        rawMessage,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          height: 1.4,
                        ),
                      ),
                    ),
                    if (timeLabel.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4, right: 4, bottom: 4),
                        child: Text(
                          timeLabel,
                          style: const TextStyle(
                            fontSize: 10,
                            color: AppColors.textSecondary,
                          ),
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
                      margin: const EdgeInsets.only(top: 4, right: 40),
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
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.auto_awesome_rounded,
                                size: 15,
                                color: Color(0xFF7C3AED),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                kAiAssistantName,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF7C3AED),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          SelectableText(
                            aiReply,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 14,
                              height: 1.45,
                            ),
                          ),
                          if (structuredTags is Map)
                            _buildStructuredTags(
                              Map<String, dynamic>.from(structuredTags),
                            ),
                          if (persistence != null)
                            _buildPersistenceBadge(
                              persistence,
                              onRetry: rawMessage.isNotEmpty
                                  ? () => _sendMessage(rawMessage)
                                  : null,
                            ),
                        ],
                      ),
                    ),
                    if (medInfo.isNotEmpty) _buildMedicineCards(medInfo),
                    if (recDoctors.isNotEmpty)
                      _buildRecommendedDoctorCards(recDoctors),
                    if (savedMemories.isNotEmpty)
                      _buildSavedMemoriesBadges(savedMemories),
                    if (timeLabel.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4, left: 4, bottom: 8),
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
              const Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: EdgeInsets.only(top: 4, bottom: 10),
                  child: _ThinkingIndicator(),
                ),
              ),
          ],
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

  Widget _buildStructuredTags(Map<String, dynamic> tags) {
    final symptoms = _cleanList(tags['symptoms']);
    final triggers = _cleanList(tags['triggers']);
    final meds = _cleanList(tags['meds_mentioned']);
    final severity = tags['severity']?.toString().trim() ?? '';

    final hasSymptoms = symptoms.isNotEmpty;
    final hasTriggers = triggers.isNotEmpty;
    final hasMeds = meds.isNotEmpty;

    // Only render structured tags when real symptoms, triggers, or meds_mentioned exist
    if (!hasSymptoms && !hasTriggers && !hasMeds) {
      return const SizedBox.shrink();
    }

    final hasSeverity = hasSymptoms &&
        severity.isNotEmpty &&
        severity.toLowerCase() != 'none';

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(
                Icons.bookmark_added_rounded,
                size: 14,
                color: AppColors.primaryBlue,
              ),
              SizedBox(width: 5),
              Text(
                'Logged Health Details',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryBlue,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (hasSeverity)
                _tagPill(
                  'Severity: $severity',
                  severity.toLowerCase() == 'severe'
                      ? AppColors.error
                      : severity.toLowerCase() == 'moderate'
                          ? Colors.orange
                          : AppColors.primaryGreen,
                ),
              ...symptoms.map(
                (s) => _tagPill('Symptom: $s', AppColors.primaryBlue),
              ),
              ...triggers.map(
                (t) => _tagPill('Trigger: $t', const Color(0xFF7C3AED)),
              ),
              ...meds.map(
                (m) => _tagPill('Med: $m', const Color(0xFF0D9488)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _formatFactKey(String rawKey) {
    final words = rawKey
        .trim()
        .split(RegExp(r'[_\s]+'))
        .where((w) => w.isNotEmpty)
        .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
        .toList();
    return words.isEmpty ? 'Fact' : words.join(' ');
  }

  Widget _buildSavedMemoriesBadges(List<Map<String, dynamic>> memories) {
    final valid = memories.where((m) {
      final k = m['fact_key']?.toString().trim() ?? '';
      final v = m['fact_value']?.toString().trim() ?? '';
      return k.isNotEmpty && v.isNotEmpty;
    }).toList();

    if (valid.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 6, right: 40),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: valid.map((m) {
          final keyLabel = _formatFactKey(m['fact_key'].toString());
          final valLabel = m['fact_value'].toString().trim();
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0xFFEEF2FF),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFC7D2FE)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.psychology_rounded,
                  size: 13,
                  color: Color(0xFF4F46E5),
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    'Saved to memory: $keyLabel ($valLabel)',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF4338CA),
                    ),
                  ),
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _tagPill(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }

  Widget _buildPersistenceBadge(
    Map<String, dynamic> persistence, {
    VoidCallback? onRetry,
  }) {
    final storageSaved = persistence['storage_saved'] == true;
    final dbSaved = persistence['db_saved'] == true;
    final logSaved = persistence['log_saved'] == true;
    final memoryCount = (persistence['memory_count'] as num?)?.toInt() ?? 0;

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

    if (!storageSaved && !logSaved && memoryCount == 0) {
      return const SizedBox.shrink();
    }

    final label = storageSaved
        ? 'Verified & Saved to Storage & Records'
        : logSaved
            ? 'Verified & Saved to Timeline'
            : 'Verified & Saved to Health Memory';

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.verified_rounded, size: 14, color: Color(0xFF15803D)),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Color(0xFF15803D),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMedicineCards(List<Map<String, dynamic>> meds) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, right: 24),
      child: Column(
        children: meds.map((m) {
          final uses = _cleanList(m['common_uses']).take(3).join(', ');
          final sides = _cleanList(m['side_effects']).take(3).join(', ');
          return Container(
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
                    const Icon(Icons.medication_rounded,
                        size: 16, color: Color(0xFF15803D)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${m['name'] ?? 'Verified Medicine'}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        'PMBI Verified',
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
                      fontSize: 11.5, color: AppColors.textSecondary),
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
                        fontSize: 11, color: AppColors.textSecondary),
                  ),
                ],
              ],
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
              border: Border.all(color: AppColors.primaryBlue.withValues(alpha: 0.25)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.local_hospital_outlined,
                        size: 17, color: AppColors.primaryBlue),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${d['doctor_name'] ?? 'Doctor'}',
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 13.5),
                      ),
                    ),
                    if (rating > 0)
                      Text(
                        '★ ${rating.toStringAsFixed(1)}',
                        style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFD97706)),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  '${d['specialization'] ?? ''} • ${d['clinic_name'] ?? ''}'
                  '${d['clinic_city'] != null && d['clinic_city'].toString().isNotEmpty ? ', ${d['clinic_city']}' : ''}',
                  style: const TextStyle(
                      fontSize: 12, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    if (dist != null)
                      Text(
                        '$dist km away  ',
                        style: const TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.w600),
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
                    const Spacer(),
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
                            horizontal: 12, vertical: 6),
                        minimumSize: Size.zero,
                      ),
                      child: const Text('Book Clinic Visit',
                          style: TextStyle(fontSize: 12)),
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

  Widget _buildDisclaimer() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      color: Colors.white,
      child: const Row(
        children: [
          Icon(Icons.info_outline_rounded, size: 14, color: AppColors.muted),
          SizedBox(width: 6),
          Expanded(
            child: Text(
              'Informational AI companion only — confirm dosing or treatment with your doctor.',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, color: AppColors.muted),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInputBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 12, 12),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            IconButton(
              icon: const Icon(
                Icons.attach_file_rounded,
                color: AppColors.primaryBlue,
                size: 22,
              ),
              tooltip: 'Upload Report (PDF/Photo)',
              onPressed: _sending ? null : _pickAndUploadReport,
            ),
            IconButton(
              icon: Icon(
                _listening ? Icons.mic_rounded : Icons.mic_none_rounded,
                color: _listening ? AppColors.error : AppColors.primaryBlue,
                size: 22,
              ),
              tooltip: _listening ? 'Stop dictation' : 'Voice input',
              onPressed: _sending ? null : _toggleVoiceInput,
            ),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: TextField(
                  controller: _controller,
                  focusNode: _inputFocusNode,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _sendMessage(),
                  minLines: 1,
                  maxLines: 4,
                  decoration: InputDecoration(
                    hintText: 'Ask $kAiAssistantName anything or log an update...',
                    hintStyle: const TextStyle(
                      fontSize: 13,
                      color: AppColors.textSecondary,
                    ),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 11,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              width: 42,
              height: 42,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [AppColors.primaryBlue, Color(0xFF7C3AED)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                shape: BoxShape.circle,
              ),
              child: IconButton(
                padding: EdgeInsets.zero,
                icon: _sending
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(
                        Icons.send_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                onPressed: _sending ? null : () => _sendMessage(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ThinkingIndicator extends StatefulWidget {
  const _ThinkingIndicator();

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
              Text(
                '$kAiAssistantName is thinking',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(width: 4),
              for (int i = 0; i < 3; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1.5),
                  child: Opacity(
                    opacity: (((_controller.value * 3 - i) % 3) < 1.2) ? 1.0 : 0.28,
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
