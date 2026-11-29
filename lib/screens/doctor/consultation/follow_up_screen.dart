import 'package:flutter/material.dart';

class DoctorFollowUpScreen extends StatefulWidget {
  const DoctorFollowUpScreen({super.key});

  @override
  State<DoctorFollowUpScreen> createState() => _DoctorFollowUpScreenState();
}

class _DoctorFollowUpScreenState extends State<DoctorFollowUpScreen> {
  bool _scheduleFollowUp = true;
  bool _sendReminder = true;
  final TextEditingController _dateCtrl = TextEditingController();
  final TextEditingController _reasonCtrl = TextEditingController();

  @override
  void dispose() {
    _dateCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: now.add(const Duration(days: 7)),
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null) {
      setState(() {
        _dateCtrl.text = picked.toIso8601String().split('T').first;
      });
    }
  }

  void _complete() {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _scheduleFollowUp
              ? 'Follow-up details saved.'
              : 'No follow-up scheduled.',
        ),
      ),
    );
    Navigator.pop(context, {
      'schedule_follow_up': _scheduleFollowUp,
      'follow_up_date': _dateCtrl.text.trim(),
      'reason': _reasonCtrl.text.trim(),
      'reminder_enabled': _sendReminder,
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Set Follow-up')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SwitchListTile(
            value: _scheduleFollowUp,
            onChanged: (v) => setState(() => _scheduleFollowUp = v),
            title: const Text('Schedule follow-up'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _dateCtrl,
            readOnly: true,
            onTap: _scheduleFollowUp ? _pickDate : null,
            decoration: InputDecoration(
              labelText: 'Follow-up Date',
              hintText: 'Select date (YYYY-MM-DD)',
              suffixIcon: IconButton(
                icon: const Icon(Icons.calendar_today, size: 20),
                onPressed: _scheduleFollowUp ? _pickDate : null,
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _reasonCtrl,
            enabled: _scheduleFollowUp,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'Reason',
              hintText: 'Review symptoms and response to medication',
            ),
          ),
          const SizedBox(height: 12),
          SwitchListTile(
            value: _sendReminder,
            onChanged: _scheduleFollowUp
                ? (v) => setState(() => _sendReminder = v)
                : null,
            title: const Text('Reminder to Patient'),
          ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: _complete,
            child: const Text('Save & Complete'),
          ),
        ],
      ),
    );
  }
}
