import 'package:flutter/material.dart';

class SymptomsScreen extends StatefulWidget {
  const SymptomsScreen({super.key});

  @override
  State<SymptomsScreen> createState() => _SymptomsScreenState();
}

class _SymptomsScreenState extends State<SymptomsScreen> {
  final TextEditingController _complaintCtrl = TextEditingController();
  final TextEditingController _durationCtrl = TextEditingController();
  final TextEditingController _notesCtrl = TextEditingController();

  @override
  void dispose() {
    _complaintCtrl.dispose();
    _durationCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Symptoms & Chief Complaint')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _complaintCtrl,
            decoration: const InputDecoration(
              labelText: 'Chief Complaint',
              hintText: 'e.g. Fever, headache, abdominal pain',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _durationCtrl,
            decoration: const InputDecoration(
              labelText: 'Duration',
              hintText: 'e.g. 2 days, 1 week',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _notesCtrl,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'Clinical Symptoms & History',
              hintText: 'Enter detailed symptoms and patient history...',
            ),
          ),
          const SizedBox(height: 20),
          ElevatedButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Save Symptoms'),
          ),
        ],
      ),
    );
  }
}
