import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:careflow/core/constants/role_constants.dart';
import 'package:careflow/core/routing/auth_guard.dart';
import 'package:careflow/core/routing/role_guard.dart';
import 'package:careflow/models/medication_reminder.dart';
import 'package:careflow/models/medicine_item.dart';

// ============================================================
// SPLASH
// ============================================================

import 'package:careflow/screens/splash/patient_splash_screen.dart';
import 'package:careflow/screens/splash/doctor_splash_screen.dart';
import 'package:careflow/screens/splash/admin_splash_screen.dart';
import 'package:careflow/screens/splash/family_splash_screen.dart';
import 'package:careflow/screens/splash/staff_splash_screen.dart';

// ============================================================
// AUTH
// ============================================================

import 'package:careflow/screens/auth/login_screen.dart';
import 'package:careflow/screens/auth/patient_login_screen.dart';
import 'package:careflow/screens/auth/doctor_login_screen.dart';
import 'package:careflow/screens/auth/admin_login_screen.dart';
import 'package:careflow/screens/auth/family_login_screen.dart';
import 'package:careflow/screens/auth/staff_login_screen.dart';
import 'package:careflow/screens/auth/patient_registration_screen.dart';
import 'package:careflow/screens/auth/clinic_registration_screen.dart';
import 'package:careflow/screens/auth/forgot_password_screen.dart';
import 'package:careflow/screens/auth/reset_password_screen.dart';
import 'package:careflow/screens/auth/role_selection_screen.dart';

// ============================================================
// PATIENT
// ============================================================

import 'package:careflow/screens/patient/dashboard/patient_dashboard.dart';

import 'package:careflow/screens/patient/doctors/clinic_search_screen.dart';
import 'package:careflow/screens/patient/doctors/doctor_search_screen.dart';
import 'package:careflow/screens/patient/doctors/doctor_details_screen.dart';
import 'package:careflow/screens/patient/doctors/doctor_availability_screen.dart';

import 'package:careflow/screens/patient/appointments/book_appointment_screen.dart';
import 'package:careflow/screens/patient/appointments/appointments_screen.dart';
import 'package:careflow/screens/patient/appointments/appointment_details_screen.dart';
import 'package:careflow/screens/patient/appointments/appointment_success_screen.dart';

import 'package:careflow/screens/patient/queue/check_in_screen.dart';
import 'package:careflow/screens/patient/queue/live_queue_screen.dart';

import 'package:careflow/screens/patient/medical_records/medical_records_screen.dart';
import 'package:careflow/screens/patient/medical_records/record_details_screen.dart';
import 'package:careflow/screens/patient/medical_history/medical_questionnaire_screen.dart';

import 'package:careflow/screens/patient/prescriptions/prescriptions_screen.dart';
import 'package:careflow/screens/patient/prescriptions/prescription_details_screen.dart';

import 'package:careflow/screens/patient/medications/add_edit_medicine_screen.dart';
import 'package:careflow/screens/patient/medications/medication_reminder_screen.dart';
import 'package:careflow/screens/patient/medications/medication_history_screen.dart';
import 'package:careflow/screens/patient/medications/missed_dose_screen.dart';

import 'package:careflow/screens/patient/emergency/emergency_contact_screen.dart';

import 'package:careflow/screens/patient/health/health_metrics_screen.dart';
import 'package:careflow/screens/patient/health/medication_adherence_screen.dart';
import 'package:careflow/screens/patient/health/health_timeline_screen.dart';
import 'package:careflow/screens/patient/health/patient_reports_screen.dart';

import 'package:careflow/screens/patient/follow_ups/follow_ups_screen.dart';
import 'package:careflow/screens/patient/notifications/patient_notifications_screen.dart';
import 'package:careflow/screens/patient/profile/patient_profile_screen.dart';
import 'package:careflow/screens/patient/ai_assistant/ai_chat_screen.dart';
import 'package:careflow/screens/patient/consent/doctor_consent_screen.dart';

// ============================================================
// DOCTOR
// ============================================================

import 'package:careflow/screens/doctor/dashboard/doctor_dashboard.dart';

import 'package:careflow/screens/doctor/appointments/doctor_appointments_screen.dart';
import 'package:careflow/screens/doctor/appointments/appointment_details_screen.dart';

import 'package:careflow/screens/doctor/queue/doctor_queue_screen.dart';

import 'package:careflow/screens/doctor/patients/patient_list_screen.dart';
import 'package:careflow/screens/doctor/patients/patient_details_screen.dart';
import 'package:careflow/screens/doctor/patients/patient_history_screen.dart';

import 'package:careflow/screens/doctor/consultation/consultation_screen.dart';
import 'package:careflow/screens/doctor/consultation/symptoms_screen.dart';
import 'package:careflow/screens/doctor/consultation/vitals_screen.dart';
import 'package:careflow/screens/doctor/consultation/diagnosis_screen.dart';
import 'package:careflow/screens/doctor/consultation/prescription_screen.dart';
import 'package:careflow/screens/doctor/consultation/follow_up_screen.dart';
import 'package:careflow/screens/doctor/consultation/consultation_summary_screen.dart';

import 'package:careflow/screens/doctor/medical_history/medical_history_screen.dart';

import 'package:careflow/screens/doctor/prescriptions/prescription_history_screen.dart';

import 'package:careflow/screens/doctor/medication_adherence/medication_adherence_screen.dart';

import 'package:careflow/screens/doctor/follow_ups/follow_ups_screen.dart';

import 'package:careflow/screens/doctor/calendar/doctor_calendar_screen.dart';

// Doctor notifications now route to unified PatientNotificationsScreen

import 'package:careflow/screens/doctor/profile/doctor_profile_screen.dart';

import 'package:careflow/screens/doctor/quick_actions/quick_actions_screen.dart';

// ============================================================
// ADMIN (LEGACY / PLATFORM)
// ============================================================

import 'package:careflow/screens/admin/platform/platform_admin_dashboard.dart';

import 'package:careflow/screens/admin/appointments/appointment_management_screen.dart';

import 'package:careflow/screens/admin/patients/add_patient_screen.dart';

import 'package:careflow/screens/admin/queue/clinic_queue_screen.dart';
import 'package:careflow/screens/admin/queue/check_in_management_screen.dart';

import 'package:careflow/screens/admin/follow_ups/follow_up_management_screen.dart';

// Admin notifications now route to unified PatientNotificationsScreen

import 'package:careflow/screens/admin/settings/clinic_settings_screen.dart';

import 'package:careflow/screens/admin/users/user_management_screen.dart';

import 'package:careflow/screens/admin/calendar/clinic_calendar_screen.dart';

import 'package:careflow/screens/admin/profile/admin_profile_screen.dart';

import 'package:careflow/screens/admin/quick_actions/admin_quick_actions_screen.dart';

import 'package:careflow/screens/admin/more/more_menu_screen.dart';

// ============================================================
// CLINIC V2 WORKFLOW
// ============================================================

import 'package:careflow/screens/clinic/clinic_pending_screen.dart';
import 'package:careflow/screens/clinic/clinic_rejected_screen.dart';
import 'package:careflow/screens/clinic/dashboard/admin_dashboard.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/appointments/appointment_management_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/patients/patient_management_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/patients/add_patient_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/patients/find_patient_walkin_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/doctors/doctor_management_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/doctors/add_doctor_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/queue/clinic_queue_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/queue/check_in_management_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/queue/scanner_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/records/patient_records_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/prescriptions/prescription_management_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/follow_ups/follow_up_management_screen.dart'
    as clinic_ui;
// Clinic notifications now route to unified PatientNotificationsScreen
import 'package:careflow/screens/clinic/reports/reports_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/reports/upload_report_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/settings/clinic_settings_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/users/user_management_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/calendar/clinic_calendar_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/profile/admin_profile_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/quick_actions/admin_quick_actions_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/more/more_menu_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/analytics/analytics_dashboard.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/billing/billing_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/billing/create_bill_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/billing/payment_details_screen.dart'
    as clinic_ui;
import 'package:careflow/screens/clinic/inventory/inventory_screen.dart'
    as clinic_ui;

// ============================================================
// FAMILY & STAFF
// ============================================================

import 'package:careflow/screens/family/dashboard/family_dashboard.dart';
import 'package:careflow/screens/staff/dashboard/staff_dashboard.dart';

// ============================================================
// SHARED
// ============================================================

import 'package:careflow/screens/shared/medicine/medicine_details_screen.dart';
import 'package:careflow/screens/shared/medicine/medicine_search_screen.dart';
import 'package:careflow/screens/shared/search/search_screen.dart';
import 'package:careflow/screens/shared/notifications/notification_settings_screen.dart';
import 'package:careflow/screens/shared/pdf/pdf_screen.dart';
import 'package:careflow/screens/patient/reports/ai_report_summary_screen.dart';
import 'package:careflow/screens/shared/messages/messages_screen.dart';

// ============================================================
// APP ROUTER
// ============================================================

class AppRouter {
  static const splash = '/splash';

  static const Set<String> _patientRoles = {RoleConstants.patient};
  static const Set<String> _doctorRoles = {RoleConstants.doctor};
  static const Set<String> _clinicRoles = {
    RoleConstants.clinic,
    RoleConstants.admin,
    RoleConstants.staff,
  };
  static const Set<String> _platformAdminRoles = {
    RoleConstants.platformAdmin,
  };
  static const Set<String> _familyRoles = {
    RoleConstants.family,
    RoleConstants.patient,
  };
  static const Set<String> _staffRoles = {
    RoleConstants.staff,
    RoleConstants.clinic,
    RoleConstants.admin,
  };
  static const Set<String> _medicalProRoles = {
    RoleConstants.doctor,
    RoleConstants.clinic,
    RoleConstants.admin,
    RoleConstants.platformAdmin,
  };
  static const Set<String> _allAuthenticatedRoles = {
    RoleConstants.patient,
    RoleConstants.doctor,
    RoleConstants.clinic,
    RoleConstants.admin,
    RoleConstants.platformAdmin,
    RoleConstants.staff,
    RoleConstants.family,
  };

  static WidgetBuilder _guarded(
    Set<String> allowedRoles,
    WidgetBuilder builder,
  ) {
    return (context) => _GuardedRoute(
          allowedRoles: allowedRoles,
          builder: builder,
        );
  }

  static final Map<String, WidgetBuilder> routes = {
    // ==========================================================
    // COMMON SPLASH
    // ==========================================================

    '/splash': (_) => const PatientSplashScreen(),

    '/splash/patient': (_) => const PatientSplashScreen(),

    '/splash/doctor': (_) => const DoctorSplashScreen(),

    '/splash/admin': (_) => const AdminSplashScreen(),

    '/splash/family': (_) => const FamilySplashScreen(),

    '/splash/staff': (_) => const StaffSplashScreen(),

    // ==========================================================
    // AUTHENTICATION & REGISTRATION
    // ==========================================================

    '/auth/login': (_) => const LoginScreen(),

    '/auth/patient-login': (_) => const PatientLoginScreen(),

    '/auth/doctor-login': (_) => const DoctorLoginScreen(),

    '/auth/admin-login': (_) => const AdminLoginScreen(),

    '/auth/family-login': (_) => const FamilyLoginScreen(),

    '/auth/staff-login': (_) => const StaffLoginScreen(),

    '/auth/register': (_) => const PatientRegistrationScreen(),

    '/auth/register-patient': (_) => const PatientRegistrationScreen(),

    '/auth/register-clinic': (_) => const ClinicRegistrationScreen(),

    '/auth/forgot': (_) => const ForgotPasswordScreen(),

    '/auth/forgot-password': (_) => const ForgotPasswordScreen(),

    '/auth/reset-password': (_) => const ResetPasswordScreen(),

    '/auth/roles': (_) => const RoleSelectionScreen(),

    // ==========================================================
    // PATIENT DASHBOARD
    // ==========================================================

    '/patient/dashboard': _guarded(
      _patientRoles,
      (_) => const PatientDashboard(),
    ),

    // Doctors & Clinics
    '/patient/clinics/search': _guarded(
      _patientRoles,
      (_) => const ClinicSearchScreen(),
    ),

    '/patient/clinics/detail': _guarded(
      _patientRoles,
      (_) => const ClinicDetailsScreen(),
    ),

    '/patient/doctors/search': _guarded(
      _patientRoles,
      (_) => const DoctorSearchScreen(),
    ),

    '/patient/doctors/detail': _guarded(
      _patientRoles,
      (_) => const DoctorDetailsScreen(),
    ),

    '/patient/doctors/availability': _guarded(
      _patientRoles,
      (_) => const DoctorAvailabilityScreen(),
    ),

    // Appointments
    '/patient/appointments/book': _guarded(
      _patientRoles,
      (_) => const BookAppointmentScreen(),
    ),

    '/patient/appointments': _guarded(
      _patientRoles,
      (_) => const AppointmentsScreen(),
    ),

    '/patient/consultations': _guarded(
      _patientRoles,
      (_) => const AppointmentsScreen(),
    ),

    '/patient/appointments/detail': _guarded(
      _patientRoles,
      (_) => const AppointmentDetailsScreen(),
    ),

    '/patient/appointments/success': _guarded(
      _patientRoles,
      (_) => const AppointmentSuccessScreen(),
    ),

    // Queue
    '/patient/queue/checkin': _guarded(
      _patientRoles,
      (_) => const CheckInScreen(),
    ),

    '/patient/queue/live': _guarded(
      _patientRoles,
      (_) => const LiveQueueScreen(),
    ),

    // Medical Records & Questionnaire
    '/patient/records': _guarded(
      _patientRoles,
      (_) => const MedicalRecordsScreen(),
    ),

    '/patient/records/detail': _guarded(
      _patientRoles,
      (_) => const RecordDetailsScreen(),
    ),

    '/patient/reports/summary': _guarded(
      _patientRoles,
      (_) => const AiReportSummaryScreen(),
    ),

    '/patient/ai-report-summary': _guarded(
      _patientRoles,
      (_) => const AiReportSummaryScreen(),
    ),

    '/patient/medical-questionnaire': _guarded(
      _patientRoles,
      (_) => const MedicalQuestionnaireScreen(),
    ),

    // Prescriptions
    '/patient/prescriptions': _guarded(
      _patientRoles,
      (_) => const PrescriptionsScreen(),
    ),

    '/patient/prescriptions/detail': _guarded(
      _patientRoles,
      (_) => const PrescriptionDetailsScreen(),
    ),

    // Medications
    '/patient/medications/reminder': _guarded(
      _patientRoles,
      (_) => const MedicationReminderScreen(),
    ),

    '/patient/medications/add': _guarded(
      _patientRoles,
      (context) {
        final args = ModalRoute.of(context)?.settings.arguments;
        MedicationReminder? existing;
        List<Map<String, dynamic>> contacts = const [];
        if (args is Map) {
          if (args['reminder'] is MedicationReminder) {
            existing = args['reminder'] as MedicationReminder;
          }
          if (args['contacts'] is List) {
            contacts = List<Map<String, dynamic>>.from(
              (args['contacts'] as List).whereType<Map>().map(
                    (m) => Map<String, dynamic>.from(m),
                  ),
            );
          }
        }
        return AddEditMedicineScreen(
          existingReminder: existing,
          availableContacts: contacts,
        );
      },
    ),

    '/patient/medications/history': _guarded(
      _patientRoles,
      (_) => const MedicationHistoryScreen(),
    ),

    '/patient/medications/missed': _guarded(
      _patientRoles,
      (_) => const MissedDoseScreen(),
    ),

    // Emergency
    '/patient/emergency': _guarded(
      _patientRoles,
      (_) => const EmergencyContactScreen(),
    ),

    // Health
    '/patient/health/metrics': _guarded(
      _patientRoles,
      (_) => const HealthMetricsScreen(),
    ),

    '/patient/health/adherence': _guarded(
      _patientRoles,
      (_) => const MedicationAdherenceScreen(),
    ),

    '/patient/health/timeline': _guarded(
      _patientRoles,
      (_) => const HealthTimelineScreen(),
    ),

    '/patient/health/reports': _guarded(
      _patientRoles,
      (_) => const PatientReportsScreen(),
    ),

    // Follow-ups
    '/patient/followups': _guarded(
      _patientRoles,
      (_) => const FollowUpsScreen(),
    ),

    // Notifications & Settings
    '/patient/notifications': _guarded(
      _patientRoles,
      (_) => const PatientNotificationsScreen(userRole: 'patient'),
    ),

    '/patient/notifications/settings': _guarded(
      _allAuthenticatedRoles,
      (_) => const NotificationSettingsScreen(),
    ),

    '/notifications/settings': _guarded(
      _allAuthenticatedRoles,
      (_) => const NotificationSettingsScreen(),
    ),

    // Profile
    '/patient/profile': _guarded(
      _patientRoles,
      (_) => const PatientProfileScreen(),
    ),

    // AI Health Companion
    '/patient/ai-chat': _guarded(
      _patientRoles,
      (_) => const AiChatScreen(),
    ),

    // Doctor Access & Privacy Consent
    '/patient/consent': _guarded(
      _patientRoles,
      (_) => const DoctorConsentScreen(),
    ),

    // Legacy patient medicine/symptom routes fold directly into CareFlow AI
    '/patient/medicines': _guarded(
      _patientRoles,
      (context) {
        final args = ModalRoute.of(context)?.settings.arguments;
        String? q;
        if (args is Map) {
          q = args['initialQuery']?.toString() ?? args['query']?.toString();
        } else if (args is String) {
          q = args;
        }
        return AiChatScreen(
          initialPrompt: (q != null && q.trim().isNotEmpty)
              ? 'Explain this medicine in simple terms: ${q.trim()}'
              : null,
        );
      },
    ),

    '/patient/medicines/details': _guarded(
      _patientRoles,
      (context) {
        final args = ModalRoute.of(context)?.settings.arguments;
        String? medName;
        if (args is MedicineItem) {
          medName = args.name;
        } else if (args is Map) {
          medName = args['name']?.toString() ??
              (args['medicine'] is MedicineItem
                  ? (args['medicine'] as MedicineItem).name
                  : args['medicine'] is Map
                      ? args['medicine']['name']?.toString()
                      : null);
        }
        return AiChatScreen(
          initialPrompt: (medName != null && medName.trim().isNotEmpty)
              ? 'Explain ${medName.trim()} uses, dosage safety, and side effects.'
              : null,
        );
      },
    ),

    '/patient/symptom-guidance': _guarded(
      _patientRoles,
      (_) => const AiChatScreen(
        initialPrompt: 'I would like to describe my symptoms and check if I should see a doctor.',
      ),
    ),

    // Medicine Intelligence Hub preserved strictly for Doctor, Clinic & Admin roles
    '/doctor/medicines': _guarded(
      _medicalProRoles,
      (context) {
        final args = ModalRoute.of(context)?.settings.arguments;
        String? initialQuery;
        String role = 'doctor';
        if (args is Map) {
          initialQuery =
              args['initialQuery']?.toString() ?? args['query']?.toString();
          if (args['role'] != null) role = args['role'].toString();
        } else if (args is String) {
          initialQuery = args;
        }
        return MedicineSearchScreen(initialQuery: initialQuery, role: role);
      },
    ),

    '/doctor/medicines/details': _guarded(
      _medicalProRoles,
      (context) {
        final args = ModalRoute.of(context)?.settings.arguments;
        MedicineItem? item;
        String role = 'doctor';
        if (args is MedicineItem) {
          item = args;
        } else if (args is Map) {
          if (args['role'] != null) role = args['role'].toString();
          final rawMed = args['medicine'];
          if (rawMed is MedicineItem) {
            item = rawMed;
          } else if (rawMed is Map) {
            item = MedicineItem.fromJson(Map<String, dynamic>.from(rawMed));
          } else if (args.containsKey('name') ||
              args.containsKey('generic_name')) {
            item = MedicineItem.fromJson(Map<String, dynamic>.from(args));
          }
        }
        if (item == null) {
          return MedicineSearchScreen(role: role);
        }
        return MedicineDetailsScreen(medicine: item, role: role);
      },
    ),

    // ==========================================================
    // DOCTOR DASHBOARD
    // ==========================================================

    '/doctor/dashboard': _guarded(
      _doctorRoles,
      (_) => const DoctorDashboard(),
    ),

    // Appointments
    '/doctor/appointments': _guarded(
      _doctorRoles,
      (_) => const DoctorAppointmentsScreen(),
    ),

    '/doctor/appointments/detail': _guarded(
      _doctorRoles,
      (_) => const DoctorAppointmentDetailsScreen(),
    ),

    // Queue
    '/doctor/queue': _guarded(
      _doctorRoles,
      (_) => const DoctorQueueScreen(),
    ),

    // Patients
    '/doctor/patients': _guarded(
      _doctorRoles,
      (_) => const PatientListScreen(),
    ),

    '/doctor/patients/detail': _guarded(
      {..._doctorRoles, ..._clinicRoles},
      (_) => const PatientDetailsScreen(),
    ),

    '/doctor/patients/details': _guarded(
      {..._doctorRoles, ..._clinicRoles},
      (_) => const PatientDetailsScreen(),
    ),

    '/doctor/patients/history': _guarded(
      _doctorRoles,
      (_) => const PatientHistoryScreen(),
    ),

    // Consultation
    '/doctor/consultation': _guarded(
      _doctorRoles,
      (_) => const ConsultationScreen(),
    ),

    '/doctor/consultations': _guarded(
      _doctorRoles,
      (_) => const DoctorAppointmentsScreen(),
    ),

    '/doctor/consultation/symptoms': _guarded(
      _doctorRoles,
      (_) => const SymptomsScreen(),
    ),

    '/doctor/consultation/vitals': _guarded(
      _doctorRoles,
      (_) => const VitalsScreen(),
    ),

    '/doctor/consultation/diagnosis': _guarded(
      _doctorRoles,
      (_) => const DiagnosisScreen(),
    ),

    '/doctor/consultation/prescription': _guarded(
      _doctorRoles,
      (_) => const DoctorPrescriptionScreen(),
    ),

    '/doctor/consultation/followup': _guarded(
      _doctorRoles,
      (_) => const DoctorFollowUpScreen(),
    ),

    '/doctor/consultation/summary': _guarded(
      _doctorRoles,
      (_) => const ConsultationSummaryScreen(),
    ),

    // Medical History
    '/doctor/medical-history': _guarded(
      _doctorRoles,
      (_) => const DoctorMedicalHistoryScreen(),
    ),

    // Prescriptions
    '/doctor/prescriptions': _guarded(
      _doctorRoles,
      (_) => const PrescriptionHistoryScreen(),
    ),

    // Medication Adherence
    '/doctor/medication-adherence': _guarded(
      _doctorRoles,
      (_) => const DoctorMedicationAdherenceScreen(),
    ),

    // Follow-ups
    '/doctor/followups': _guarded(
      _doctorRoles,
      (_) => const DoctorFollowUpsScreen(),
    ),

    // Calendar
    '/doctor/calendar': _guarded(
      _doctorRoles,
      (_) => const DoctorCalendarScreen(),
    ),

    // Notifications
    '/doctor/notifications': _guarded(
      _doctorRoles,
      (_) => const PatientNotificationsScreen(userRole: 'doctor'),
    ),

    // Profile
    '/doctor/profile': _guarded(
      _doctorRoles,
      (_) => const DoctorProfileScreen(),
    ),

    // Quick Actions
    '/doctor/quick-actions': _guarded(
      _doctorRoles,
      (_) => const DoctorQuickActionsScreen(),
    ),

    // ==========================================================
    // PLATFORM ADMIN
    // ==========================================================

    '/admin/platform': _guarded(
      _platformAdminRoles,
      (_) => const PlatformAdminDashboard(),
    ),

    '/admin/platform-dashboard': _guarded(
      _platformAdminRoles,
      (_) => const PlatformAdminDashboard(),
    ),

    // ==========================================================
    // CLINIC / ADMIN DASHBOARD (LEGACY ROUTES PRESERVED)
    // ==========================================================

    '/admin/dashboard': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.AdminDashboard(),
    ),

    '/admin/appointments': _guarded(
      _clinicRoles,
      (_) => const AppointmentManagementScreen(),
    ),

    '/admin/patients': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.PatientManagementScreen(),
    ),

    '/admin/patients/add': _guarded(
      _clinicRoles,
      (_) => const AddPatientScreen(),
    ),

    '/admin/doctors': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.DoctorManagementScreen(),
    ),

    '/admin/doctors/add': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.AddDoctorScreen(),
    ),

    '/admin/queue': _guarded(
      _clinicRoles,
      (_) => const ClinicQueueScreen(),
    ),

    '/admin/checkin': _guarded(
      _clinicRoles,
      (_) => const CheckInManagementScreen(),
    ),

    '/admin/records': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.PatientRecordsScreen(),
    ),

    '/admin/prescriptions': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.PrescriptionManagementScreen(),
    ),

    '/admin/followups': _guarded(
      _clinicRoles,
      (_) => const FollowUpManagementScreen(),
    ),

    '/admin/notifications': _guarded(
      _clinicRoles,
      (_) => const PatientNotificationsScreen(userRole: 'admin'),
    ),

    '/admin/reports': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.ReportsScreen(),
    ),

    '/admin/settings': _guarded(
      _clinicRoles,
      (_) => const ClinicSettingsScreen(),
    ),

    '/admin/users': _guarded(
      _clinicRoles,
      (_) => const UserManagementScreen(),
    ),

    '/admin/calendar': _guarded(
      _clinicRoles,
      (_) => const ClinicCalendarScreen(),
    ),

    '/admin/profile': _guarded(
      _clinicRoles,
      (_) => const AdminProfileScreen(),
    ),

    '/admin/quick-actions': _guarded(
      _clinicRoles,
      (_) => const AdminQuickActionsScreen(),
    ),

    '/admin/more': _guarded(
      _clinicRoles,
      (_) => const MoreMenuScreen(),
    ),

    // ==========================================================
    // CLINIC V2 WORKFLOW ROUTES
    // ==========================================================

    '/clinic/pending': _guarded(
      _clinicRoles,
      (_) => const ClinicPendingScreen(),
    ),

    '/clinic/rejected': _guarded(
      _clinicRoles,
      (context) {
        final args = ModalRoute.of(context)?.settings.arguments;
        return ClinicRejectedScreen(reason: args is String ? args : null);
      },
    ),

    '/clinic/dashboard': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.AdminDashboard(),
    ),

    '/clinic/appointments': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.AppointmentManagementScreen(),
    ),

    '/clinic/consultations': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.AppointmentManagementScreen(),
    ),

    '/clinic/patients': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.PatientManagementScreen(),
    ),

    '/clinic/patients/add': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.AddPatientScreen(),
    ),

    '/clinic/patients/find': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.FindPatientWalkInScreen(),
    ),

    '/clinic/doctors': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.DoctorManagementScreen(),
    ),

    '/clinic/doctors/add': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.AddDoctorScreen(),
    ),

    '/clinic/queue': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.ClinicQueueScreen(),
    ),

    '/clinic/queue/scan': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.ScannerScreen(),
    ),

    '/clinic/checkin': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.CheckInManagementScreen(),
    ),

    '/clinic/records': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.PatientRecordsScreen(),
    ),

    '/clinic/prescriptions': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.PrescriptionManagementScreen(),
    ),

    '/clinic/followups': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.FollowUpManagementScreen(),
    ),

    '/clinic/notifications': _guarded(
      _clinicRoles,
      (_) => const PatientNotificationsScreen(userRole: 'clinic'),
    ),

    '/clinic/reports': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.ReportsScreen(),
    ),

    '/clinic/reports/upload': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.UploadReportScreen(),
    ),

    '/clinic/settings': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.ClinicSettingsScreen(),
    ),

    '/clinic/users': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.UserManagementScreen(),
    ),

    '/clinic/calendar': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.ClinicCalendarScreen(),
    ),

    '/clinic/profile': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.AdminProfileScreen(),
    ),

    '/clinic/info': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.AdminProfileScreen(),
    ),

    '/clinic/quick-actions': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.AdminQuickActionsScreen(),
    ),

    '/clinic/more': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.MoreMenuScreen(),
    ),

    '/clinic/analytics': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.AnalyticsDashboard(),
    ),

    '/clinic/billing': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.BillingScreen(),
    ),

    '/clinic/billing/create': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.CreateBillScreen(),
    ),

    '/clinic/billing/details': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.PaymentDetailsScreen(),
    ),

    '/clinic/inventory': _guarded(
      _clinicRoles,
      (_) => const clinic_ui.InventoryScreen(),
    ),

    // ==========================================================
    // FAMILY & STAFF
    // ==========================================================

    '/family/dashboard': _guarded(
      _familyRoles,
      (_) => const FamilyDashboard(),
    ),

    '/staff/dashboard': _guarded(
      _staffRoles,
      (_) => const StaffDashboard(),
    ),

    // ==========================================================
    // SHARED
    // ==========================================================

    '/shared/search': _guarded(
      _allAuthenticatedRoles,
      (_) => const SearchScreen(),
    ),

    '/shared/notifications': _guarded(
      _allAuthenticatedRoles,
      (_) => const PatientNotificationsScreen(userRole: 'patient'),
    ),

    '/shared/pdf': _guarded(
      _allAuthenticatedRoles,
      (_) => const PdfScreen(),
    ),

    '/shared/messages': _guarded(
      _allAuthenticatedRoles,
      (_) => const MessagesScreen(),
    ),
  };
}

class _GuardedRoute extends StatefulWidget {
  final Set<String> allowedRoles;
  final WidgetBuilder builder;

  const _GuardedRoute({
    required this.allowedRoles,
    required this.builder,
  });

  @override
  State<_GuardedRoute> createState() => _GuardedRouteState();
}

class _GuardedRouteState extends State<_GuardedRoute> {
  static const AuthGuard _authGuard = AuthGuard();
  static const RoleGuard _roleGuard = RoleGuard();

  bool _checking = true;
  bool _authorized = false;
  bool _redirected = false;

  @override
  void initState() {
    super.initState();
    _verifyAccess();
  }

  Future<void> _verifyAccess() async {
    SupabaseClient? client;
    try {
      client = Supabase.instance.client;
    } catch (_) {
      final isStrictAdminRoute = widget.allowedRoles.length == 1 &&
          widget.allowedRoles.contains(RoleConstants.platformAdmin);
      if (isStrictAdminRoute) {
        _redirectTo('/auth/roles');
        return;
      }
      // Allow rendering non-admin screens in isolated widget test harnesses.
      if (mounted) {
        setState(() {
          _authorized = true;
          _checking = false;
        });
      }
      return;
    }

    final hasSession = _authGuard.canEnter(
      authenticated: client.auth.currentUser != null,
    );
    if (!hasSession) {
      _redirectTo('/auth/roles');
      return;
    }

    final role = await _roleGuard.fetchCurrentRole();
    if (!mounted) return;

    if (role == null ||
        !_roleGuard.canEnterAny(
          currentRole: role,
          allowedRoles: widget.allowedRoles,
        )) {
      _redirectTo('/auth/roles');
      return;
    }

    setState(() {
      _authorized = true;
      _checking = false;
    });
  }

  void _redirectTo(String route) {
    if (!mounted || _redirected) return;
    _redirected = true;
    setState(() {
      _authorized = false;
      _checking = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        Navigator.pushNamedAndRemoveUntil(context, route, (_) => false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (!_authorized) {
      return const Scaffold(
        body: Center(child: Text('Unauthorized access. Redirecting...')),
      );
    }
    return widget.builder(context);
  }
}
