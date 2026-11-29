import 'package:flutter/material.dart';

class ConsultationSummaryScreen extends StatelessWidget {
  const ConsultationSummaryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final args = ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;

    final symptoms = args?['symptoms']?.toString() ?? '';
    final vitals = args?['vitals']?.toString() ?? '';
    final diagnosis = args?['diagnosis']?.toString() ?? '';
    final prescription = args?['prescription']?.toString() ?? '';
    final followUp = args?['follow_up']?.toString() ?? '';
    final notes = args?['notes']?.toString() ?? '';

    final items = <MapEntry<String, String>>[
      if (symptoms.isNotEmpty) MapEntry('Symptoms', symptoms),
      if (vitals.isNotEmpty) MapEntry('Vitals', vitals),
      if (diagnosis.isNotEmpty) MapEntry('Diagnosis', diagnosis),
      if (prescription.isNotEmpty) MapEntry('Prescription', prescription),
      if (followUp.isNotEmpty) MapEntry('Follow-up', followUp),
      if (notes.isNotEmpty) MapEntry('Doctor Notes', notes),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('Consultation Summary')),
      body: items.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: const [
                    Icon(Icons.description_outlined, size: 56, color: Colors.grey),
                    SizedBox(height: 16),
                    Text(
                      'No Summary Available',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'Complete the consultation steps to review the visit summary.',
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
                for (final item in items)
                  Card(
                    child: ListTile(
                      title: Text(
                        item.key,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      subtitle: Text(item.value),
                    ),
                  ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Edit'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Consultation recorded.')),
                          );
                          Navigator.pushNamedAndRemoveUntil(
                            context,
                            '/doctor/dashboard',
                            (_) => false,
                          );
                        },
                        child: const Text('Save Visit'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}
