import 'package:flutter/material.dart';

class VitalsScreen extends StatelessWidget {
  const VitalsScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Record Vitals')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final x in [
          ('Blood Pressure', 'mmHg'),
          ('Heart Rate', 'bpm'),
          ('Temperature', '°F'),
          ('Weight', 'kg'),
          ('Blood Glucose', 'mg/dL'),
          ('Oxygen Saturation', '%'),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextField(
              decoration: InputDecoration(
                labelText: x.$1,
                hintText: 'Enter ${x.$1} (${x.$2})',
              ),
            ),
          ),
        const SizedBox(height: 12),
        ElevatedButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Save Vitals'),
        ),
      ],
    ),
  );
}
