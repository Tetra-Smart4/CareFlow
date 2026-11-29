import 'package:flutter/material.dart';
import '../../../widgets/doctor/doctor_clinical_brief_card.dart';

class ConsultationScreen extends StatefulWidget {
  const ConsultationScreen({super.key});

  @override
  State<ConsultationScreen> createState() => _ConsultationScreenState();
}

class _ConsultationScreenState extends State<ConsultationScreen> {
  int step = 0;
  final names = const [
    'Symptoms',
    'Vitals',
    'Examination',
    'Diagnosis',
    'Prescription',
    'Follow-up',
  ];

  @override
  Widget build(BuildContext context) {
    final args = ModalRoute.of(context)?.settings.arguments;
    String patientId = '';
    String patientName = 'Patient';
    if (args is Map) {
      patientId = args['patient_id']?.toString() ??
          args['id']?.toString() ??
          '';
      patientName = args['patient_name']?.toString() ??
          args['name']?.toString() ??
          'Patient';
    } else if (args is String && args.isNotEmpty) {
      patientId = args;
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('New Consultation'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(24),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 16, bottom: 6),
              child: Text(patientName),
            ),
          ),
        ),
      ),
      body: Column(
        children: [
          if (patientId.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: DoctorClinicalBriefCard(
                patientId: patientId,
                patientName: patientName,
              ),
            ),
          SizedBox(
            height: 72,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(10),
              children: [
                for (var i = 0; i < names.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Chip(
                      avatar: CircleAvatar(child: Text('${i + 1}')),
                      label: Text(names[i]),
                      backgroundColor: i == step
                          ? Theme.of(context).colorScheme.primaryContainer
                          : null,
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: _stepWidget(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _stepWidget() {
    switch (step) {
      case 0:
        return _Symptoms(onNext: () => setState(() => step = 1));
      case 1:
        return _Vitals(onNext: () => setState(() => step = 2));
      case 2:
        return _Diagnosis(onNext: () => setState(() => step = 3));
      case 3:
        return _PrescriptionStep(onNext: () => setState(() => step = 4));
      case 4:
        return _FollowUpStep(onNext: () => setState(() => step = 5));
      default:
        return const _Summary();
    }
  }
}

class _Symptoms extends StatelessWidget {
  const _Symptoms({required this.onNext});
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return _Step(
      title: 'Symptoms',
      children: [
        const TextField(
          decoration: InputDecoration(
            labelText: 'Chief Complaint',
            hintText: 'Fever and body pain for 2 days',
          ),
        ),
        const SizedBox(height: 12),
        const TextField(
          maxLines: 4,
          decoration: InputDecoration(
            labelText: 'History of Present Illness',
            hintText: 'Patient complains of fever, headache and mild body pain since 2 days.',
          ),
        ),
        const SizedBox(height: 12),
        const TextField(
          maxLines: 3,
          decoration: InputDecoration(labelText: 'Additional Notes (Optional)'),
        ),
        const Spacer(),
        ElevatedButton(onPressed: onNext, child: const Text('Next')),
      ],
    );
  }
}

class _Vitals extends StatelessWidget {
  const _Vitals({required this.onNext});
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final fields = const [
      ('Blood Pressure', 'mmHg'),
      ('Heart Rate', 'bpm'),
      ('Temperature', '°F'),
      ('Weight', 'kg'),
      ('Blood Glucose', 'mg/dL'),
      ('Oxygen Saturation', '%'),
    ];

    return _Step(
      title: 'Vitals Entry',
      children: [
        for (final item in fields)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: TextField(
              decoration: InputDecoration(
                labelText: item.$1,
                hintText: 'Enter ${item.$1} (${item.$2})',
                isDense: true,
              ),
            ),
          ),
        const Spacer(),
        ElevatedButton(onPressed: onNext, child: const Text('Next')),
      ],
    );
  }
}

class _Diagnosis extends StatelessWidget {
  const _Diagnosis({required this.onNext});
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return _Step(
      title: 'Examination & Diagnosis',
      children: [
        const TextField(
          maxLines: 2,
          decoration: InputDecoration(
            labelText: 'Examination Findings',
            hintText: 'Record physical examination findings...',
          ),
        ),
        const SizedBox(height: 10),
        const TextField(
          decoration: InputDecoration(
            labelText: 'Diagnosis',
            hintText: 'Primary diagnosis',
          ),
        ),
        const SizedBox(height: 10),
        const TextField(
          decoration: InputDecoration(
            labelText: 'ICD Code (Optional)',
            hintText: 'e.g. J06.9',
          ),
        ),
        const SizedBox(height: 10),
        const TextField(
          maxLines: 2,
          decoration: InputDecoration(labelText: 'Doctor Clinical Notes'),
        ),
        const Spacer(),
        ElevatedButton(onPressed: onNext, child: const Text('Next')),
      ],
    );
  }
}

class _PrescriptionStep extends StatefulWidget {
  const _PrescriptionStep({required this.onNext});
  final VoidCallback onNext;

  @override
  State<_PrescriptionStep> createState() => _PrescriptionStepState();
}

class _PrescriptionStepState extends State<_PrescriptionStep> {
  final List<String> _medicines = [];
  final TextEditingController _ctrl = TextEditingController();

  void _add() {
    final t = _ctrl.text.trim();
    if (t.isNotEmpty) {
      setState(() {
        _medicines.add(t);
        _ctrl.clear();
      });
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _Step(
      title: 'Prescription',
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _ctrl,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.medication_outlined),
                  labelText: 'Add Medicine',
                  hintText: 'Medicine name, dosage, duration',
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.add_circle, color: Colors.blue),
              onPressed: _add,
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (_medicines.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(
              child: Text(
                'No medicines added yet.',
                style: TextStyle(color: Colors.grey),
              ),
            ),
          )
        else
          for (int i = 0; i < _medicines.length; i++)
            Card(
              child: ListTile(
                title: Text(_medicines[i]),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                  onPressed: () => setState(() => _medicines.removeAt(i)),
                ),
              ),
            ),
        const Spacer(),
        ElevatedButton(onPressed: widget.onNext, child: const Text('Next')),
      ],
    );
  }
}

class _FollowUpStep extends StatefulWidget {
  const _FollowUpStep({required this.onNext});
  final VoidCallback onNext;

  @override
  State<_FollowUpStep> createState() => _FollowUpStepState();
}

class _FollowUpStepState extends State<_FollowUpStep> {
  bool _scheduleFollowUp = true;
  String _priority = 'Normal';

  @override
  Widget build(BuildContext context) {
    return _Step(
      title: 'Follow-up',
      children: [
        SwitchListTile(
          value: _scheduleFollowUp,
          onChanged: (v) => setState(() => _scheduleFollowUp = v),
          title: const Text('Schedule follow-up'),
        ),
        TextField(
          enabled: _scheduleFollowUp,
          decoration: const InputDecoration(
            labelText: 'Follow-up Date',
            hintText: 'e.g. YYYY-MM-DD',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          enabled: _scheduleFollowUp,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Reason',
            hintText: 'Review symptoms and response to medication',
          ),
        ),
        const SizedBox(height: 12),
        const Text('Priority'),
        const SizedBox(height: 6),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'Normal', label: Text('Normal')),
            ButtonSegment(value: 'Urgent', label: Text('Urgent')),
            ButtonSegment(value: 'As needed', label: Text('As needed')),
          ],
          selected: {_priority},
          onSelectionChanged: (val) {
            if (val.isNotEmpty) setState(() => _priority = val.first);
          },
        ),
        const Spacer(),
        ElevatedButton(
          onPressed: widget.onNext,
          child: const Text('Complete Consultation'),
        ),
      ],
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary();

  @override
  Widget build(BuildContext context) {
    return _Step(
      title: 'Consultation Summary',
      children: [
        const ListTile(
          leading: Icon(Icons.coronavirus),
          title: Text('Symptoms & Complaints'),
          subtitle: Text('Recorded in visit file'),
        ),
        const ListTile(
          leading: Icon(Icons.monitor_heart),
          title: Text('Vitals'),
          subtitle: Text('Recorded during examination'),
        ),
        const ListTile(
          leading: Icon(Icons.medication),
          title: Text('Prescriptions'),
          subtitle: Text('Added to patient chart'),
        ),
        const ListTile(
          leading: Icon(Icons.event_repeat),
          title: Text('Follow-up Review'),
          subtitle: Text('Scheduled if requested'),
        ),
        const Spacer(),
        Row(
          children: [
            Expanded(
              child: ElevatedButton(
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Consultation recorded successfully.')),
                  );
                  Navigator.pushNamedAndRemoveUntil(
                    context,
                    '/doctor/dashboard',
                    (_) => false,
                  );
                },
                child: const Text('Save & Complete Visit'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        ),
      ],
    );
  }
}
