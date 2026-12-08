import 'package:flutter/material.dart';

class DoctorAppointmentDetailsScreen extends StatelessWidget {
  const DoctorAppointmentDetailsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final args = ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;

    final patientName = args?['patient_name'] ??
        args?['patient']?['full_name'] ??
        args?['name'] ??
        'Patient';
    final reason = args?['reason'] ??
        args?['chief_complaint'] ??
        'General Consultation';
    final time = args?['appointment_time'] ?? args?['time'] ?? 'Scheduled Time';
    final date = args?['appointment_date'] ?? args?['date'] ?? 'Today';
    final status = (args?['status'] ?? 'Scheduled').toString().toUpperCase();
    final patientId = args?['patient_id']?.toString() ?? args?['id']?.toString() ?? '';

    return Scaffold(
      appBar: AppBar(title: const Text('Appointment Details')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const CircleAvatar(
                        radius: 24,
                        child: Icon(Icons.person),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              patientName,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              reason,
                              style: const TextStyle(color: Colors.grey),
                            ),
                          ],
                        ),
                      ),
                      Chip(label: Text(status)),
                    ],
                  ),
                  const Divider(height: 24),
                  Row(
                    children: [
                      const Icon(Icons.calendar_today, size: 16, color: Colors.grey),
                      const SizedBox(width: 6),
                      Text(date),
                      const SizedBox(width: 16),
                      const Icon(Icons.access_time, size: 16, color: Colors.grey),
                      const SizedBox(width: 6),
                      Text(time),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: () {
              Navigator.pushNamed(
                context,
                '/doctor/consultation',
                arguments: {
                  'patient_id': patientId,
                  'patient_name': patientName,
                  if (args?['id'] != null) 'appointment_id': args!['id'],
                  if (args?['clinic_id'] != null) 'clinic_id': args!['clinic_id'],
                  if (args?['reason'] != null) 'reason': args!['reason'],
                },
              );
            },
            icon: const Icon(Icons.medical_services_outlined),
            label: const Text('Start Consultation'),
          ),
        ],
      ),
    );
  }
}
