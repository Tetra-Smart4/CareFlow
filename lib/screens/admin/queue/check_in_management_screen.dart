import 'package:flutter/material.dart';
import 'package:careflow/services/appointment_service.dart';

class CheckInManagementScreen extends StatefulWidget {
  const CheckInManagementScreen({super.key});

  @override
  State<CheckInManagementScreen> createState() =>
      _CheckInManagementScreenState();
}

class _CheckInManagementScreenState extends State<CheckInManagementScreen> {
  final AppointmentService _service = AppointmentService();
  bool _loading = true;
  List<Map<String, dynamic>> _appointments = [];

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    setState(() => _loading = true);
    final list = await _service.load();
    if (mounted) {
      setState(() {
        _appointments = list.where((a) => a['status'] != 'completed' && a['status'] != 'cancelled').toList();
        _loading = false;
      });
    }
  }

  Future<void> _checkIn(Map<String, dynamic> appt) async {
    final qrToken = appt['qr_token'] ?? 'CF-QR-${appt['id']}';
    try {
      await _service.checkInByQr(qrToken.toString());
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Patient checked in and queued.')),
      );
      _fetch();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Check-in error: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Check-in Management'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _fetch),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _appointments.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: const [
                        Icon(Icons.how_to_reg, size: 56, color: Colors.grey),
                        SizedBox(height: 16),
                        Text(
                          'No Appointments for Check-in',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                        SizedBox(height: 8),
                        Text(
                          'All scheduled appointments are either completed or checked in.',
                          style: TextStyle(color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _appointments.length,
                  itemBuilder: (context, index) {
                    final appt = _appointments[index];
                    final patient = appt['patient_name'] ?? 'Patient';
                    final time = appt['appointment_time'] ?? '';
                    final doctor = appt['doctor_name'] ?? 'Doctor';
                    final isCheckedIn = appt['status'] == 'checked_in';

                    return Card(
                      child: ListTile(
                        title: Text('$patient • $time'),
                        subtitle: Text('Doctor: $doctor • Status: ${appt['status']}'),
                        trailing: isCheckedIn
                            ? const Chip(label: Text('Checked In'))
                            : FilledButton(
                                onPressed: () => _checkIn(appt),
                                child: const Text('Check in'),
                              ),
                      ),
                    );
                  },
                ),
    );
  }
}
