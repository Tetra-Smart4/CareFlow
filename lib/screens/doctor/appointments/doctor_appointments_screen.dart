import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../repositories/appointment_repository.dart';
import '../patients/doctor_patient_action_helper.dart';

class DoctorAppointmentsScreen extends StatefulWidget {
  const DoctorAppointmentsScreen({super.key});

  @override
  State<DoctorAppointmentsScreen> createState() =>
      _DoctorAppointmentsScreenState();
}

class _DoctorAppointmentsScreenState extends State<DoctorAppointmentsScreen> {
  final AppointmentRepository _repo = AppointmentRepository();
  bool _loading = true;
  List<Map<String, dynamic>> _appointments = [];

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    setState(() => _loading = true);
    User? user;
    try {
      user = Supabase.instance.client.auth.currentUser;
    } catch (_) {}
    if (user != null) {
      try {
        final data = await _repo.list(doctorId: user.id);
        if (mounted) {
          setState(() {
            _appointments = data;
            _loading = false;
          });
        }
        return;
      } catch (_) {}
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Today's Appointments"),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _fetch,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _appointments.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.calendar_today_outlined,
                          size: 56,
                          color: Colors.grey,
                        ),
                        SizedBox(height: 16),
                        Text(
                          'No Appointments Scheduled',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        SizedBox(height: 8),
                        Text(
                          'Appointments booked by patients will appear here.',
                          style: TextStyle(color: Colors.grey),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _appointments.length,
                  itemBuilder: (context, i) {
                    final a = _appointments[i];
                    final patientName = a['patient_name'] ??
                        a['patient']?['full_name'] ??
                        'Patient';
                    final date = a['appointment_date'] ?? a['date'] ?? '';
                    final time = a['appointment_time'] ?? a['time'] ?? '';
                    final reason =
                        a['reason'] ?? a['chief_complaint'] ?? 'Consultation';
                    final status = (a['status'] ?? 'Scheduled').toString();

                    return Card(
                      child: ListTile(
                        leading: const CircleAvatar(
                          child: Icon(Icons.person),
                        ),
                        title: Text(
                          patientName.toString(),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          [
                            if (date.toString().isNotEmpty) date,
                            if (time.toString().isNotEmpty) time,
                            reason,
                          ].join(' • '),
                        ),
                        trailing: Chip(label: Text(status)),
                        onTap: () => showDoctorPatientClinicalSheet(
                          context: context,
                          patientOrAppt: a,
                          onUpdated: _fetch,
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
