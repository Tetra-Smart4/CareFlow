import 'package:flutter/material.dart';
import '../appointments/appointment_management_screen.dart';

/// Clinic calendar and full appointment schedule view accessible under
/// More -> Today's Calendar & Appointments (`/clinic/calendar`), exposing
/// Today, Upcoming, Completed, and Cancelled appointment filters.
class ClinicCalendarScreen extends StatelessWidget {
  const ClinicCalendarScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const AppointmentManagementScreen(
      title: "Today's Calendar & Appointments",
    );
  }
}
