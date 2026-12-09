import 'package:flutter/material.dart';

class PrescriptionDetailsScreen extends StatelessWidget {
  final Map<String, dynamic>? prescription;

  const PrescriptionDetailsScreen({super.key, this.prescription});

  @override
  Widget build(BuildContext context) {
    final routeArgs = ModalRoute.of(context)?.settings.arguments;
    final args = prescription ??
        (routeArgs is Map<String, dynamic>
            ? routeArgs
            : (routeArgs is Map ? Map<String, dynamic>.from(routeArgs) : null));

    final date = args?['created_at']?.toString().split('T').first ??
        args?['start_date']?.toString() ??
        args?['date']?.toString() ??
        '';
    final doctor = (args?['doctor_name'] ?? args?['doctor']?['full_name'] ?? '').toString();
    final instructions = args?['instructions']?.toString() ?? '';
    final medicineName = (args?['medicine_name'] ?? '').toString().trim();
    final dosage = (args?['dosage'] ?? '').toString().trim();
    final frequency = (args?['frequency'] ?? '').toString().trim();
    final duration = (args?['duration'] ?? '').toString().trim();
    final rawMeds = args?['medicines'] is List
        ? List<Map<String, dynamic>>.from(args!['medicines'])
        : <Map<String, dynamic>>[];
    final medicines = rawMeds.isNotEmpty
        ? rawMeds
        : (medicineName.isNotEmpty
            ? [
                {
                  'medicine_name': medicineName,
                  'dosage': [
                    if (dosage.isNotEmpty) dosage,
                    if (frequency.isNotEmpty) frequency,
                    if (duration.isNotEmpty) duration,
                  ].join(' • '),
                }
              ]
            : <Map<String, dynamic>>[]);

    return Scaffold(
      appBar: AppBar(title: const Text('Prescription Details')),
      body: (args == null || args.isEmpty)
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: const [
                    Icon(Icons.receipt_long_outlined, size: 56, color: Colors.grey),
                    SizedBox(height: 16),
                    Text(
                      'No Prescription Details',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'Please select a prescription from your prescriptions list to view details.',
                      style: TextStyle(color: Colors.grey),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (date.isNotEmpty || doctor.isNotEmpty)
                  Text(
                    '$date ${doctor.isNotEmpty ? "• $doctor" : ""}'.trim(),
                    style: const TextStyle(color: Colors.grey),
                  ),
                const SizedBox(height: 14),
                if (medicines.isNotEmpty)
                  ...medicines.map(
                    (m) => Card(
                      child: ListTile(
                        leading: const Icon(Icons.medication_outlined),
                        title: Text(
                          m['medicine_name'] ?? m['name'] ?? 'Medicine',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(m['dosage'] ?? m['instructions'] ?? ''),
                      ),
                    ),
                  )
                else
                  const Card(
                    child: ListTile(
                      leading: Icon(Icons.medication_outlined),
                      title: Text('Medication Schedule'),
                      subtitle: Text('Details recorded under consultation'),
                    ),
                  ),
                const SizedBox(height: 10),
                if (instructions.isNotEmpty)
                  Card(
                    color: Colors.white,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Instructions',
                            style: TextStyle(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 4),
                          Text(instructions),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: () {
                    Navigator.pushNamed(context, '/patient/medications/reminder');
                  },
                  child: const Text('View Medication Reminders'),
                ),
              ],
            ),
    );
  }
}
