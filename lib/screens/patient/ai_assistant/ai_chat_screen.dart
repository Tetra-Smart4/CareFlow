import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_colors.dart';
import '../../../services/ai_health_service.dart';
import '../../../services/report_analysis_service.dart';

class AiChatScreen extends StatefulWidget {
  const AiChatScreen({super.key});

  @override
  State<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends State<AiChatScreen> {
  final AiHealthService _service = AiHealthService();
  final ReportAnalysisService _reportService = ReportAnalysisService();
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  bool _loading = true;
  bool _sending = false;
  DateTime? _selectedDate;
  List<Map<String, dynamic>> _logs = [];

  @override
  void initState() {
    super.initState();
    _fetchLogs();
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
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
          duration: const Duration(milliseconds: 300),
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
      firstDate: DateTime(2020),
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

  Future<void> _sendMessage([String? presetMessage]) async {
    final text = (presetMessage ?? _controller.text).trim();
    if (text.isEmpty || _sending) return;

    _controller.clear();
    setState(() {
      _sending = true;
      // Optimistically add user turn
      _logs.add({
        'raw_message': text,
        'ai_reply': null,
        'structured_tags': null,
        'created_at': DateTime.now().toIso8601String(),
        'is_optimistic': true,
      });
    });
    _scrollToBottom();

    final result = await _service.sendMessage(
      message: text,
      targetDate: _selectedDateStr,
    );

    if (mounted) {
      setState(() {
        _sending = false;
        // Update the last message or reload
        final lastIdx = _logs.indexWhere((l) => l['is_optimistic'] == true);
        if (lastIdx != -1) {
          _logs[lastIdx] = {
            'raw_message': text,
            'ai_reply': result['reply'] ?? 'Your health log has been recorded.',
            'structured_tags': result['structured_tags'],
            'log_date': result['log_date'],
            'created_at': DateTime.now().toIso8601String(),
          };
        }
      });
      _scrollToBottom();
    }
  }

  Future<void> _pickAndUploadReport() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'png', 'jpg', 'jpeg'],
        withData: true,
      );

      if (result == null || result.files.isEmpty) return;

      final file = result.files.first;
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty) return;

      final user = Supabase.instance.client.auth.currentUser;
      if (user == null) return;

      final ext = file.extension?.toLowerCase() ?? 'pdf';
      final mimeType = ext == 'pdf'
          ? 'application/pdf'
          : ext == 'png'
              ? 'image/png'
              : 'image/jpeg';

      setState(() {
        _sending = true;
        _logs.add({
          'raw_message': 'Uploaded medical report: ${file.name}',
          'ai_reply': null,
          'structured_tags': null,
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

      final summary = extraction['plain_summary'] ??
          'Your report "${file.name}" was analyzed and stored in your medical timeline.';
      final type = extraction['report_type'] ?? 'Report';
      final date = extraction['report_date'] ?? '';

      final aiText = '📋 $type Analyzed ($date):\n\n$summary\n\n(Saved to your Multi-Year Medical Records)';

      final tags = {
        'symptoms': <String>[],
        'severity': 'none',
        'triggers': <String>[],
        'meds_mentioned': <String>[],
        'summary': '$type ($date)',
      };

      if (mounted) {
        setState(() {
          _sending = false;
          final lastIdx = _logs.indexWhere((l) => l['is_optimistic'] == true);
          if (lastIdx != -1) {
            _logs[lastIdx] = {
              'raw_message': 'Uploaded medical report: ${file.name}',
              'ai_reply': aiText,
              'structured_tags': tags,
              'created_at': DateTime.now().toIso8601String(),
            };
          }
        });
        _scrollToBottom();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _sending = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Report upload error: $e')),
        );
      }
    }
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
                children: [
                  Text(
                    kAiAssistantName,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const Text(
                    'Daily Health Companion & Logs',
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
            tooltip: 'Filter or view past date',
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
        ],
      ),
      body: Column(
        children: [
          // Filter Banner if a specific date is selected
          if (_selectedDate != null) _buildDateFilterBanner(),

          // Main Chat / Empty View
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _logs.isEmpty
                    ? _buildEmptyState()
                    : _buildChatList(),
          ),

          // Medical Disclaimer
          _buildDisclaimer(),

          // Input Box
          _buildInputBar(),
        ],
      ),
    );
  }

  Widget _buildDateFilterBanner() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: AppColors.lightBlue.withValues(alpha: 0.5),
      child: Row(
        children: [
          const Icon(
            Icons.filter_alt_outlined,
            size: 16,
            color: AppColors.primaryBlue,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'Showing logs for: $_selectedDateStr',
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
              padding: EdgeInsets.zero,
              minimumSize: const Size(50, 24),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text(
              'Clear',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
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
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    AppColors.primaryBlue.withValues(alpha: 0.15),
                    const Color(0xFF7C3AED).withValues(alpha: 0.15),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.auto_awesome_rounded,
                size: 38,
                color: AppColors.primaryBlue,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Welcome to $kAiAssistantName',
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Log your symptoms, pain, medication, or ask about past records. Every entry is securely structured and saved to your medical history.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: AppColors.textSecondary,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 24),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                _buildQuickChip('Log how I feel today', () {
                  _sendMessage('Today I feel ');
                }),
                _buildQuickChip('What happened today?', () {
                  _sendMessage('What happened today?');
                }),
                _buildQuickChip('Check a past date', _selectDate),
                _buildQuickChip('Upload past report (PDF/Photo)', _pickAndUploadReport),
                _buildQuickChip('Did I take my meds today?', () {
                  _sendMessage('Did I take my scheduled medicines today?');
                }),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickChip(String label, VoidCallback onTap) {
    return ActionChip(
      avatar: const Icon(
        Icons.chat_bubble_outline_rounded,
        size: 15,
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
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      itemCount: _logs.length,
      itemBuilder: (context, index) {
        final log = _logs[index];
        final rawMessage = log['raw_message']?.toString() ?? '';
        final aiReply = log['ai_reply']?.toString();
        final structuredTags = log['structured_tags'];

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // User Message Bubble
            if (rawMessage.isNotEmpty)
              Align(
                alignment: Alignment.centerRight,
                child: Container(
                  margin: const EdgeInsets.only(top: 8, bottom: 6, left: 48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primaryBlue,
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(16),
                      topRight: Radius.circular(16),
                      bottomLeft: Radius.circular(16),
                      bottomRight: Radius.circular(4),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.primaryBlue.withValues(alpha: 0.15),
                        blurRadius: 4,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Text(
                    rawMessage,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      height: 1.35,
                    ),
                  ),
                ),
              ),

            // AI Reply Bubble
            if (aiReply != null)
              Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.only(top: 2, bottom: 8, right: 48),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(4),
                      topRight: Radius.circular(16),
                      bottomLeft: Radius.circular(16),
                      bottomRight: Radius.circular(16),
                    ),
                    border: Border.all(
                      color: AppColors.border.withValues(alpha: 0.7),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.03),
                        blurRadius: 5,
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
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF7C3AED),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        aiReply,
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 14,
                          height: 1.4,
                        ),
                      ),

                      // Structured Tags Chips
                      if (structuredTags is Map)
                        _buildStructuredTags(
                          Map<String, dynamic>.from(structuredTags),
                        ),
                    ],
                  ),
                ),
              )
            else if (log['is_optimistic'] == true && _sending)
              // Typing indicator
              Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.only(top: 2, bottom: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.primaryBlue.withValues(alpha: 0.8),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '$kAiAssistantName is thinking...',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildStructuredTags(Map<String, dynamic> tags) {
    final symptoms = tags['symptoms'];
    final severity = tags['severity']?.toString();
    final triggers = tags['triggers'];
    final meds = tags['meds_mentioned'];

    final hasSymptoms = symptoms is List && symptoms.isNotEmpty;
    final hasSeverity = severity != null &&
        severity.isNotEmpty &&
        severity.toLowerCase() != 'none';
    final hasTriggers = triggers is List && triggers.isNotEmpty;
    final hasMeds = meds is List && meds.isNotEmpty;

    if (!hasSymptoms && !hasSeverity && !hasTriggers && !hasMeds) {
      return const SizedBox.shrink();
    }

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
                size: 13,
                color: AppColors.primaryBlue,
              ),
              SizedBox(width: 4),
              Text(
                'Recorded Health Tags',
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
            runSpacing: 4,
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
              if (hasSymptoms)
                ...symptoms.map(
                  (s) => _tagPill('Symptom: $s', AppColors.primaryBlue),
                ),
              if (hasTriggers)
                ...triggers.map(
                  (t) => _tagPill('Trigger: $t', const Color(0xFF7C3AED)),
                ),
              if (hasMeds)
                ...meds.map(
                  (m) => _tagPill('Med: $m', const Color(0xFF0D9488)),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _tagPill(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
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

  Widget _buildDisclaimer() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      color: Colors.white,
      child: const Row(
        children: [
          Icon(Icons.info_outline_rounded, size: 13, color: AppColors.muted),
          SizedBox(width: 6),
          Expanded(
            child: Text(
              'Informational companion only. Not medical diagnosis or prescription.',
              style: TextStyle(fontSize: 10, color: AppColors.muted),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInputBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            IconButton(
              icon: const Icon(
                Icons.attach_file_rounded,
                color: AppColors.primaryBlue,
                size: 22,
              ),
              tooltip: 'Upload report (PDF/Photo)',
              onPressed: _sending ? null : _pickAndUploadReport,
            ),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: TextField(
                  controller: _controller,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _sendMessage(),
                  maxLines: null,
                  decoration: const InputDecoration(
                    hintText: 'Describe how you feel, or ask what happened...',
                    hintStyle: TextStyle(
                      fontSize: 13,
                      color: AppColors.textSecondary,
                    ),
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [AppColors.primaryBlue, Color(0xFF7C3AED)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                shape: BoxShape.circle,
              ),
              child: IconButton(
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
                        size: 19,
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
