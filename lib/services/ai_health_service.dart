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

  /// Sends a health query or daily check-in message via the AI Edge Function.
  Future<Map<String, dynamic>> sendMessage({
    required String message,
    String? targetDate,
    List<Map<String, String>>? history,
    Map<String, dynamic>? location,
  }) async {
    try {
      final result = await _repository.sendChatMessage(
        message: message,
        targetDate: targetDate,
        history: history,
        location: location,
      );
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
}
