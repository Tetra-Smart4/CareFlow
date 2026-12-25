import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;
import 'package:url_launcher/url_launcher.dart';

import '../core/config/supabase_config.dart';
import '../core/navigation/navigator_key.dart';
import '../core/utils/phone_utils.dart';
import '../models/careflow_notification.dart';
import '../models/medication_reminder.dart';
import '../repositories/medication_reminder_repository.dart';
import '../repositories/notification_repository.dart';
import '../repositories/notifications_repository.dart';
import '../widgets/medication/caretaker_missed_dose_alert_card.dart';
import 'push_notification_service.dart';

/// Top-level background handler for FCM messages received when the app is
/// backgrounded or terminated (handles silent `sync_reminders` safely).
@pragma('vm:entry-point')
Future<void> careflowFirebaseBackgroundHandler(RemoteMessage message) async {
  try {
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS)) {
      await Firebase.initializeApp();
    }
  } catch (_) {}

  final action = (message.data['action'] ?? '').toString().trim();
  final actionType = (message.data['action_type'] ?? '').toString().trim();
  if (actionType == NotificationService.actionTypeMissedDoseCall) {
    try {
      await NotificationService.instance.ensureBackgroundIsolateReady();
      await NotificationService.instance.showMissedDoseCallNotification(
        Map<String, dynamic>.from(message.data),
      );
    } catch (e) {
      debugPrint('Background missed_dose_call banner skipped: $e');
    }
  } else if (action == 'sync_reminders') {
    try {
      // Ensure timezone & local notification plugin are ready in this background isolate
      await NotificationService.instance.ensureBackgroundIsolateReady();

      SupabaseClient client;
      try {
        client = Supabase.instance.client;
      } catch (_) {
        if (!SupabaseConfig.isConfigured) return;
        await Supabase.initialize(
          url: SupabaseConfig.url,
          publishableKey: SupabaseConfig.publishableKey,
        );
        client = Supabase.instance.client;
      }
      final uid = client.auth.currentUser?.id;
      if (uid != null && uid.isNotEmpty) {
        await NotificationService.instance.syncAndRescheduleReminders(uid);
      }
    } catch (e) {
      debugPrint('Background sync_reminders skipped: $e');
    }
  }

  debugPrint('FCM background message received: ${message.messageId}');
}

/// Top-level background action handler for `flutter_local_notifications`
/// (e.g., tapping the "Mark Taken" button right from the Android shade).
@pragma('vm:entry-point')
Future<void> careflowNotificationBackgroundActionHandler(
  NotificationResponse response,
) async {
  await NotificationService.handleActionResponseStatic(response);
}

class NotificationService {
  NotificationService._internal();
  static final NotificationService instance = NotificationService._internal();
  factory NotificationService() => instance;

  // 4 Android Notification Channels (keep existing `medicine_reminders` ID!)
  static const String channelId = 'medicine_reminders';
  static const String channelName = 'Medicine Reminders';
  static const String channelDescription =
      'Exact-time daily medicine alarms and private missed-dose alerts.';

  static const String appointmentsChannelId = 'appointments_queue';
  static const String appointmentsChannelName = 'Appointments & Queue';
  static const String appointmentsChannelDescription =
      'Booking updates, QR check-in confirmation, and live turn alerts.';

  static const String reportsChannelId = 'reports_records';
  static const String reportsChannelName = 'Lab Reports & Summaries';
  static const String reportsChannelDescription =
      'Lab report upload confirmations and AI plain-language summary alerts.';

  static const String clinicUpdatesChannelId = 'clinic_updates';
  static const String clinicUpdatesChannelName = 'Clinic Updates & Follow-Ups';
  static const String clinicUpdatesChannelDescription =
      'Doctor availability, OPD delays, and follow-up visit reminders.';

  static const String actionMarkTakenId = 'mark_taken';
  static const String actionCallPatientId = 'call_patient';
  static const String actionTypeMissedDoseCall = 'missed_dose_call';
  static const String medicineTrackerRoute = '/patient/medications/reminder';

  static const String _prefsScheduledIdsKey = 'careflow_scheduled_alarm_ids_v1';
  static const String _prefsAlarmIdMapKey = 'careflow_alarm_id_map_v1';
  static const String _prefsCachedRemindersKey = 'careflow_cached_reminders_v1';
  static const String _prefsPendingTakenKey = 'careflow_pending_taken_sync_v1';
  static const String _prefsPendingCallAlertKey =
      'careflow_pending_missed_dose_call_v1';
  static const String _prefsPermissionPromptKey =
      'careflow_notif_permission_prompt_done_v1';
  static const String _prefsPermissionSnoozeKey =
      'careflow_notif_permission_snoozed_until_v1';
  static const String _prefsCachedTokenKey = 'careflow_cached_fcm_token_v1';
  static const int _maxBoundedAlarmDays = 14;

  /// Existing repository preserved for backward compatibility.
  final NotificationRepository repository = NotificationRepository();
  final NotificationsRepository hubRepository = NotificationsRepository();
  final MedicationReminderRepository _reminderRepo =
      MedicationReminderRepository();
  final FlutterLocalNotificationsPlugin _localPlugin =
      FlutterLocalNotificationsPlugin();

  /// Live unread count powering every role's `NotificationBellButton`.
  final ValueNotifier<int> unreadCountNotifier = ValueNotifier<int>(0);

  /// Silent queue refresh broadcast (`{action: "refresh_queue", clinic_id: "..."}`).
  final StreamController<Map<String, dynamic>> _queueRefreshController =
      StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get onQueueRefresh =>
      _queueRefreshController.stream;

  bool _initialized = false;
  bool _localPluginReady = false;
  bool _firebaseReady = false;
  bool _tzReady = false;
  bool _permissionGranted = false;
  bool _permissionDenied = false;
  bool _exactAlarmsAllowed = true;
  String? _currentFcmToken;
  String? _currentUserRole;
  StreamSubscription<String>? _tokenRefreshSub;
  StreamSubscription<RemoteMessage>? _onMessageSub;
  StreamSubscription<RemoteMessage>? _onMessageOpenedSub;
  StreamSubscription<int>? _unreadSub;
  String? _pendingNavigationRoute;
  Object? _pendingNavigationArgs;
  Map<String, dynamic>? _pendingCallAlertData;

  bool get isFirebaseReady => _firebaseReady;
  bool get isPermissionGranted => _permissionGranted;
  bool get isPermissionDenied => _permissionDenied;
  bool get exactAlarmsAllowed => _exactAlarmsAllowed;
  String? get currentFcmToken => _currentFcmToken;

  bool get _isMobilePlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  // Backward-compatible methods for existing callers of NotificationService
  Future<List<Map<String, dynamic>>> load({String? userId}) =>
      repository.list(userId: userId);
  Future<void> markRead(String id) => repository.markRead(id);
  Future<Map<String, dynamic>> create(Map<String, dynamic> values) =>
      repository.create(values);

  /// Initializes timezone + local notification plugin safely inside a
  /// background FCM isolate so silent `sync_reminders` can schedule alarms.
  Future<void> ensureBackgroundIsolateReady() async {
    _ensureTimeZoneInitialized();
    if (!_isMobilePlatform || _localPluginReady) return;
    try {
      const androidSettings =
          AndroidInitializationSettings('@mipmap/ic_launcher');
      const darwinSettings = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      await _localPlugin.initialize(
        settings: const InitializationSettings(
          android: androidSettings,
          iOS: darwinSettings,
        ),
        onDidReceiveNotificationResponse: _onNotificationResponse,
        onDidReceiveBackgroundNotificationResponse:
            careflowNotificationBackgroundActionHandler,
      );
      final androidImpl = _localPlugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (androidImpl != null) {
        await androidImpl.createNotificationChannel(
          const AndroidNotificationChannel(
            channelId,
            channelName,
            description: channelDescription,
            importance: Importance.max,
            playSound: true,
            enableVibration: true,
            showBadge: true,
          ),
        );
      }
      _localPluginReady = true;
    } catch (e) {
      debugPrint('Background local plugin init warning: $e');
    }
  }

  /// Initializes timezone data, all 4 local notification channels, and
  /// Firebase Messaging handlers. Safe to call on Android, iOS, Web & tests.
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    _ensureTimeZoneInitialized();

    if (!_isMobilePlatform) {
      return;
    }

    // 1. Initialize flutter_local_notifications & all 4 Android channels
    try {
      const androidSettings =
          AndroidInitializationSettings('@mipmap/ic_launcher');
      const darwinSettings = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      const initSettings = InitializationSettings(
        android: androidSettings,
        iOS: darwinSettings,
      );

      await _localPlugin.initialize(
        settings: initSettings,
        onDidReceiveNotificationResponse: _onNotificationResponse,
        onDidReceiveBackgroundNotificationResponse:
            careflowNotificationBackgroundActionHandler,
      );
      _localPluginReady = true;

      final androidImpl = _localPlugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (androidImpl != null) {
        const channels = <AndroidNotificationChannel>[
          AndroidNotificationChannel(
            channelId,
            channelName,
            description: channelDescription,
            importance: Importance.max,
            playSound: true,
            enableVibration: true,
            showBadge: true,
          ),
          AndroidNotificationChannel(
            appointmentsChannelId,
            appointmentsChannelName,
            description: appointmentsChannelDescription,
            importance: Importance.high,
            playSound: true,
            enableVibration: true,
            showBadge: true,
          ),
          AndroidNotificationChannel(
            reportsChannelId,
            reportsChannelName,
            description: reportsChannelDescription,
            importance: Importance.high,
            playSound: true,
            showBadge: true,
          ),
          AndroidNotificationChannel(
            clinicUpdatesChannelId,
            clinicUpdatesChannelName,
            description: clinicUpdatesChannelDescription,
            importance: Importance.defaultImportance,
            playSound: true,
            showBadge: true,
          ),
        ];
        for (final ch in channels) {
          await androidImpl.createNotificationChannel(ch);
        }
      }

      // Handle cold-start launch triggered by tapping a local notification
      final launchDetails = await _localPlugin.getNotificationAppLaunchDetails();
      if (launchDetails?.didNotificationLaunchApp == true) {
        final resp = launchDetails!.notificationResponse;
        if (resp != null) {
          if (resp.actionId == actionMarkTakenId) {
            await _handleMarkTakenPayload(resp.payload);
          } else if (resp.actionId == actionCallPatientId) {
            await _handleCallPatientPayload(resp.payload, launchDialerNow: true);
          } else {
            await _routeFromPayloadString(resp.payload);
          }
        }
      }
    } catch (e) {
      debugPrint('Local notifications init skipped: $e');
    }

    // 2. Initialize Firebase Core + Messaging (Android uses google-services.json)
    try {
      await Firebase.initializeApp();
      _firebaseReady = true;
      FirebaseMessaging.onBackgroundMessage(careflowFirebaseBackgroundHandler);

      _onMessageSub =
          FirebaseMessaging.onMessage.listen(_handleForegroundFcmMessage);
      _onMessageOpenedSub =
          FirebaseMessaging.onMessageOpenedApp.listen(_handleFcmTap);

      final initialMsg = await FirebaseMessaging.instance.getInitialMessage();
      if (initialMsg != null) {
        await _handleFcmTap(initialMsg);
      }

      // ignore: deprecated_member_use
      _tokenRefreshSub = FirebaseMessaging.instance.onTokenRefresh.listen(
        (newToken) async {
          await _persistAndUploadToken(newToken);
        },
        onError: (Object e) {
          debugPrint('FCM onTokenRefresh error: $e');
        },
      );
    } catch (e) {
      _firebaseReady = false;
      debugPrint('Firebase Messaging init skipped: $e');
    }

    // 3. Re-schedule cached reminders immediately so alarms survive offline restarts
    await rescheduleAllFromCache();
  }

  void _ensureTimeZoneInitialized() {
    if (_tzReady) return;
    try {
      tz_data.initializeTimeZones();
      final offset = DateTime.now().timeZoneOffset;
      if (offset.inMinutes == 330) {
        tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
      } else {
        final match = tz.timeZoneDatabase.locations.values.firstWhere(
          (loc) =>
              tz.TZDateTime.now(loc).timeZoneOffset.inMinutes ==
              offset.inMinutes,
          orElse: () => tz.UTC,
        );
        tz.setLocalLocation(match);
      }
      _tzReady = true;
    } catch (e) {
      debugPrint('Timezone init warning: $e');
    }
  }

  /// Refreshes `unreadCountNotifier` from Supabase.
  Future<void> refreshUnreadCount({String? userId}) async {
    try {
      final count = await hubRepository.fetchUnreadCount(userId: userId);
      unreadCountNotifier.value = count;
    } catch (_) {}
  }

  void _watchUnreadBadge(String userId) {
    _unreadSub?.cancel();
    _unreadSub = hubRepository.watchUnreadCount(userId: userId).listen(
      (count) {
        unreadCountNotifier.value = count;
      },
      onError: (_) {},
    );
  }

  /// Runs any pending navigation or missed-dose alert sheet triggered while
  /// the navigator was mounting.
  void flushPendingNavigation() {
    final nav = careFlowNavigatorKey.currentState;
    final ctx = careFlowNavigatorKey.currentContext;
    if (nav == null) return;

    final pendingCall = _pendingCallAlertData;
    if (pendingCall != null && ctx != null) {
      _pendingCallAlertData = null;
      _presentMissedDoseAlertSheet(ctx, pendingCall);
    }

    final route = _pendingNavigationRoute;
    if (route != null) {
      final args = _pendingNavigationArgs;
      _pendingNavigationRoute = null;
      _pendingNavigationArgs = null;
      nav.pushNamed(route, arguments: args);
    }

    unawaited(_checkAndPresentStoredCallAlert());
  }

  Future<void> _checkAndPresentStoredCallAlert() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsPendingCallAlertKey);
      if (raw == null || raw.isEmpty) return;
      await prefs.remove(_prefsPendingCallAlertKey);
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final data = Map<String, dynamic>.from(decoded);
        final ctx = careFlowNavigatorKey.currentContext;
        if (ctx != null && ctx.mounted) {
          _presentMissedDoseAlertSheet(ctx, data);
        }
      }
    } catch (_) {}
  }

  void _presentMissedDoseAlertSheet(
    BuildContext context,
    Map<String, dynamic> data,
  ) {
    final patientName =
        (data['patient_name'] ?? data['patient_first_name'] ?? 'Family member')
            .toString();
    final patientPhone = (data['patient_phone'] ?? '').toString();
    final schedLabel = (data['scheduled_time'] ?? '').toString();
    final relMessage = (data['relationship_message'] ??
            data['body'] ??
            PhoneUtils.formatMissedDoseRelationshipCopy(
              patientName: patientName,
              scheduledTimeLabel: schedLabel,
            ))
        .toString();

    showCaretakerMissedDoseAlertSheet(
      context,
      patientName: patientName,
      patientPhone: patientPhone,
      scheduledTimeLabel: schedLabel,
      relationshipMessage: relMessage,
    );
  }

  /// Launches the Android/iOS pre-filled phone dialer (`ACTION_DIAL`).
  static Future<bool> launchPhoneDialer(String phone) async {
    final cleaned = PhoneUtils.sanitizeForDialer(phone);
    if (cleaned.isEmpty) return false;
    final uri = Uri(scheme: 'tel', path: cleaned);
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  /// Renders a high-priority caretaker missed-dose notification with an
  /// interactive **`Call Now`** Android action button (works in foreground,
  /// background, and killed state via data-only FCM).
  Future<void> showMissedDoseCallNotification(
    Map<String, dynamic> data,
  ) async {
    if (!_isMobilePlatform) return;
    await ensureBackgroundIsolateReady();

    final title = (data['title'] ?? 'CareFlow Alert — Missed Dose').toString();
    final body = (data['body'] ??
            data['relationship_message'] ??
            PhoneUtils.formatMissedDoseRelationshipCopy(
              patientName: (data['patient_name'] ?? 'Family member').toString(),
              scheduledTimeLabel: (data['scheduled_time'] ?? '').toString(),
            ))
        .toString();
    final notifIdStr =
        (data['notification_id'] ?? data['log_id'] ?? '').toString();
    final rawHash =
        (notifIdStr.isNotEmpty ? notifIdStr : DateTime.now().millisecondsSinceEpoch.toString())
                .hashCode &
            0x7FFFFFFF;
    final localId = rawHash == 0 ? 777 : rawHash;

    try {
      await _localPlugin.show(
        id: localId,
        title: title,
        body: body,
        notificationDetails: _buildDetailsForChannel(
          targetChannelId: channelId,
          withCallAction: true,
        ),
        payload: jsonEncode({
          ...data,
          'action_type': actionTypeMissedDoseCall,
        }),
      );
    } catch (e) {
      debugPrint('showMissedDoseCallNotification error: $e');
    }
  }

  void _queueOrNavigate(String route, {Object? arguments}) {
    final nav = careFlowNavigatorKey.currentState;
    if (nav != null) {
      nav.pushNamed(route, arguments: arguments);
    } else {
      _pendingNavigationRoute = route;
      _pendingNavigationArgs = arguments;
    }
  }

  /// Returns true if the onboarding notification permission card should be shown.
  Future<bool> shouldShowPermissionCard() async {
    if (!_isMobilePlatform) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final done = prefs.getBool(_prefsPermissionPromptKey) ?? false;
      if (done && _permissionGranted && _exactAlarmsAllowed) return false;

      final snoozedUntilMs = prefs.getInt(_prefsPermissionSnoozeKey) ?? 0;
      if (snoozedUntilMs > DateTime.now().millisecondsSinceEpoch) {
        return false;
      }

      // Check current OS exact alarm status on Android 13+
      await refreshAlarmPermissionStatus();
      if (_permissionGranted && _exactAlarmsAllowed) return false;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> snoozePermissionCard({
    Duration duration = const Duration(days: 3),
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        _prefsPermissionSnoozeKey,
        DateTime.now().add(duration).millisecondsSinceEpoch,
      );
    } catch (_) {}
  }

  Future<void> dismissPermissionCard() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefsPermissionPromptKey, true);
    } catch (_) {}
  }

  Future<void> refreshAlarmPermissionStatus() async {
    if (!_isMobilePlatform) return;
    try {
      final androidImpl = _localPlugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (androidImpl != null) {
        final notifEnabled = await androidImpl.areNotificationsEnabled();
        if (notifEnabled != null) {
          _permissionGranted = notifEnabled;
          _permissionDenied = !notifEnabled;
        }
        try {
          final canExact = await androidImpl.canScheduleExactNotifications();
          if (canExact != null) {
            _exactAlarmsAllowed = canExact;
          }
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// Opens Android exact-alarm or notification permission screen cleanly.
  Future<void> openNotificationOrAlarmSettings() async {
    if (!_isMobilePlatform) return;
    try {
      final androidImpl = _localPlugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (androidImpl != null) {
        if (!_exactAlarmsAllowed) {
          await androidImpl.requestExactAlarmsPermission();
        } else {
          await androidImpl.requestNotificationsPermission();
        }
      }
    } catch (_) {}
    await refreshAlarmPermissionStatus();
  }

  /// Requests Android 13+ notification, exact alarm, and FCM permissions gracefully.
  Future<bool> requestPermissions({bool userInitiated = false}) async {
    if (!_isMobilePlatform) return false;

    bool granted = false;
    try {
      final androidImpl = _localPlugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (androidImpl != null) {
        final notifOk = await androidImpl.requestNotificationsPermission();
        granted = notifOk ?? true;
        try {
          final canExact = await androidImpl.canScheduleExactNotifications();
          _exactAlarmsAllowed = canExact ?? true;
          if (!_exactAlarmsAllowed && (userInitiated || granted)) {
            await androidImpl.requestExactAlarmsPermission();
            _exactAlarmsAllowed =
                (await androidImpl.canScheduleExactNotifications()) ??
                    _exactAlarmsAllowed;
          }
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('Android notification permission error: $e');
    }

    if (_firebaseReady) {
      try {
        final settings = await FirebaseMessaging.instance.requestPermission(
          alert: true,
          badge: true,
          sound: true,
          provisional: false,
        );
        if (settings.authorizationStatus == AuthorizationStatus.authorized ||
            settings.authorizationStatus == AuthorizationStatus.provisional) {
          granted = true;
        } else if (settings.authorizationStatus == AuthorizationStatus.denied) {
          granted = false;
        }
      } catch (e) {
        debugPrint('FCM permission request skipped: $e');
      }
    }

    _permissionGranted = granted;
    _permissionDenied = !granted;
    // Only mark permanently dismissed when actually granted!
    if (granted) {
      await dismissPermissionCard();
    }
    return granted;
  }

  /// Syncs FCM token, unread badge, offline Mark Taken taps, and reschedules all
  /// active medicine alarms after app launch or login.
  Future<void> onUserAuthenticated(String userId) async {
    await initialize();
    await flushPendingOfflineTakenLogs();

    try {
      final prof = await Supabase.instance.client
          .from('profiles')
          .select('role')
          .eq('id', userId)
          .maybeSingle();
      _currentUserRole = prof?['role']?.toString().trim().toLowerCase();
    } catch (_) {}

    await refreshUnreadCount(userId: userId);
    _watchUnreadBadge(userId);

    if (_isMobilePlatform) {
      await requestPermissions(userInitiated: false);
      if (_firebaseReady) {
        try {
          // ignore: deprecated_member_use
          final token = await FirebaseMessaging.instance.getToken();
          if (token != null && token.isNotEmpty) {
            await _persistAndUploadToken(token);
          }
        } catch (e) {
          debugPrint('FCM getToken skipped: $e');
        }
      }
    }

    await syncAndRescheduleReminders(userId);
  }

  Future<void> _persistAndUploadToken(String token) async {
    final clean = token.trim();
    if (clean.isEmpty) return;
    _currentFcmToken = clean;
    await PushNotificationService().registerDeviceToken(clean);

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsCachedTokenKey, clean);
    } catch (_) {}

    try {
      final platform =
          defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';
      await _reminderRepo.upsertFcmToken(clean, devicePlatform: platform);
    } catch (e) {
      debugPrint('Upload FCM token skipped: $e');
    }
  }

  /// Removes this device's FCM token from `user_fcm_tokens`, cancels local
  /// alarms, and clears badge state. MUST run right before `auth.signOut()`.
  Future<void> clearCurrentDeviceToken() async {
    String? token = _currentFcmToken;
    if (token == null || token.isEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        token = prefs.getString(_prefsCachedTokenKey);
      } catch (_) {}
    }

    if (token != null && token.isNotEmpty) {
      try {
        await _reminderRepo.deleteFcmToken(token);
      } catch (_) {}
    }

    await _unreadSub?.cancel();
    _unreadSub = null;
    unreadCountNotifier.value = 0;
    _currentFcmToken = null;
    _currentUserRole = null;
    await PushNotificationService().deactivateDeviceToken();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsCachedTokenKey);
      await prefs.remove(_prefsCachedRemindersKey);
    } catch (_) {}

    await cancelAllScheduledReminders();
  }

  /// Loads active reminders from Supabase, caches them offline, ensures today's
  /// `medication_dose_logs` rows exist, and schedules exact daily alarms.
  Future<void> syncAndRescheduleReminders(String patientId) async {
    if (patientId.isEmpty) return;
    try {
      final reminders = await _reminderRepo.listReminders(
        patientId: patientId,
        activeOnly: false,
      );
      await _reminderRepo.generateDoseLogs(daysAhead: 1);
      await cacheAndRescheduleReminders(reminders);
    } catch (e) {
      debugPrint('Reminder sync skipped: $e');
      await rescheduleAllFromCache();
    }
  }

  /// Computes bounded future local alarm dates for [reminder] and [hhmm].
  /// - When `endDate == null` (ongoing): returns a single `repeating: true` slot.
  /// - When `endDate != null`: returns up to [maxDays] one-shot dates capped at `endDate`
  ///   so alarms automatically stop after the prescribed course finishes.
  static List<({DateTime date, bool repeating})> computeAlarmDatesForReminder({
    required MedicationReminder reminder,
    required String hhmm,
    DateTime? nowOverride,
    int maxDays = _maxBoundedAlarmDays,
  }) {
    final now = nowOverride ?? DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final parsed = MedicationReminder.parseHhmm(hhmm);

    final startDay = DateTime(
      reminder.startDate.year,
      reminder.startDate.month,
      reminder.startDate.day,
    );
    var firstDay = today.isBefore(startDay) ? startDay : today;
    var firstOccurrence = DateTime(
      firstDay.year,
      firstDay.month,
      firstDay.day,
      parsed.hour,
      parsed.minute,
    );
    if (!firstOccurrence.isAfter(now)) {
      firstDay = firstDay.add(const Duration(days: 1));
    }

    if (reminder.endDate == null) {
      return [(date: firstDay, repeating: true)];
    }

    final endDay = DateTime(
      reminder.endDate!.year,
      reminder.endDate!.month,
      reminder.endDate!.day,
    );
    if (firstDay.isAfter(endDay)) {
      return const [];
    }

    final out = <({DateTime date, bool repeating})>[];
    var cursor = firstDay;
    while (!cursor.isAfter(endDay) && out.length < maxDays) {
      out.add((date: cursor, repeating: false));
      cursor = cursor.add(const Duration(days: 1));
    }
    return out;
  }

  /// Resolves the intended dose `scheduled_at` from a local notification payload.
  /// Uses explicit `scheduled_date` (`YYYY-MM-DD`) when present; otherwise picks
  /// the most recent past occurrence so tapping `Mark Taken` after midnight on an
  /// 11:30 PM alarm marks yesterday's dose rather than tomorrow's.
  static DateTime resolveAlarmScheduledAt(
    Map<String, dynamic> data, {
    DateTime? nowOverride,
  }) {
    final now = nowOverride ?? DateTime.now();
    final hhmm = (data['time_hhmm'] ?? '').toString().trim();
    if (hhmm.isEmpty) return now;

    final parsed = MedicationReminder.parseHhmm(hhmm);
    final rawDate = (data['scheduled_date'] ?? '').toString().trim();
    if (rawDate.isNotEmpty) {
      final parsedDate = DateTime.tryParse(rawDate);
      if (parsedDate != null) {
        return DateTime(
          parsedDate.year,
          parsedDate.month,
          parsedDate.day,
          parsed.hour,
          parsed.minute,
        );
      }
    }

    var candidate = DateTime(
      now.year,
      now.month,
      now.day,
      parsed.hour,
      parsed.minute,
    );
    // If alarm time is still ahead of `now` (e.g., 23:30 tapped at 00:15), use yesterday.
    if (candidate.isAfter(now.add(const Duration(minutes: 5)))) {
      candidate = candidate.subtract(const Duration(days: 1));
    }
    return candidate;
  }

  /// Persists [reminders] locally for offline boot recovery and replaces all
  /// scheduled local alarms with the active, non-deleted subset.
  Future<void> cacheAndRescheduleReminders(
    List<MedicationReminder> reminders,
  ) async {
    final liveReminders = reminders.where((r) => !r.isDeleted).toList();
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonList = liveReminders.map((r) => r.toJson()).toList();
      await prefs.setString(_prefsCachedRemindersKey, jsonEncode(jsonList));
    } catch (_) {}

    if (!_isMobilePlatform) return;
    _ensureTimeZoneInitialized();
    await refreshAlarmPermissionStatus();
    await cancelAllScheduledReminders();

    final idMap = await _loadAlarmIdMap();
    final nextIdMap = <String, int>{};
    var nextSeq = idMap.values.fold<int>(
          1000,
          (maxVal, v) => v > maxVal ? v : maxVal,
        ) +
        1;
    final scheduledIds = <String>[];
    final today = DateTime.now();
    final todayDate = DateTime(today.year, today.month, today.day);

    int allocateId(String key) {
      final existing = idMap[key];
      if (existing != null && existing > 0) {
        nextIdMap[key] = existing;
        return existing;
      }
      final allocated = nextSeq++;
      nextIdMap[key] = allocated;
      return allocated;
    }

    for (final rem in liveReminders) {
      if (!rem.isActive) continue;
      if (rem.endDate != null) {
        final endDay = DateTime(
          rem.endDate!.year,
          rem.endDate!.month,
          rem.endDate!.day,
        );
        if (endDay.isBefore(todayDate)) continue;
      }

      for (final hhmm in rem.reminderTimes) {
        final slots = computeAlarmDatesForReminder(
          reminder: rem,
          hhmm: hhmm,
          nowOverride: today,
        );
        for (final slot in slots) {
          final dateIso = MedicationReminder.formatDateIso(slot.date);
          final key = slot.repeating
              ? '${rem.id}|$hhmm|repeat'
              : '${rem.id}|$hhmm|$dateIso';
          final id = allocateId(key);
          await _scheduleReminderAlarmOccurrence(
            notificationId: id,
            reminder: rem,
            hhmm: hhmm,
            targetDate: slot.date,
            repeatingDaily: slot.repeating,
          );
          scheduledIds.add(id.toString());
        }
      }
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefsScheduledIdsKey, scheduledIds);
      await prefs.setString(_prefsAlarmIdMapKey, jsonEncode(nextIdMap));
    } catch (_) {}
  }

  Future<Map<String, int>> _loadAlarmIdMap() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsAlarmIdMapKey);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final out = <String, int>{};
      decoded.forEach((k, v) {
        if (k is String && v is num && v.toInt() > 0) {
          out[k] = v.toInt();
        }
      });
      return out;
    } catch (_) {
      return {};
    }
  }

  /// Merges a single offline reminder into the local cache and reschedules
  /// alarms without wiping previously cached reminders.
  Future<void> upsertCachedReminderAndReschedule(
    MedicationReminder reminder,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsCachedRemindersKey);
      final list = <MedicationReminder>[];
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final m in decoded.whereType<Map>()) {
            final parsed =
                MedicationReminder.fromJson(Map<String, dynamic>.from(m));
            if (parsed.id != reminder.id) list.add(parsed);
          }
        }
      }
      list.add(reminder);
      await cacheAndRescheduleReminders(list);
    } catch (_) {}
  }

  Future<void> rescheduleAllFromCache() async {
    if (!_isMobilePlatform) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsCachedRemindersKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final reminders = decoded
          .whereType<Map>()
          .map((m) => MedicationReminder.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      await cacheAndRescheduleReminders(reminders);
    } catch (e) {
      debugPrint('Offline reminder reschedule warning: $e');
    }
  }

  /// Removes a deleted reminder from SharedPreferences cache AND cancels its
  /// scheduled OS alarms so it never resurfaces after app restart/reboot.
  Future<void> removeCachedReminderAndCancelAlarms(
    MedicationReminder reminder,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsCachedRemindersKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          final remaining = decoded
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .where((m) => (m['id'] ?? '').toString() != reminder.id)
              .toList();
          await prefs.setString(_prefsCachedRemindersKey, jsonEncode(remaining));
        }
      }
    } catch (_) {}
    await cancelReminderAlarms(reminder);
  }

  /// Updates a reminder's active/paused state inside SharedPreferences cache
  /// AND cancels or reschedules its local alarms immediately.
  Future<void> setCachedReminderActiveAndSyncAlarms(
    MedicationReminder reminder,
    bool isActive,
  ) async {
    final nowUtc = DateTime.now().toUtc();
    final updated = reminder.copyWith(
      isActive: isActive,
      pausedAt: isActive ? null : nowUtc,
      clearPausedAt: isActive,
      resumedAt: isActive ? nowUtc : null,
      clearRemovedAt: isActive,
    );
    await upsertCachedReminderAndReschedule(updated);
    if (!isActive) {
      await cancelReminderAlarms(reminder);
    }
  }

  Future<void> cancelReminderAlarms(MedicationReminder reminder) async {
    if (!_isMobilePlatform) return;
    final idMap = await _loadAlarmIdMap();
    final prefix = '${reminder.id}|';
    final remaining = <String, int>{};
    final removedIds = <String>{};
    for (final entry in idMap.entries) {
      if (entry.key.startsWith(prefix)) {
        removedIds.add(entry.value.toString());
        try {
          await _localPlugin.cancel(id: entry.value);
        } catch (_) {}
      } else {
        remaining[entry.key] = entry.value;
      }
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsAlarmIdMapKey, jsonEncode(remaining));
      if (removedIds.isNotEmpty) {
        final scheduled = prefs.getStringList(_prefsScheduledIdsKey) ?? const [];
        await prefs.setStringList(
          _prefsScheduledIdsKey,
          scheduled.where((id) => !removedIds.contains(id)).toList(),
        );
      }
    } catch (_) {}
  }

  Future<void> cancelAllScheduledReminders() async {
    if (!_isMobilePlatform) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final ids = prefs.getStringList(_prefsScheduledIdsKey) ?? const [];
      for (final raw in ids) {
        final id = int.tryParse(raw);
        if (id != null) {
          try {
            await _localPlugin.cancel(id: id);
          } catch (_) {}
        }
      }
      await prefs.setStringList(_prefsScheduledIdsKey, const []);
    } catch (_) {}
  }

  Future<void> _scheduleReminderAlarmOccurrence({
    required int notificationId,
    required MedicationReminder reminder,
    required String hhmm,
    required DateTime targetDate,
    required bool repeatingDaily,
  }) async {
    _ensureTimeZoneInitialized();
    final parsed = MedicationReminder.parseHhmm(hhmm);
    final time12h = MedicationReminder.formatTime12h(hhmm);
    final dateIso = MedicationReminder.formatDateIso(targetDate);

    final scheduled = tz.TZDateTime(
      tz.local,
      targetDate.year,
      targetDate.month,
      targetDate.day,
      parsed.hour,
      parsed.minute,
    );

    final payload = jsonEncode({
      'type': 'medicine_alarm',
      'target_screen': 'medicine_tracker',
      'route': medicineTrackerRoute,
      'reminder_id': reminder.id,
      'patient_id': reminder.patientId,
      'medicine_name': reminder.medicineName,
      'dosage': reminder.dosage,
      'meal_instruction': reminder.mealInstruction,
      'time_hhmm': hhmm,
      'scheduled_date': dateIso,
    });

    final details = _buildDetailsForChannel(
      targetChannelId: channelId,
      withMarkTakenAction: true,
    );

    final mode = _exactAlarmsAllowed
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;

    try {
      await _localPlugin.zonedSchedule(
        id: notificationId,
        title: formatAlarmTitle(time12h),
        body: formatAlarmBody(
          dosage: reminder.dosage,
          mealInstruction: reminder.mealInstruction,
        ),
        scheduledDate: scheduled,
        notificationDetails: details,
        androidScheduleMode: mode,
        matchDateTimeComponents:
            repeatingDaily ? DateTimeComponents.time : null,
        payload: payload,
      );
    } catch (e) {
      debugPrint('Exact alarm fallback to inexact for $hhmm: $e');
      try {
        await _localPlugin.zonedSchedule(
          id: notificationId,
          title: formatAlarmTitle(time12h),
          body: formatAlarmBody(
            dosage: reminder.dosage,
            mealInstruction: reminder.mealInstruction,
          ),
          scheduledDate: scheduled,
          notificationDetails: details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          matchDateTimeComponents:
              repeatingDaily ? DateTimeComponents.time : null,
          payload: payload,
        );
      } catch (err) {
        debugPrint('Could not schedule local reminder: $err');
      }
    }
  }

  /// Privacy-first title for exact-time local alarms (matches spec).
  static String formatAlarmTitle(String formattedTime12h) {
    return '\u{1F48A} Medicine Reminder \u2014 $formattedTime12h';
  }

  /// Privacy-first body for exact-time local alarms (no diagnosis or medicine name).
  static String formatAlarmBody({
    String? dosage,
    String mealInstruction = 'After food',
  }) {
    final lowerDose = (dosage ?? '').toLowerCase();
    final form = (lowerDose.contains('ml') ||
            lowerDose.contains('syrup') ||
            lowerDose.contains('drop') ||
            lowerDose.contains('puff'))
        ? 'dose'
        : 'tablet';
    final meal = mealInstruction.trim().isEmpty
        ? 'after food'
        : mealInstruction.trim().toLowerCase();
    return 'Time for your $form ($meal). Tap to mark as taken.';
  }

  NotificationDetails _buildDetailsForChannel({
    required String targetChannelId,
    bool withMarkTakenAction = false,
    bool withCallAction = false,
  }) {
    String name = channelName;
    String desc = channelDescription;
    Importance imp = Importance.max;
    Priority prio = Priority.max;
    bool vibrate = true;

    switch (targetChannelId) {
      case appointmentsChannelId:
        name = appointmentsChannelName;
        desc = appointmentsChannelDescription;
        imp = Importance.high;
        prio = Priority.high;
        vibrate = true;
        break;
      case reportsChannelId:
        name = reportsChannelName;
        desc = reportsChannelDescription;
        imp = Importance.high;
        prio = Priority.high;
        vibrate = false;
        break;
      case clinicUpdatesChannelId:
        name = clinicUpdatesChannelName;
        desc = clinicUpdatesChannelDescription;
        imp = Importance.defaultImportance;
        prio = Priority.defaultPriority;
        vibrate = false;
        break;
      case channelId:
      default:
        name = channelName;
        desc = channelDescription;
        imp = Importance.max;
        prio = Priority.max;
        vibrate = true;
        break;
    }

    final androidDetails = AndroidNotificationDetails(
      targetChannelId,
      name,
      channelDescription: desc,
      importance: imp,
      priority: prio,
      playSound: true,
      enableVibration: vibrate,
      visibility: NotificationVisibility.private,
      category: targetChannelId == channelId
          ? AndroidNotificationCategory.reminder
          : AndroidNotificationCategory.status,
      actions: withCallAction
          ? const <AndroidNotificationAction>[
              AndroidNotificationAction(
                actionCallPatientId,
                'Call Now',
                showsUserInterface: true,
                cancelNotification: false,
              ),
            ]
          : (withMarkTakenAction
              ? const <AndroidNotificationAction>[
                  AndroidNotificationAction(
                    actionMarkTakenId,
                    'Mark Taken',
                    showsUserInterface: false,
                    cancelNotification: true,
                  ),
                ]
              : const <AndroidNotificationAction>[]),
    );

    return NotificationDetails(
      android: androidDetails,
      iOS: const DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      ),
    );
  }

  Future<void> _handleForegroundFcmMessage(RemoteMessage message) async {
    final data = Map<String, dynamic>.from(message.data);
    final silentAction = (data['action'] ?? '').toString().trim();
    final actionType = (data['action_type'] ?? '').toString().trim();

    if (silentAction == 'sync_reminders') {
      try {
        final uid = Supabase.instance.client.auth.currentUser?.id;
        if (uid != null && uid.isNotEmpty) {
          unawaited(syncAndRescheduleReminders(uid));
        }
      } catch (_) {}
    } else if (silentAction == 'refresh_queue') {
      _queueRefreshController.add(data);
    }

    if (actionType == actionTypeMissedDoseCall) {
      final title =
          (message.notification?.title ?? data['title'] ?? 'CareFlow Alert')
              .toString();
      final body = (message.notification?.body ??
              data['body'] ??
              data['relationship_message'] ??
              '')
          .toString();
      PushNotificationService().showLocal(
        title: title,
        body: body,
        type: 'medicine_emergency',
        doseId: data['log_id']?.toString(),
        payload: data,
      );
      unawaited(refreshUnreadCount());
      await showMissedDoseCallNotification({
        ...data,
        'title': title,
        'body': body,
      });
      return;
    }

    // Data-only silent messages don't pop up a duplicate banner
    final notif = message.notification;
    if (notif == null && data['title'] == null) {
      return;
    }

    final title = notif?.title ?? data['title']?.toString() ?? 'CareFlow Update';
    final body = notif?.body ?? data['body']?.toString() ?? '';
    final type = data['type']?.toString() ?? 'general';
    final category = data['category']?.toString() ??
        CareFlowNotification.inferCategoryForType(type);
    final targetChannelId = data['channel_id']?.toString() ??
        CareFlowNotification.channelIdForCategory(category);
    final notifIdStr = data['notification_id']?.toString();

    PushNotificationService().showLocal(
      title: title,
      body: body,
      type: type,
      doseId: data['log_id']?.toString(),
      payload: data,
    );

    unawaited(refreshUnreadCount());

    if (!_isMobilePlatform) return;

    final localId =
        (notifIdStr ?? DateTime.now().millisecondsSinceEpoch.toString())
            .hashCode &
            0x7FFFFFFF;
    try {
      await _localPlugin.show(
        id: localId == 0 ? 1 : localId,
        title: title,
        body: body,
        notificationDetails: _buildDetailsForChannel(
          targetChannelId: targetChannelId,
        ),
        payload: jsonEncode(data),
      );
    } catch (e) {
      debugPrint('Foreground FCM banner error: $e');
    }
  }

  Future<void> _handleFcmTap(RemoteMessage message) async {
    await _routeFromDataMap(Map<String, dynamic>.from(message.data));
  }

  Future<void> _onNotificationResponse(NotificationResponse response) async {
    if (response.actionId == actionMarkTakenId) {
      await _handleMarkTakenPayload(response.payload);
      return;
    }
    if (response.actionId == actionCallPatientId) {
      await _handleCallPatientPayload(response.payload, launchDialerNow: true);
      return;
    }
    await _routeFromPayloadString(response.payload);
  }

  Future<void> _routeFromPayloadString(String? rawPayload) async {
    if (rawPayload == null || rawPayload.isEmpty) {
      _queueOrNavigate(medicineTrackerRoute);
      return;
    }
    try {
      final decoded = jsonDecode(rawPayload);
      if (decoded is Map) {
        await _routeFromDataMap(Map<String, dynamic>.from(decoded));
        return;
      }
    } catch (_) {}
    _queueOrNavigate(medicineTrackerRoute);
  }

  Future<void> _routeFromDataMap(Map<String, dynamic> data) async {
    final notifId = (data['notification_id'] ?? '').toString().trim();
    if (notifId.isNotEmpty) {
      unawaited(
        hubRepository.markRead(notifId).then((_) => refreshUnreadCount()),
      );
    }

    final explicitRoute = (data['route'] ?? '').toString().trim();
    final targetScreen = (data['target_screen'] ?? '').toString().trim();
    final type = (data['type'] ?? '').toString().trim();
    final resolvedRoute = targetScreen.isNotEmpty
        ? CareFlowNotification.resolveDeepLinkRoute(
            targetScreen: targetScreen,
            type: type,
            role: _currentUserRole,
          )
        : (explicitRoute.isNotEmpty
            ? explicitRoute
            : CareFlowNotification.resolveDeepLinkRoute(
                targetScreen: '',
                type: type,
                role: _currentUserRole,
              ));

    final targetId = (data['target_id'] ?? '').toString().trim();
    final depId = (data['dependent_patient_id'] ?? '').toString().trim();
    final actionType = (data['action_type'] ?? '').toString().trim();

    if (actionType == actionTypeMissedDoseCall) {
      final ctx = careFlowNavigatorKey.currentContext;
      if (ctx != null && ctx.mounted) {
        _presentMissedDoseAlertSheet(ctx, data);
      } else {
        _pendingCallAlertData = Map<String, dynamic>.from(data);
        _queueOrNavigate(resolvedRoute);
      }
      return;
    }

    final args = <String, dynamic>{
      if (targetId.isNotEmpty) 'target_id': targetId,
      if (depId.isNotEmpty) 'dependent_patient_id': depId,
      if (data['clinic_id'] != null) 'clinic_id': data['clinic_id'].toString(),
    };

    _queueOrNavigate(
      resolvedRoute,
      arguments: args.isNotEmpty ? args : null,
    );
  }

  static Future<void> handleActionResponseStatic(
    NotificationResponse response,
  ) async {
    if (response.actionId == actionMarkTakenId) {
      await _handleMarkTakenPayload(response.payload);
      return;
    }
    if (response.actionId == actionCallPatientId) {
      await _handleCallPatientPayload(response.payload, launchDialerNow: true);
      return;
    }
  }

  static Future<void> _handleCallPatientPayload(
    String? rawPayload, {
    required bool launchDialerNow,
  }) async {
    if (rawPayload == null || rawPayload.isEmpty) return;
    Map<String, dynamic> data;
    try {
      final decoded = jsonDecode(rawPayload);
      if (decoded is! Map) return;
      data = Map<String, dynamic>.from(decoded);
    } catch (_) {
      return;
    }

    final patientPhone = (data['patient_phone'] ?? '').toString();
    if (launchDialerNow && patientPhone.trim().isNotEmpty) {
      await launchPhoneDialer(patientPhone);
    }

    // Also persist so the Caretaker Missed-Dose Alert sheet shows immediately
    // when CareFlow finishes launching (or directly if already foregrounded).
    final ctx = careFlowNavigatorKey.currentContext;
    if (ctx != null && ctx.mounted) {
      instance._presentMissedDoseAlertSheet(ctx, data);
    } else {
      instance._pendingCallAlertData = data;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_prefsPendingCallAlertKey, jsonEncode(data));
      } catch (_) {}
    }
  }

  static Future<void> _handleMarkTakenPayload(String? rawPayload) async {
    if (rawPayload == null || rawPayload.isEmpty) return;
    Map<String, dynamic> data;
    try {
      final decoded = jsonDecode(rawPayload);
      if (decoded is! Map) return;
      data = Map<String, dynamic>.from(decoded);
    } catch (_) {
      return;
    }

    final reminderId = data['reminder_id']?.toString();
    final patientId = data['patient_id']?.toString() ?? '';
    final medicineName = (data['medicine_name'] ?? 'Medicine').toString();
    final dosage = data['dosage']?.toString();
    final meal = data['meal_instruction']?.toString();
    final scheduledAt = resolveAlarmScheduledAt(data);

    bool synced = false;
    try {
      SupabaseClient client;
      try {
        client = Supabase.instance.client;
      } catch (_) {
        if (!SupabaseConfig.isConfigured) rethrow;
        await Supabase.initialize(
          url: SupabaseConfig.url,
          publishableKey: SupabaseConfig.publishableKey,
        );
        client = Supabase.instance.client;
      }

      if (client.auth.currentUser != null && patientId.isNotEmpty) {
        await MedicationReminderRepository().markDoseTaken(
          reminderId: reminderId,
          patientId: patientId,
          medicineName: medicineName,
          dosage: dosage,
          mealInstruction: meal,
          scheduledAt: scheduledAt,
        );
        synced = true;
      }
    } catch (e) {
      debugPrint('Background Mark Taken queued offline: $e');
    }

    if (!synced) {
      await _enqueueOfflineTakenLog({
        'reminder_id': reminderId,
        'patient_id': patientId,
        'medicine_name': medicineName,
        'dosage': dosage,
        'meal_instruction': meal,
        'scheduled_at': scheduledAt.toUtc().toIso8601String(),
      });
    }
  }

  static Future<void> _enqueueOfflineTakenLog(Map<String, dynamic> item) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = prefs.getStringList(_prefsPendingTakenKey) ?? [];
      existing.add(jsonEncode(item));
      await prefs.setStringList(_prefsPendingTakenKey, existing);
    } catch (_) {}
  }

  Future<void> flushPendingOfflineTakenLogs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final pending = prefs.getStringList(_prefsPendingTakenKey) ?? const [];
      if (pending.isEmpty) return;

      final remaining = <String>[];
      for (final raw in pending) {
        try {
          final m = Map<String, dynamic>.from(jsonDecode(raw) as Map);
          await _reminderRepo.markDoseTaken(
            reminderId: m['reminder_id']?.toString(),
            patientId: (m['patient_id'] ?? '').toString(),
            medicineName: (m['medicine_name'] ?? 'Medicine').toString(),
            dosage: m['dosage']?.toString(),
            mealInstruction: m['meal_instruction']?.toString(),
            scheduledAt: DateTime.tryParse(m['scheduled_at']?.toString() ?? ''),
          );
        } catch (_) {
          remaining.add(raw);
        }
      }
      await prefs.setStringList(_prefsPendingTakenKey, remaining);
    } catch (_) {}
  }

  Future<void> dispose() async {
    await _tokenRefreshSub?.cancel();
    await _onMessageSub?.cancel();
    await _onMessageOpenedSub?.cancel();
    await _unreadSub?.cancel();
    await _queueRefreshController.close();
  }
}
