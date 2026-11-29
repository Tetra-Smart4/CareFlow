import 'package:flutter/material.dart';

class RecordDetailsScreen extends StatelessWidget {
  const RecordDetailsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final args = ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;

    final title = args?['title'] ?? args?['chief_complaint'] ?? 'Medical Record';
    final date = args?['date'] ?? args?['consultation_date'] ?? args?['created_at'] ?? '';
    final doctor = args?['doctor_name'] ?? args?['doctor']?['full_name'] ?? '';
    final diagnosis = args?['diagnosis'] ?? '';
    final notes = args?['notes'] ?? args?['treatment_plan'] ?? '';
    final symptoms = args?['symptoms'] ?? '';

    return Scaffold(
      appBar: AppBar(title: Text(title.toString())),
      body: (args == null || args.isEmpty)
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: const [
                    Icon(Icons.description_outlined, size: 56, color: Colors.grey),
                    SizedBox(height: 16),
                    Text(
                      'No Record Details',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'Please select a medical record from your timeline to view full details.',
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
                if (symptoms.isNotEmpty) ...[
                  const Text('Symptoms', style: TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text(symptoms.toString()),
                  const SizedBox(height: 14),
                ],
                if (diagnosis.isNotEmpty) ...[
                  const Text('Diagnosis', style: TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text(diagnosis.toString()),
                  const SizedBox(height: 14),
                ],
                if (notes.isNotEmpty) ...[
                  const Text('Treatment & Notes', style: TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text(notes.toString()),
                ],
              ],
            ),
    );
  }
}
