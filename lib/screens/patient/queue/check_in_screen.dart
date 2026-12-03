import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:careflow/services/appointment_service.dart';

class CheckInScreen extends StatefulWidget {
  const CheckInScreen({super.key});

  @override
  State<CheckInScreen> createState() => _CheckInScreenState();
}

class _CheckInScreenState extends State<CheckInScreen> {
  final AppointmentService _service = AppointmentService();
  bool _loading = true;
  bool _submitting = false;
  Map<String, dynamic>? _appointment;

  @override
  void initState() {
    super.initState();
    _loadUpcomingAppointment();
  }

  Future<void> _loadUpcomingAppointment() async {
    setState(() => _loading = true);
    final user = Supabase.instance.client.auth.currentUser;
    if (user != null) {
      final list = await _service.load(patientId: user.id);
      final active = list.where((a) {
        final s = a['status']?.toString().toLowerCase();
        return s != 'completed' && s != 'cancelled';
      }).toList();

      if (active.isNotEmpty && mounted) {
        setState(() => _appointment = active.first);
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _performCheckIn() async {
    if (_appointment == null) return;
    setState(() => _submitting = true);
    final qrToken = _appointment!['qr_token'] ?? 'CF-QR-${_appointment!['id']}';
    try {
      await _service.checkInByQr(qrToken.toString());
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Check-in confirmed! You are now in the live queue.')),
      );
      Navigator.pushReplacementNamed(context, '/patient/queue/live');
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Check-in failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Clinic Check-in')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _appointment == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          Icons.qr_code_scanner,
                          size: 60,
                          color: Colors.grey,
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'No Active Appointment',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'You do not have any active appointments ready for check-in.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.grey),
                        ),
                        const SizedBox(height: 20),
                        ElevatedButton.icon(
                          onPressed: () => Navigator.pushNamed(
                            context,
                            '/patient/appointments/book',
                          ),
                          icon: const Icon(Icons.add),
                          label: const Text('Book an Appointment'),
                        ),
                      ],
                    ),
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      Card(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            children: [
                              ListTile(
                                leading: const CircleAvatar(
                                  child: Icon(Icons.person),
                                ),
                                title: Text(
                                  _appointment!['doctor_name'] ?? 'Doctor Consultation',
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                ),
                                subtitle: Text(
                                  '${_appointment!['appointment_date'] ?? ''} at ${_appointment!['appointment_time'] ?? ''}\nStatus: ${_appointment!['status'] ?? 'Scheduled'}',
                                ),
                              ),
                              if (_appointment!['token_no'] != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Text(
                                    'Token: #${_appointment!['token_no']}',
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.blue,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const Spacer(),
                      const Icon(
                        Icons.door_front_door_outlined,
                        size: 64,
                        color: Colors.teal,
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'Have you arrived at the clinic?',
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Tap below to check in, confirm your token, and enter the live queue.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey),
                      ),
                      const SizedBox(height: 24),
                      SizedBox(
                        width: double.infinity,
                        height: 50,
                        child: ElevatedButton(
                          onPressed: _submitting ? null : _performCheckIn,
                          child: _submitting
                              ? const CircularProgressIndicator(color: Colors.white)
                              : const Text(
                                  'Check In Now',
                                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                                ),
                        ),
                      ),
                      const SizedBox(height: 30),
                    ],
                  ),
                ),
    );
  }
}
