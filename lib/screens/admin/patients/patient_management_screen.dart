import 'package:flutter/material.dart';
import '../../../repositories/patient_repository.dart';

class PatientManagementScreen extends StatefulWidget {
  const PatientManagementScreen({super.key});

  @override
  State<PatientManagementScreen> createState() =>
      _PatientManagementScreenState();
}

class _PatientManagementScreenState extends State<PatientManagementScreen> {
  final PatientRepository _repo = PatientRepository();
  bool _loading = true;
  List<Map<String, dynamic>> _patients = [];

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    setState(() => _loading = true);
    final data = await _repo.list();
    if (mounted) {
      setState(() {
        _patients = data;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Patient Management'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: 'Add Patient',
            onPressed: () => Navigator.pushNamed(context, '/admin/patients/add'),
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _fetch,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _patients.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.person_search_outlined,
                            size: 56, color: Colors.grey),
                        const SizedBox(height: 16),
                        const Text(
                          'No Patients Registered',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Registered patients and their medical files will appear here.',
                          style: TextStyle(color: Colors.grey),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 20),
                        ElevatedButton.icon(
                          onPressed: () =>
                              Navigator.pushNamed(context, '/admin/patients/add'),
                          icon: const Icon(Icons.person_add),
                          label: const Text('Add Patient'),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _patients.length,
                  itemBuilder: (context, i) {
                    final p = _patients[i];
                    final name = p['full_name'] ?? 'Patient';
                    final phone = p['phone']?.toString() ?? '';
                    final gender = p['gender']?.toString() ?? '';
                    final age = p['age']?.toString() ?? '';

                    final details = [
                      if (phone.isNotEmpty) phone,
                      if (gender.isNotEmpty) gender,
                      if (age.isNotEmpty) '$age yrs',
                    ].join(' • ');

                    return Card(
                      child: ListTile(
                        leading: const CircleAvatar(
                          child: Icon(Icons.person_outline),
                        ),
                        title: Text(
                          name,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(details.isNotEmpty ? details : 'Active'),
                        trailing: const Icon(Icons.chevron_right),
                      ),
                    );
                  },
                ),
    );
  }
}
