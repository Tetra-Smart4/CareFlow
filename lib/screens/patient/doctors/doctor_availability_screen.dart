import 'package:flutter/material.dart';

class DoctorAvailabilityScreen extends StatelessWidget {
  const DoctorAvailabilityScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final args = ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
    final doctorName = args?['doctor_name'] ?? args?['full_name'] ?? 'Doctor';
    final slots = args?['slots'] is List
        ? List<String>.from(args!['slots'])
        : <String>[];

    return Scaffold(
      appBar: AppBar(title: Text('Availability • $doctorName')),
      body: slots.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.event_busy_outlined, size: 56, color: Colors.grey),
                    const SizedBox(height: 16),
                    const Text(
                      'No Available Slots',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'There are no open consultation slots listed for $doctorName at this time.',
                      style: const TextStyle(color: Colors.grey),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    ElevatedButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Back to Doctors'),
                    ),
                  ],
                ),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: slots.length,
              itemBuilder: (context, i) {
                return Card(
                  child: ListTile(
                    leading: const Icon(Icons.access_time),
                    title: Text(slots[i]),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.pushNamed(
                      context,
                      '/patient/appointments/book',
                      arguments: args,
                    ),
                  ),
                );
              },
            ),
    );
  }
}
