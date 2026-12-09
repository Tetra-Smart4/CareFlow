import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/color_tokens.dart';
import '../../../repositories/clinic_repository.dart';
import '../../../repositories/queue_repository.dart';
import '../../../services/realtime_service.dart';
import 'qr_checkin_tab_screen.dart';

class ClinicQueueScreen extends StatefulWidget {
  final String? clinicId;
  final bool? initialLoadingForTesting;
  final List<Map<String, dynamic>>? initialQueueForTesting;
  final int? initialNowServingForTesting;
  final int? initialCurrentTokenForTesting;

  const ClinicQueueScreen({
    super.key,
    this.clinicId,
    this.initialLoadingForTesting,
    this.initialQueueForTesting,
    this.initialNowServingForTesting,
    this.initialCurrentTokenForTesting,
  });

  @override
  State<ClinicQueueScreen> createState() => _ClinicQueueScreenState();
}

class _ClinicQueueScreenState extends State<ClinicQueueScreen> {
  final _queueRepo = QueueRepository();
  final _clinicRepo = ClinicRepository();
  final _realtimeService = RealtimeService();

  late bool _loading;
  String? _error;
  String? _clinicId;
  int _nowServing = 0;
  int _currentToken = 0;
  List<Map<String, dynamic>> _queueList = [];
  String _selectedFilter = 'all'; // 'all', 'waiting', 'in_consultation', 'completed'

  StreamSubscription? _queueSub;
  StreamSubscription? _apptSub;

  @override
  void initState() {
    super.initState();
    _loading = widget.initialLoadingForTesting ?? true;
    _queueList = widget.initialQueueForTesting ?? [];
    _nowServing = widget.initialNowServingForTesting ?? 0;
    _currentToken = widget.initialCurrentTokenForTesting ?? 0;
    if (widget.initialLoadingForTesting != false) {
      _initData();
    }
  }

  @override
  void dispose() {
    _queueSub?.cancel();
    _apptSub?.cancel();
    super.dispose();
  }

  Future<void> _initData() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      String? userId;
      try {
        userId = Supabase.instance.client.auth.currentUser?.id;
      } catch (_) {}

      final cid = widget.clinicId ??
          (userId != null ? await _clinicRepo.getCurrentUserClinicId() : null) ??
          userId;
      _clinicId = cid;

      if (cid != null) {
        await _fetchQueue(cid);

        _queueSub?.cancel();
        _queueSub = _realtimeService.watchLiveQueue(clinicId: cid).listen((event) {
          final newNow = (event['now_serving'] as num?)?.toInt();
          if (newNow != null && mounted) {
            setState(() => _nowServing = newNow);
          }
        });

        _apptSub?.cancel();
        _apptSub = _realtimeService.watchAppointments(clinicId: cid).listen((_) {
          _refreshQueueOnly(cid);
        });
      }

      if (mounted) setState(() => _loading = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Unable to load clinic queue.';
        });
      }
    }
  }

  Future<void> _fetchQueue(String cid) async {
    final counter = await _queueRepo.getCounter(cid);
    final items = await _queueRepo.listClinicTodayQueue(cid);

    if (mounted) {
      setState(() {
        _nowServing = (counter['now_serving'] as num?)?.toInt() ?? 0;
        _currentToken = (counter['current_token'] as num?)?.toInt() ?? 0;
        _queueList = items;
      });
    }
  }

  Future<void> _refreshQueueOnly(String cid) async {
    try {
      final items = await _queueRepo.listClinicTodayQueue(cid);
      final counter = await _queueRepo.getCounter(cid);
      if (mounted) {
        setState(() {
          _queueList = items;
          _nowServing = (counter['now_serving'] as num?)?.toInt() ?? _nowServing;
          _currentToken = (counter['current_token'] as num?)?.toInt() ?? _currentToken;
        });
      }
    } catch (_) {}
  }

  String _bucketFor(Map<String, dynamic> item) {
    final status = (item['status'] ?? 'checked_in').toString().toLowerCase();
    final token = (item['token_number'] ?? item['token_no'] as num?) is num
        ? ((item['token_number'] ?? item['token_no']) as num).toInt()
        : 0;
    if (status == 'completed') return 'completed';
    if (status == 'in_consultation' || (token > 0 && token == _nowServing && status != 'completed')) {
      return 'in_consultation';
    }
    if (status == 'no_show' || status == 'cancelled') return 'other';
    return 'waiting';
  }

  Future<void> _handleCallNext() async {
    if (_clinicId == null) return;
    try {
      final res = await _queueRepo.callNext(_clinicId!);
      final newNow = (res['now_serving'] as num?)?.toInt();
      if (newNow != null && mounted) {
        setState(() => _nowServing = newNow);
      }
      await _refreshQueueOnly(_clinicId!);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Called token #$_nowServing. Patient notified.'),
            backgroundColor: ColorTokens.careGreen,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Failed to call next patient.'),
            backgroundColor: ColorTokens.error,
          ),
        );
      }
    }
  }

  Future<void> _handleScanQR() async {
    await launchQrScannerAndCheckIn(
      context: context,
      clinicId: _clinicId,
      onCheckedIn: () {
        if (_clinicId != null) _refreshQueueOnly(_clinicId!);
      },
    );
  }

  Future<void> _updateStatus(Map<String, dynamic> item, String status) async {
    final id = item['id'].toString();
    final queueId = item['queue_id']?.toString();
    final apptId = item['appointment_id']?.toString();
    try {
      await _queueRepo.updateStatus(
        id,
        status,
        queueId: queueId,
        appointmentId: apptId,
      );
      if (_clinicId != null) {
        await _refreshQueueOnly(_clinicId!);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Queue entry marked as ${status.replaceAll('_', ' ')}.'),
            backgroundColor: ColorTokens.primaryBlue,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Failed to update queue item status.'),
            backgroundColor: ColorTokens.error,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final waitingList = _queueList.where((e) => _bucketFor(e) == 'waiting').toList();
    final inConsultList =
        _queueList.where((e) => _bucketFor(e) == 'in_consultation').toList();
    final completedList =
        _queueList.where((e) => _bucketFor(e) == 'completed').toList();

    final visibleList = _selectedFilter == 'waiting'
        ? waitingList
        : _selectedFilter == 'in_consultation'
            ? inConsultList
            : _selectedFilter == 'completed'
                ? completedList
                : _queueList.where((e) => _bucketFor(e) != 'other').toList();

    return Scaffold(
      backgroundColor: ColorTokens.background,
      appBar: AppBar(
        title: const Text('Live Token Queue'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: () {
              if (_clinicId != null) _fetchQueue(_clinicId!);
            },
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.error_outline, size: 48, color: ColorTokens.error),
                      const SizedBox(height: 12),
                      Text(_error!, style: const TextStyle(color: ColorTokens.muted)),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: _initData,
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                )
              : SafeArea(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 960),
                      child: RefreshIndicator(
                        onRefresh: () async {
                          if (_clinicId != null) await _fetchQueue(_clinicId!);
                        },
                        child: ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            _buildControlCard(),
                            const SizedBox(height: 16),

                            // Today's Status Summary Pills / Filters
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  _buildFilterChip(
                                    id: 'all',
                                    label: 'All Today',
                                    count: waitingList.length +
                                        inConsultList.length +
                                        completedList.length,
                                    color: ColorTokens.primaryBlue,
                                  ),
                                  const SizedBox(width: 8),
                                  _buildFilterChip(
                                    id: 'waiting',
                                    label: 'Waiting',
                                    count: waitingList.length,
                                    color: ColorTokens.warning,
                                  ),
                                  const SizedBox(width: 8),
                                  _buildFilterChip(
                                    id: 'in_consultation',
                                    label: 'In Consultation',
                                    count: inConsultList.length,
                                    color: ColorTokens.primaryBlue,
                                  ),
                                  const SizedBox(width: 8),
                                  _buildFilterChip(
                                    id: 'completed',
                                    label: 'Completed',
                                    count: completedList.length,
                                    color: ColorTokens.careGreen,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 14),

                            if (visibleList.isEmpty)
                              Card(
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  side: const BorderSide(color: ColorTokens.border),
                                ),
                                child: const Padding(
                                  padding: EdgeInsets.symmetric(
                                    vertical: 40,
                                    horizontal: 20,
                                  ),
                                  child: Column(
                                    children: [
                                      Icon(
                                        Icons.check_circle_outline_rounded,
                                        size: 48,
                                        color: ColorTokens.careGreen,
                                      ),
                                      SizedBox(height: 12),
                                      Text(
                                        'No Queue Tokens in This View',
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                          color: ColorTokens.navy,
                                        ),
                                      ),
                                      SizedBox(height: 4),
                                      Text(
                                        'Checked-in patients for today will appear here with live token status.',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(color: ColorTokens.muted),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            else
                              ...visibleList.map(_buildQueueItem),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
    );
  }

  Widget _buildFilterChip({
    required String id,
    required String label,
    required int count,
    required Color color,
  }) {
    final selected = _selectedFilter == id;
    return ChoiceChip(
      selected: selected,
      selectedColor: color.withValues(alpha: 0.16),
      backgroundColor: Colors.white,
      side: BorderSide(color: selected ? color : ColorTokens.border),
      label: Text(
        '$label ($count)',
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: selected ? color : ColorTokens.darkNavy,
        ),
      ),
      onSelected: (_) => setState(() => _selectedFilter = id),
    );
  }

  Widget _buildControlCard() {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: ColorTokens.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Now Serving',
                        style: TextStyle(fontSize: 12, color: ColorTokens.muted),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _nowServing > 0 ? '#$_nowServing' : '--',
                        style: const TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w900,
                          color: ColorTokens.careGreen,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(width: 1, height: 40, color: ColorTokens.border),
                const SizedBox(width: 18),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Last Token Issued',
                        style: TextStyle(fontSize: 12, color: ColorTokens.muted),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _currentToken > 0 ? '#$_currentToken' : '--',
                        style: const TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w900,
                          color: ColorTokens.primaryBlue,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 46,
                    child: ElevatedButton.icon(
                      onPressed: _handleCallNext,
                      icon: const Icon(Icons.campaign_rounded, size: 18),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Call Next Patient',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 46,
                    child: OutlinedButton.icon(
                      onPressed: _handleScanQR,
                      icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Scan Patient QR',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQueueItem(Map<String, dynamic> item) {
    final token = (item['token_number'] ?? item['token_no'] as num?) is num
        ? ((item['token_number'] ?? item['token_no']) as num).toInt()
        : 0;
    final patientName = (item['patient_name'] ?? 'Patient').toString();
    final doctorName = (item['doctor_name'] ?? 'Doctor').toString();
    final bucket = _bucketFor(item);
    final isServing = bucket == 'in_consultation';
    final isCompleted = bucket == 'completed';

    final Color badgeBg = isCompleted
        ? ColorTokens.lightGreen
        : isServing
            ? ColorTokens.lightBlue
            : ColorTokens.lightWarning;
    final Color badgeFg = isCompleted
        ? ColorTokens.careGreen
        : isServing
            ? ColorTokens.primaryBlue
            : ColorTokens.warning;
    final String statusLabel = isCompleted
        ? 'Completed'
        : isServing
            ? 'In Consultation'
            : 'Waiting';

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: isServing ? ColorTokens.primaryBlue.withValues(alpha: 0.45) : ColorTokens.border,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    token > 0 ? '#$token' : '--',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                      color: badgeFg,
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
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          color: ColorTokens.navy,
                        ),
                      ),
                      Text(
                        'Dr. $doctorName',
                        style: const TextStyle(fontSize: 12, color: ColorTokens.muted),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    statusLabel,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: badgeFg,
                    ),
                  ),
                ),
              ],
            ),
            if (!isCompleted) ...[
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (!isServing)
                    OutlinedButton(
                      onPressed: () => _updateStatus(item, 'no_show'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: ColorTokens.error,
                        side: const BorderSide(color: ColorTokens.error),
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('No Show'),
                    ),
                  const SizedBox(width: 8),
                  if (!isServing)
                    ElevatedButton(
                      onPressed: () => _updateStatus(item, 'in_consultation'),
                      style: ElevatedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('Start'),
                    )
                  else
                    ElevatedButton(
                      onPressed: () => _updateStatus(item, 'completed'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: ColorTokens.careGreen,
                        foregroundColor: Colors.white,
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('Complete'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
