import 'dart:async';

/// Lightweight event emitted when a foreground or local notification arrives.
class PushNotificationEvent {
  final String title;
  final String body;
  final String? doseId;
  final String? type;
  final Map<String, dynamic> payload;

  const PushNotificationEvent({
    required this.title,
    required this.body,
    this.doseId,
    this.type,
    this.payload = const {},
  });
}

/// Backward-compatible push notification event bus / facade.
/// Device FCM registration, local exact-time alarms, and navigation are
/// coordinated by [NotificationService].
class PushNotificationService {
  static final PushNotificationService _instance =
      PushNotificationService._internal();
  factory PushNotificationService() => _instance;
  PushNotificationService._internal();

  final StreamController<PushNotificationEvent> _controller =
      StreamController<PushNotificationEvent>.broadcast();

  Stream<PushNotificationEvent> get onNotificationReceived =>
      _controller.stream;

  String? _currentToken;
  bool _isConfigured = false;

  String? get currentToken => _currentToken;
  bool get isConfigured => _isConfigured;

  Future<void> initialize() async {
    _isConfigured = true;
  }

  Future<void> registerDeviceToken(String token) async {
    final trimmed = token.trim();
    if (trimmed.isEmpty) return;
    _currentToken = trimmed;
    _isConfigured = true;
  }

  Future<void> deactivateDeviceToken() async {
    _currentToken = null;
    _isConfigured = false;
  }

  void showLocal({
    required String title,
    required String body,
    String? type,
    String? doseId,
    Map<String, dynamic> payload = const {},
  }) {
    _controller.add(
      PushNotificationEvent(
        title: title,
        body: body,
        type: type,
        doseId: doseId,
        payload: payload,
      ),
    );
  }
}
