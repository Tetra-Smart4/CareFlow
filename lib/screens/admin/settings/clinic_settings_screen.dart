import 'package:flutter/material.dart';

class ClinicSettingsScreen extends StatelessWidget {
  const ClinicSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final items = [
      ('Doctor Roster & Onboarding', Icons.medical_services_outlined, '/admin/doctors'),
      ('User Access Control', Icons.manage_accounts_outlined, '/admin/users'),
      ('Clinic Calendar & Schedule', Icons.calendar_month_outlined, '/admin/calendar'),
      ('Live Queue & Front Desk', Icons.people_alt_outlined, '/admin/queue'),
      ('Notification Alerts', Icons.notifications_none, '/admin/notifications'),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('Clinic Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final x in items)
            Card(
              child: ListTile(
                leading: Icon(x.$2, size: 22),
                title: Text(x.$1),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pushNamed(context, x.$3),
              ),
            ),
        ],
      ),
    );
  }
}
