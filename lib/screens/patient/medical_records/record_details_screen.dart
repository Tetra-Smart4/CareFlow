import 'package:flutter/material.dart';

class RecordDetailsScreen extends StatelessWidget {
  final Map<String, dynamic>? record;

  const RecordDetailsScreen({super.key, this.record});

  @override
  Widget build(BuildContext context) {
    final routeArgs = ModalRoute.of(context)?.settings.arguments;
    final args = record ??
        (routeArgs is Map<String, dynamic>
            ? routeArgs
            : (routeArgs is Map ? Map<String, dynamic>.from(routeArgs) : null));

    final title = (args?['title'] ??
            args?['diagnosis'] ??
            args?['chief_complaint'] ??
            'Medical Record')
        .toString();
    final date = (args?['date'] ??
            args?['consultation_date'] ??
            args?['created_at'] ??
            '')
        .toString()
        .split('T')
        .first;
    final rawDoctor =
        (args?['doctor_name'] ?? args?['doctor']?['full_name'] ?? '')
            .toString()
            .trim();
    final doctor = rawDoctor.isEmpty
        ? ''
        : (rawDoctor.toLowerCase().startsWith('dr.')
            ? rawDoctor
            : 'Dr. $rawDoctor');
    final clinicName = (args?['clinic_name'] ?? '').toString().trim();
    final diagnosis = (args?['diagnosis'] ?? '').toString().trim();
    final notes =
        (args?['notes'] ?? args?['treatment_plan'] ?? '').toString().trim();
    final symptoms =
        (args?['symptoms'] ?? args?['chief_complaint'] ?? '').toString().trim();
    final followUpDate = (args?['follow_up_date'] ?? '').toString().trim();
    final prescriptions = args?['prescriptions'] is List
        ? List<Map<String, dynamic>>.from(args!['prescriptions'])
        : <Map<String, dynamic>>[];

    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: (args == null || args.isEmpty)
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.description_outlined, size: 56, color: Colors.grey),
                    SizedBox(height: 16),
                    Text(
                      'No Record Details',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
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
                if (date.isNotEmpty || doctor.isNotEmpty || clinicName.isNotEmpty)
                  Text(
                    [
                      if (date.isNotEmpty) date,
                      if (doctor.isNotEmpty) doctor,
                      if (clinicName.isNotEmpty) clinicName,
                    ].join(' • '),
                    style: const TextStyle(
                      color: Colors.grey,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                const SizedBox(height: 14),
                if (symptoms.isNotEmpty) ...[
                  const Text(
                    'Symptoms',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 4),
                  Text(symptoms),
                  const SizedBox(height: 14),
                ],
                if (diagnosis.isNotEmpty) ...[
                  const Text(
                    'Diagnosis',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 4),
                  Text(diagnosis),
                  const SizedBox(height: 14),
                ],
                if (prescriptions.isNotEmpty) ...[
                  const Text(
                    'Prescribed Medicines',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  ...prescriptions.map(
                    (m) => Card(
                      child: ListTile(
                        leading: const Icon(Icons.medication_outlined),
                        title: Text(
                          '${m['medicine_name'] ?? 'Medicine'}${m['dosage'] != null ? ' (${m['dosage']})' : ''}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          [
                            if ((m['frequency'] ?? '').toString().isNotEmpty)
                              m['frequency'].toString(),
                            if ((m['duration'] ?? '').toString().isNotEmpty)
                              m['duration'].toString(),
                            if ((m['instructions'] ?? '').toString().isNotEmpty)
                              m['instructions'].toString(),
                          ].join(' • '),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                if (notes.isNotEmpty) ...[
                  const Text(
                    'Treatment, Lab Tests & Advice',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 4),
                  Text(notes),
                  const SizedBox(height: 14),
                ],
                if (followUpDate.isNotEmpty) ...[
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.event_repeat_rounded),
                      title: const Text(
                        'Scheduled Follow-up',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      subtitle: Text(followUpDate),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                OutlinedButton.icon(
                  onPressed: () =>
                      Navigator.pushNamed(context, '/patient/prescriptions'),
                  icon: const Icon(Icons.receipt_long_outlined),
                  label: const Text('View All Prescriptions'),
                ),
              ],
            ),
    );
  }
}
