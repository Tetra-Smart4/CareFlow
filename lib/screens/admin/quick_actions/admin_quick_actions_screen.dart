import 'package:flutter/material.dart';

class AdminQuickActionsScreen extends StatelessWidget {
  const AdminQuickActionsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final actions = [
      ('Appointments', Icons.event_available_outlined, '/admin/appointments'),
      ('Add Patient', Icons.person_add_outlined, '/admin/patients/add'),
      ('Add Doctor', Icons.person_add_alt_1_outlined, '/admin/doctors/add'),
      ('Manage Queue', Icons.people_alt_outlined, '/admin/queue'),
      ('Front Desk Check-In', Icons.how_to_reg_outlined, '/admin/checkin'),
      ('Notifications', Icons.notifications_none_rounded, '/admin/notifications'),
      ('Reports', Icons.description_outlined, '/admin/reports'),
      ('Clinic Settings', Icons.tune_rounded, '/admin/settings'),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('Quick Actions')),
      body: GridView.count(
        crossAxisCount: 2,
        padding: const EdgeInsets.all(16),
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: 1.15,
        children: [
          for (final x in actions)
            Card(
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => Navigator.pushNamed(context, x.$3),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(x.$2, size: 24),
                      const SizedBox(height: 10),
                      Text(
                        x.$1,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
