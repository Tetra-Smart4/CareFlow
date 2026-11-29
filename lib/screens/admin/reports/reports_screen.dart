import 'package:flutter/material.dart';

class ReportsScreen extends StatelessWidget {
  const ReportsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final items = [
      ('Appointments Report', Icons.event_available_outlined, '/admin/appointments'),
      ('Patients Directory', Icons.people_outline, '/admin/patients'),
      ('Patient Medical Records', Icons.folder_open_outlined, '/admin/records'),
      ('Prescription Records', Icons.receipt_long_outlined, '/admin/prescriptions'),
      ('Follow-up Report', Icons.event_repeat_outlined, '/admin/followups'),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('Clinic Reports')),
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
