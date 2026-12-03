import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../widgets/doctor/doctor_clinical_brief_card.dart';

class PatientDetailsScreen extends StatefulWidget {
  const PatientDetailsScreen({super.key});

  @override
  State<PatientDetailsScreen> createState() => _PatientDetailsScreenState();
}

class _PatientDetailsScreenState extends State<PatientDetailsScreen> {
  String _patientId = '';
  String _patientName = 'Patient';
  String _phone = '--';
  String _emergencyContact = 'None registered';
  bool _loading = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _initData();
  }

  Future<void> _initData() async {
    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is Map) {
      _patientId = args['id']?.toString() ??
          args['patient_id']?.toString() ??
          '';
      _patientName = args['name']?.toString() ??
          args['full_name']?.toString() ??
          'Patient';
      _phone = args['phone']?.toString() ?? '--';
    } else if (args is String && args.isNotEmpty) {
      _patientId = args;
    }

    if (_patientId.isNotEmpty) {
      try {
        final client = Supabase.instance.client;
        final contacts = await client
            .from('careflow_emergency_contacts')
            .select('name, relationship, phone')
            .eq('patient_id', _patientId)
            .limit(1);
        if (contacts.isNotEmpty) {
          final c = contacts.first;
          final name = c['name'] ?? '';
          final rel = c['relationship'] ?? '';
          final ph = c['phone'] ?? '';
          if (mounted) {
            setState(() {
              _emergencyContact = '$name ${rel.isNotEmpty ? "($rel)" : ""} ${ph.isNotEmpty ? "• $ph" : ""}'.trim();
            });
          }
        }
      } catch (_) {}
    }

    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(_patientName)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // AI 30-Second Clinical Brief Card
          if (_patientId.isNotEmpty)
            DoctorClinicalBriefCard(
              patientId: _patientId,
              patientName: _patientName,
            ),
          const SizedBox(height: 12),
          ListTile(
            title: const Text(
              'Contact Information',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text(_phone.isNotEmpty ? _phone : '--'),
          ),
          ListTile(
            title: const Text(
              'Emergency Contact',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text(_emergencyContact),
          ),
          const ListTile(
            title: Text(
              'Allergies',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text('No recorded allergies'),
          ),
          const ListTile(
            title: Text(
              'Medical Conditions',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text('No chronic conditions recorded'),
          ),
          const SizedBox(height: 16),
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
