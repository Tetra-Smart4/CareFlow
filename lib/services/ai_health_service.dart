import '../repositories/ai_daily_log_repository.dart';

class AiHealthService {
  final AiDailyLogRepository _repository = AiDailyLogRepository();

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
  }) {
    return _repository.sendChatMessage(
      message: message,
      targetDate: targetDate,
      history: history,
    );
  }
}
