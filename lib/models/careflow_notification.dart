import 'package:flutter/foundation.dart';

/// Unified model for rows in `public.notifications` (all 12 CareFlow types).
@immutable
class CareFlowNotification {
  final String id;
  final String userId;
  final String? dependentPatientId;
  final String type;
  final String category;
  final String title;
  final String body;
  final String targetScreen;
  final String? targetId;
  final Map<String, dynamic> dataPayload;
  final bool isRead;
  final DateTime? readAt;
  final String deliveryStatus;
  final DateTime? scheduledFor;
  final DateTime? sentAt;
  final DateTime createdAt;

  const CareFlowNotification({
    required this.id,
    required this.userId,
    this.dependentPatientId,
    required this.type,
    required this.category,
    required this.title,
    required this.body,
    required this.targetScreen,
    this.targetId,
    this.dataPayload = const {},
    this.isRead = false,
    this.readAt,
    this.deliveryStatus = 'pending',
    this.scheduledFor,
    this.sentAt,
    required this.createdAt,
  });

  factory CareFlowNotification.fromJson(Map<String, dynamic> json) {
    final rawType = (json['type'] ?? 'general').toString().trim().toLowerCase();
    final rawCategory = (json['category'] ?? '').toString().trim().toLowerCase();
    final inferredCategory =
        rawCategory.isNotEmpty ? rawCategory : inferCategoryForType(rawType);
    final rawTarget =
        (json['target_screen'] ?? '').toString().trim().toLowerCase();
    final rawPayload = json['data_payload'];
    final payload = rawPayload is Map
        ? Map<String, dynamic>.from(rawPayload)
        : <String, dynamic>{};

    return CareFlowNotification(
      id: (json['id'] ?? '').toString(),
      userId: (json['user_id'] ?? '').toString(),
      dependentPatientId: json['dependent_patient_id']?.toString(),
      type: rawType,
      category: inferredCategory,
      title: (json['title'] ?? 'CareFlow Update').toString(),
      body: (json['body'] ?? json['message'] ?? '').toString(),
      targetScreen: rawTarget.isNotEmpty
          ? rawTarget
          : inferTargetScreenForType(rawType),
      targetId: (json['target_id'] ?? json['reference_id'] ?? json['dose_id'])
          ?.toString(),
      dataPayload: payload,
      isRead: json['is_read'] == true,
      readAt: DateTime.tryParse(json['read_at']?.toString() ?? '')?.toLocal(),
      deliveryStatus: (json['delivery_status'] ?? 'sent').toString(),
      scheduledFor:
          DateTime.tryParse(json['scheduled_for']?.toString() ?? '')?.toLocal(),
      sentAt: DateTime.tryParse(json['sent_at']?.toString() ?? '')?.toLocal(),
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }

  CareFlowNotification copyWith({bool? isRead, DateTime? readAt}) {
    return CareFlowNotification(
      id: id,
      userId: userId,
      dependentPatientId: dependentPatientId,
      type: type,
      category: category,
      title: title,
      body: body,
      targetScreen: targetScreen,
      targetId: targetId,
      dataPayload: dataPayload,
      isRead: isRead ?? this.isRead,
      readAt: readAt ?? this.readAt,
      deliveryStatus: deliveryStatus,
      scheduledFor: scheduledFor,
      sentAt: sentAt,
      createdAt: createdAt,
    );
  }

  bool get isToday => isTodayLocal(createdAt);

  /// Matches the Inbox filter chips: `All`, `Medicines`, `Visits & Queue`,
  /// `Reports`, `Updates`.
  bool matchesFilter(String filter) {
    switch (filter) {
      case 'Medicines':
        return category == 'medicine_reminders';
      case 'Visits & Queue':
        return category == 'appointments_queue';
      case 'Reports':
        return category == 'reports_records';
      case 'Updates':
        return category == 'clinic_updates' || category == 'security_alerts';
      case 'All':
      default:
        return true;
    }
  }

  static bool isTodayLocal(DateTime dt, {DateTime? now}) {
    final ref = now ?? DateTime.now();
    return dt.year == ref.year && dt.month == ref.month && dt.day == ref.day;
  }

  static String relativeTimeLabel(DateTime dt, {DateTime? now}) {
    final ref = now ?? DateTime.now();
    final diff = ref.difference(dt);
    if (diff.inSeconds < 60 && !diff.isNegative) return 'Just now';
    if (diff.inMinutes < 60 && !diff.isNegative) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24 && isTodayLocal(dt, now: ref)) {
      return '${diff.inHours}h ago';
    }
    final yesterday = DateTime(ref.year, ref.month, ref.day)
        .subtract(const Duration(days: 1));
    if (dt.year == yesterday.year &&
        dt.month == yesterday.month &&
        dt.day == yesterday.day) {
      return 'Yesterday';
    }
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${dt.day} ${months[dt.month - 1]}';
  }

  static String inferCategoryForType(String type) {
    switch (type.toLowerCase()) {
      case 'medicine_alarm':
      case 'medicine_missed':
      case 'medicine_emergency':
      case 'prescription_added':
      case 'refill_reminder':
      case 'medication_reminder':
      case 'caregiver_alert':
        return 'medicine_reminders';
      case 'appointment_update':
      case 'appointment_reminder':
      case 'qr_checkin_confirmed':
      case 'queue_turn_now':
      case 'staff_ops_alert':
      case 'appointment':
      case 'queue':
        return 'appointments_queue';
      case 'report_uploaded':
      case 'ai_summary_ready':
      case 'report':
        return 'reports_records';
      case 'security_alert':
        return 'security_alerts';
      case 'doctor_available':
      case 'clinic_delayed':
      case 'follow_up_due':
      case 'dependent_care_alert':
      default:
        return 'clinic_updates';
    }
  }

  static String inferTargetScreenForType(String type) {
    switch (type.toLowerCase()) {
      case 'medicine_alarm':
      case 'medicine_missed':
      case 'prescription_added':
      case 'refill_reminder':
      case 'medication_reminder':
        return 'medicine_tracker';
      case 'medicine_emergency':
        return 'notifications_inbox';
      case 'appointment_update':
      case 'appointment_reminder':
      case 'follow_up_due':
      case 'appointment':
        return 'appointment_detail';
      case 'qr_checkin_confirmed':
      case 'queue_turn_now':
      case 'clinic_delayed':
      case 'queue':
        return 'queue_status';
      case 'doctor_available':
        return 'doctor_clinic';
      case 'report_uploaded':
      case 'report':
        return 'medical_history';
      case 'ai_summary_ready':
        return 'ai_report_summary';
      case 'staff_ops_alert':
        return 'doctor_opd';
      case 'security_alert':
        return 'security_settings';
      default:
        return 'notifications_inbox';
    }
  }

  /// Resolves a semantic `target_screen` (or notification `type`) to a real
  /// named route registered in `AppRouter.routes`.
  static String resolveDeepLinkRoute({
    required String targetScreen,
    String? type,
    String? role,
  }) {
    final normalizedScreen = targetScreen.trim().toLowerCase();
    final normalizedType = (type ?? '').trim().toLowerCase();
    final normalizedRole = (role ?? 'patient').trim().toLowerCase();

    final effective = normalizedScreen.isNotEmpty
        ? normalizedScreen
        : inferTargetScreenForType(normalizedType);

    switch (effective) {
      case 'medicine_tracker':
        return '/patient/medications/reminder';
      case 'appointment_detail':
        if (normalizedRole == 'doctor') return '/doctor/appointments';
        if (normalizedRole == 'clinic' || normalizedRole == 'admin') {
          return '/clinic/appointments';
        }
        return '/patient/appointments';
      case 'queue_status':
        if (normalizedRole == 'doctor') return '/doctor/queue';
        if (normalizedRole == 'clinic' || normalizedRole == 'admin') {
          return '/clinic/queue';
        }
        return '/patient/queue/live';
      case 'medical_history':
        if (normalizedRole == 'doctor') return '/doctor/patients';
        if (normalizedRole == 'clinic' || normalizedRole == 'admin') {
          return '/clinic/records';
        }
        return '/patient/records';
      case 'ai_report_summary':
        return '/patient/reports/summary';
      case 'doctor_clinic':
        return '/patient/doctors/search';
      case 'doctor_opd':
        if (normalizedRole == 'clinic' || normalizedRole == 'admin') {
          return '/clinic/queue';
        }
        return '/doctor/queue';
      case 'security_settings':
        return '/notifications/settings';
      case 'notifications_inbox':
      default:
        if (normalizedRole == 'doctor') return '/doctor/notifications';
        if (normalizedRole == 'clinic' || normalizedRole == 'admin') {
          return '/clinic/notifications';
        }
        return '/patient/notifications';
    }
  }

  /// Resolves the Android notification channel ID for a category.
  static String channelIdForCategory(String category) {
    switch (category.toLowerCase()) {
      case 'medicine_reminders':
      case 'security_alerts':
        return 'medicine_reminders';
      case 'appointments_queue':
        return 'appointments_queue';
      case 'reports_records':
        return 'reports_records';
      case 'clinic_updates':
      default:
        return 'clinic_updates';
    }
  }
}

/// User notification preferences backed by `public.notification_preferences`.
@immutable
class NotificationPreferences {
  final String userId;
  final bool medicineReminders;
  final bool appointmentsQueue;
  final bool reportsRecords;
  final bool clinicUpdates;
  final bool followUps;
  final bool quietHoursEnabled;
  final String quietStart; // '22:00'
  final String quietEnd; // '07:30'

  const NotificationPreferences({
    required this.userId,
    this.medicineReminders = true,
    this.appointmentsQueue = true,
    this.reportsRecords = true,
    this.clinicUpdates = true,
    this.followUps = true,
    this.quietHoursEnabled = true,
    this.quietStart = '22:00',
    this.quietEnd = '07:30',
  });

  factory NotificationPreferences.fromJson(Map<String, dynamic> json) {
    return NotificationPreferences(
      userId: (json['user_id'] ?? '').toString(),
      medicineReminders: json['medicine_reminders'] != false,
      appointmentsQueue: json['appointments_queue'] != false,
      reportsRecords: json['reports_records'] != false,
      clinicUpdates: json['clinic_updates'] != false,
      followUps: json['follow_ups'] != false,
      quietHoursEnabled: json['quiet_hours_enabled'] != false,
      quietStart: (json['quiet_start'] ?? '22:00').toString(),
      quietEnd: (json['quiet_end'] ?? '07:30').toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'user_id': userId,
      'medicine_reminders': medicineReminders,
      'appointments_queue': appointmentsQueue,
      'reports_records': reportsRecords,
      'clinic_updates': clinicUpdates,
      'follow_ups': followUps,
      'quiet_hours_enabled': quietHoursEnabled,
      'quiet_start': quietStart,
      'quiet_end': quietEnd,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };
  }

  NotificationPreferences copyWith({
    bool? medicineReminders,
    bool? appointmentsQueue,
    bool? reportsRecords,
    bool? clinicUpdates,
    bool? followUps,
    bool? quietHoursEnabled,
    String? quietStart,
    String? quietEnd,
  }) {
    return NotificationPreferences(
      userId: userId,
      medicineReminders: medicineReminders ?? this.medicineReminders,
      appointmentsQueue: appointmentsQueue ?? this.appointmentsQueue,
      reportsRecords: reportsRecords ?? this.reportsRecords,
      clinicUpdates: clinicUpdates ?? this.clinicUpdates,
      followUps: followUps ?? this.followUps,
      quietHoursEnabled: quietHoursEnabled ?? this.quietHoursEnabled,
      quietStart: quietStart ?? this.quietStart,
      quietEnd: quietEnd ?? this.quietEnd,
    );
  }
}
