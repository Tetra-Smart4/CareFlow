import 'package:flutter/material.dart';

class AppointmentSuccessScreen extends StatelessWidget {
  const AppointmentSuccessScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final args = ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
    final doctorName = args?['doctor_name'] ?? args?['doctor']?['full_name'] ?? '';
    final date = args?['appointment_date'] ?? args?['date'] ?? '';
    final time = args?['appointment_time'] ?? args?['time'] ?? '';

    final subtitle = [
      if (doctorName.toString().isNotEmpty) doctorName.toString(),
      if (date.toString().isNotEmpty || time.toString().isNotEmpty)
        '$date ${time.isNotEmpty ? "• $time" : ""}'.trim(),
    ].join('\n');

    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircleAvatar(
                radius: 44,
                child: Icon(Icons.check, size: 50),
              ),
              const SizedBox(height: 18),
              const Text(
                'Appointment Booked Successfully!',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
              ),
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ],
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: () {
                  Navigator.pushNamedAndRemoveUntil(
                    context,
                    '/patient/appointments',
                    (route) => route.isFirst,
                  );
                },
                child: const Text('View All Appointments'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Done'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
