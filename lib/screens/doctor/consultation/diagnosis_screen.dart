import 'package:flutter/material.dart';

class DiagnosisScreen extends StatefulWidget {
  const DiagnosisScreen({super.key});

  @override
  State<DiagnosisScreen> createState() => _DiagnosisScreenState();
}

class _DiagnosisScreenState extends State<DiagnosisScreen> {
  final _diagnosisCtrl = TextEditingController();
  final _icdCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  @override
  void dispose() {
    _diagnosisCtrl.dispose();
    _icdCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  void _save() {
    Navigator.pop(context, {
      'diagnosis': _diagnosisCtrl.text.trim(),
      'icd_code': _icdCtrl.text.trim(),
      'notes': _notesCtrl.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Diagnosis')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _diagnosisCtrl,
            decoration: const InputDecoration(
              labelText: 'Primary Diagnosis',
              hintText: 'Enter diagnosis',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _icdCtrl,
            decoration: const InputDecoration(
              labelText: 'ICD Code (Optional)',
              hintText: 'e.g. J06.9',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _notesCtrl,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'Doctor Notes',
              hintText: 'Clinical observations and care plan',
            ),
          ),
          const SizedBox(height: 18),
          ElevatedButton(onPressed: _save, child: const Text('Save Diagnosis')),
        ],
      ),
    );
  }
}
