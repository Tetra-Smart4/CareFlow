import 'package:flutter/material.dart';
import '../../../widgets/doctor/doctor_clinical_brief_card.dart';

class PatientDetailsScreen extends StatelessWidget {
  const PatientDetailsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final args = ModalRoute.of(context)?.settings.arguments;
    String patientId = 'demo-patient';
    String patientName = 'Amit Kumar';
    if (args is Map) {
      patientId = args['id']?.toString() ??
          args['patient_id']?.toString() ??
          'demo-patient';
      patientName = args['name']?.toString() ??
          args['full_name']?.toString() ??
          'Amit Kumar';
    } else if (args is String && args.isNotEmpty) {
      patientId = args;
    }

    return Scaffold(
      appBar: AppBar(title: Text(patientName)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // AI 30-Second Clinical Brief Card
          DoctorClinicalBriefCard(
            patientId: patientId,
            patientName: patientName,
          ),
          const SizedBox(height: 12),
          const ListTile(
            title: Text(
              'Contact Information',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text(
              '+91 98765 43210\namit.kumar@gmail.com\nErnakulam, Kochi',
            ),
          ),
          const ListTile(
            title: Text(
              'Emergency Contact',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text('Suresh Kumar (Father)'),
          ),
          const ListTile(
            title: Text(
              'Allergies',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text('No known allergies'),
          ),
          const ListTile(
            title: Text(
              'Medical Conditions',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text('Type 2 Diabetes (2022)\nHypertension (2023)'),
          ),
          ElevatedButton(
            onPressed: () =>
                Navigator.pushNamed(context, '/doctor/medical-history'),
            child: const Text('View All Records'),
          ),
        ],
      ),
    );
  }
}
