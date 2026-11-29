import 'package:flutter/material.dart';

class DoctorPrescriptionScreen extends StatefulWidget {
  const DoctorPrescriptionScreen({super.key});

  @override
  State<DoctorPrescriptionScreen> createState() =>
      _DoctorPrescriptionScreenState();
}

class _DoctorPrescriptionScreenState extends State<DoctorPrescriptionScreen> {
  final List<String> _medicines = [];
  final TextEditingController _medCtrl = TextEditingController();

  void _add() {
    final text = _medCtrl.text.trim();
    if (text.isNotEmpty) {
      setState(() {
        _medicines.add(text);
        _medCtrl.clear();
      });
    }
  }

  @override
  void dispose() {
    _medCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Prescription')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _medCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Add Medicine',
                    hintText: 'e.g. Amoxicillin 500mg • 1-0-1 • 5 days',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: _add,
                icon: const Icon(Icons.add_circle, color: Colors.blue, size: 32),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_medicines.isEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  children: const [
                    Icon(Icons.medication_outlined, size: 48, color: Colors.grey),
                    SizedBox(height: 12),
                    Text(
                      'No Medicines Added Yet',
                      style: TextStyle(color: Colors.grey, fontWeight: FontWeight.bold),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Type a medicine name and dosage above to add to prescription.',
                      style: TextStyle(color: Colors.grey, fontSize: 12),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            )
          else
            for (int i = 0; i < _medicines.length; i++)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.medication_outlined),
                  title: Text(_medicines[i]),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline, color: Colors.red),
                    onPressed: () => setState(() => _medicines.removeAt(i)),
                  ),
                ),
              ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Save Prescription'),
          ),
        ],
      ),
    );
  }
}
