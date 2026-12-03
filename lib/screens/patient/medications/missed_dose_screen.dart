import 'package:flutter/material.dart';

class MissedDoseScreen extends StatelessWidget {
  const MissedDoseScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final args = ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
    final medName = args?['medicine_name'] ?? 'Scheduled Medication';
    final timeStr = args?['scheduled_time'] ?? 'Today';
    final contactInfo = args?['contact_info'] ?? 'Your emergency contact has been notified.';

    return Scaffold(
      appBar: AppBar(title: const Text('Missed Dose Escalation')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.notifications_active,
                color: Colors.red,
                size: 64,
              ),
              const SizedBox(height: 16),
              const Text(
                'Scheduled Dose Missed',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Text(
                '$medName\n$timeStr',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              Text(
                contactInfo,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.grey),
              ),
              const SizedBox(height: 24),
              OutlinedButton(
                onPressed: () => Navigator.pushNamed(
                  context,
                  '/patient/medications/history',
                ),
                child: const Text('View Medication History'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
