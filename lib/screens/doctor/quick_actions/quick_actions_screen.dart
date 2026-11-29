import 'package:flutter/material.dart';

class DoctorQuickActionsScreen extends StatelessWidget {
  const DoctorQuickActionsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final actions = [
      ('New Consultation', Icons.medical_information_outlined, '/doctor/consultation'),
      ('Search Patient', Icons.search_rounded, '/doctor/patients'),
      ('Add Prescription', Icons.receipt_long_outlined, '/doctor/consultation/prescription'),
      ('View Queue', Icons.people_alt_outlined, '/doctor/queue'),
      ("Medical History", Icons.description_outlined, '/doctor/medical-history'),
      ('Notifications', Icons.notifications_none_rounded, '/doctor/notifications'),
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
          for (final action in actions)
            Card(
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => Navigator.pushNamed(context, action.$3),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(action.$2, size: 24),
                      const SizedBox(height: 10),
                      Text(
                        action.$1,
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
