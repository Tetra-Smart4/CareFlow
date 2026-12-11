import 'package:flutter/material.dart';

class AppointmentSuccessScreen extends StatelessWidget {
  const AppointmentSuccessScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final args =
        ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
    final doctorName = (args?['doctorName'] ??
            args?['doctor_name'] ??
            args?['doctor']?['full_name'] ??
            '')
        .toString()
        .trim();
    final rawDate = args?['appointmentDate'] ??
        args?['appointment_date'] ??
        args?['date'];
    String date = '';
    if (rawDate is DateTime) {
      date = rawDate.toIso8601String().split('T').first;
    } else if (rawDate != null) {
      date = rawDate.toString().split('T').first;
    }
    final time =
        (args?['appointmentTime'] ?? args?['appointment_time'] ?? args?['time'] ?? '')
            .toString()
            .trim();
    final clinicName =
        (args?['clinicName'] ?? args?['clinic_name'] ?? '').toString().trim();
    final rawFee = args?['fee'] ??
        args?['approved_fee'] ??
        args?['appointment']?['fee'] ??
        args?['appointment']?['approved_fee'];
    final fee = rawFee is num ? rawFee : num.tryParse(rawFee?.toString() ?? '');

    final subtitle = [
      if (doctorName.isNotEmpty) doctorName,
      if (clinicName.isNotEmpty) clinicName,
      if (date.isNotEmpty || time.isNotEmpty)
        '$date${date.isNotEmpty && time.isNotEmpty ? ' • ' : ''}$time',
      if (fee != null && fee > 0) 'Consultation Fee: ₹$fee',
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
