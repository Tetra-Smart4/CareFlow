import 'package:flutter/foundation.dart';

import '../repositories/ai_daily_log_repository.dart';

class AiHealthService {
  AiHealthService({
    AiDailyLogRepository? repository,
    void Function(String message)? logger,
  })  : _repository = repository ?? AiDailyLogRepository(logger: logger),
        _logger = logger;

  final AiDailyLogRepository _repository;
  final void Function(String message)? _logger;

  void _logError(String message) {
    if (_logger != null) {
      _logger(message);
    } else {
      debugPrint(message);
    }
  }

  /// Returns true when [message] asks for a personal first-person health summary.
  static bool isPersonalHealthSummaryQuery(String message) =>
      AiDailyLogRepository.isPersonalHealthSummaryQuery(message);

  /// Stores the active chat thread's loaded logs so personal health summaries
  /// remain responsive even if the remote Edge Function times out.
  void updateCachedLogs(List<Map<String, dynamic>> logs) {
    _repository.updateCachedLogs(logs);
  }

  /// Builds a 4-section personal summary locally from cached logs and DB tables.
  Future<Map<String, dynamic>> buildLocalPersonalSummary({
    String? targetDate,
    List<Map<String, String>>? history,
  }) {
    final effectiveDate =
        targetDate ?? DateTime.now().toIso8601String().split('T')[0];
    return _repository.buildLocalPersonalHealthSummary(
      effectiveDate: effectiveDate,
      history: history,
    );
  }

  /// Loads real daily logs from Supabase for [patientId], optionally filtered by [logDate].
  Future<List<Map<String, dynamic>>> loadLogs({
    required String patientId,
    String? logDate,
  }) {
    return _repository.listLogs(
      patientId: patientId,
      logDate: logDate,
    );
  }

  /// Fast single lookup for the signed-in patient's first name.
  Future<String?> fetchPatientFirstName(String patientId) =>
      _repository.fetchPatientFirstName(patientId);

  /// Lists past conversation dates grouped by `log_date` (newest first).
  Future<List<Map<String, dynamic>>> listPastChatDates({
    required String patientId,
  }) =>
      _repository.listPastChatDates(patientId: patientId);

  /// Sends a health query or daily check-in message via the AI Edge Function,
  /// automatically retrying once on transient server/empty responses (`5xx`, `429`, `200` empty).
  Future<Map<String, dynamic>> sendMessage({
    required String message,
    String? targetDate,
    String? editLogId,
    List<Map<String, String>>? history,
    Map<String, dynamic>? location,
    String language = 'en',
    String detailLevel = 'simple',
  }) async {
    try {
      var result = await _repository.sendChatMessage(
        message: message,
        targetDate: targetDate,
        editLogId: editLogId,
        history: history,
        location: location,
        language: language,
        detailLevel: detailLevel,
      );

      final rawStatus = result['error_status'];
      final errorStatus = rawStatus is int ? rawStatus : int.tryParse('$rawStatus');
      final isRetryableServerStatus = result['is_error'] == true &&
          (errorStatus == 200 ||
              errorStatus == 429 ||
              (errorStatus != null && errorStatus >= 500));

      if (isRetryableServerStatus) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        final retryResult = await _repository.sendChatMessage(
          message: message,
          targetDate: targetDate,
          editLogId: editLogId,
          history: history,
          location: location,
          language: language,
          detailLevel: detailLevel,
        );
        if (retryResult['is_error'] != true ||
            (retryResult['error_status'] != null &&
                retryResult['error_status'] != 0)) {
          result = retryResult;
        }
      }

      if (result['is_error'] == true) {
        _logError(
          '[AiHealthService] careflow-health-chat failed '
          '(status: ${result['error_status']}, '
          'type: ${result['error_type']}, '
          'message: ${result['error_message']})',
        );
      }
      return result;
    } catch (e, st) {
      _logError(
        '[AiHealthService] careflow-health-chat threw unexpected exception '
        '(${e.runtimeType}): $e\n$st',
      );
      rethrow;
    }
  }

  /// Edits a saved user prompt in Supabase and regenerates CareFlow AI's response.
  Future<Map<String, dynamic>> editAndRegenerateMessage({
    required String logId,
    required String updatedMessage,
    String? targetDate,
    List<Map<String, String>>? history,
    Map<String, dynamic>? location,
    String language = 'en',
    String detailLevel = 'simple',
  }) async {
    await _repository.editMessage(logId: logId, newMessage: updatedMessage);
    return sendMessage(
      message: updatedMessage,
      targetDate: targetDate,
      editLogId: logId,
      history: history,
      location: location,
      language: language,
      detailLevel: detailLevel,
    );
  }

  /// Deletes an individual message ('user', 'ai', or 'both') from Supabase.
  Future<bool> deleteMessage({
    required String logId,
    String target = 'both',
  }) =>
      _repository.deleteMessage(logId: logId, target: target);

  /// Deletes the full conversation thread (or filtered date) from Supabase.
  Future<bool> deleteChatThread({
    required String patientId,
    String? logDate,
    String? conversationId,
  }) =>
      _repository.deleteChatThread(
        patientId: patientId,
        logDate: logDate,
        conversationId: conversationId,
      );

  /// Fetches approved CareFlow clinics & hospitals for clickable medicine/clinic links.
  Future<List<Map<String, dynamic>>> fetchNearbyClinics({
    String? specialtyHint,
  }) =>
      _repository.fetchNearbyClinics(specialtyHint: specialtyHint);

  /// Sends an emergency alert notification to the saved caretaker if configured.
  Future<Map<String, dynamic>> notifyEmergencyContactIfConfigured({
    required String emergencyMessage,
  }) =>
      _repository.notifyEmergencyContactIfConfigured(
        emergencyMessage: emergencyMessage,
      );
}
