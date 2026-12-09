import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:careflow/services/prescription_service.dart';

class PrescriptionsScreen extends StatefulWidget {
  final bool? initialLoadingForTesting;
  final List<Map<String, dynamic>>? initialPrescriptionsForTesting;

  const PrescriptionsScreen({
    super.key,
    this.initialLoadingForTesting,
    this.initialPrescriptionsForTesting,
  });

  @override
  State<PrescriptionsScreen> createState() => _PrescriptionsScreenState();
}

class _PrescriptionsScreenState extends State<PrescriptionsScreen> {
  final PrescriptionService _service = PrescriptionService();
  bool _loading = true;
  List<Map<String, dynamic>> _prescriptions = [];

  @override
  void initState() {
    super.initState();
    if (widget.initialPrescriptionsForTesting != null) {
      _prescriptions =
          List<Map<String, dynamic>>.from(widget.initialPrescriptionsForTesting!);
    }
    if (widget.initialLoadingForTesting == false) {
      _loading = false;
    } else {
      _fetch();
    }
  }

  Future<void> _fetch() async {
    setState(() => _loading = true);
    User? user;
    try {
      user = Supabase.instance.client.auth.currentUser;
    } catch (_) {}
    if (user != null) {
      try {
        final list = await _service.load(patientId: user.id);
        if (mounted) setState(() => _prescriptions = list);
      } catch (_) {}
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Prescriptions'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _fetch),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _prescriptions.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: const [
                        Icon(
                          Icons.receipt_long_outlined,
                          size: 56,
                          color: Colors.grey,
                        ),
                        SizedBox(height: 16),
                        Text(
                          'No Prescriptions Found',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        SizedBox(height: 8),
                        Text(
                          'Digital prescriptions issued by your doctors will appear here.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _prescriptions.length,
                  itemBuilder: (context, index) {
                    final item = _prescriptions[index];
                    final date = item['created_at']?.toString().split('T').first ??
                        item['start_date']?.toString() ??
                        item['date']?.toString() ??
                        '';
                    final medName = (item['medicine_name'] ?? '').toString().trim();
                    final dosage = (item['dosage'] ?? '').toString().trim();
                    final frequency = (item['frequency'] ?? '').toString().trim();
                    final doctor = (item['doctor_name'] ?? '').toString().trim();
                    final title = medName.isNotEmpty
                        ? (dosage.isNotEmpty ? '$medName ($dosage)' : medName)
                        : (doctor.isNotEmpty ? doctor : 'Prescription');
                    final instructions = (item['instructions'] ?? '').toString().trim();
                    final subtitleParts = [
                      if (date.isNotEmpty) date,
                      if (doctor.isNotEmpty && medName.isNotEmpty)
                        (doctor.toLowerCase().startsWith('dr.')
                            ? doctor
                            : 'Dr. $doctor'),
                      if (frequency.isNotEmpty) frequency,
                      if (instructions.isNotEmpty) instructions else 'Follow prescribed dosage',
                    ];

                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: ListTile(
                        leading: const CircleAvatar(
                          child: Icon(Icons.receipt_long),
                        ),
                        title: Text(
                          title,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(subtitleParts.join(' • ')),
                        isThreeLine: true,
                        trailing: OutlinedButton(
                          onPressed: () => Navigator.pushNamed(
                            context,
                            '/patient/prescriptions/detail',
                            arguments: item,
                          ),
                          child: const Text('View'),
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
