import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:careflow/services/appointment_service.dart';

class AppointmentDetailsScreen extends StatefulWidget {
  const AppointmentDetailsScreen({super.key});

  @override
  State<AppointmentDetailsScreen> createState() =>
      _AppointmentDetailsScreenState();
}

class _AppointmentDetailsScreenState extends State<AppointmentDetailsScreen> {
  final AppointmentService _service = AppointmentService();
  bool _checkingIn = false;

  Future<void> _checkIn(String qrToken, {String? clinicId}) async {
    setState(() => _checkingIn = true);
    try {
      await _service.checkInByQr(qrToken, clinicId: clinicId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Checked in successfully! Joined queue.')),
      );
      Navigator.pushReplacementNamed(context, '/patient/queue/live');
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Check-in failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _checkingIn = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final args =
        ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>? ??
            {};

    final doctorName = args['doctor_name'] ??
        args['doctor']?['full_name'] ??
        'Doctor';
    final date = args['appointment_date'] ?? args['date'] ?? 'Upcoming';
    final time = args['appointment_time'] ?? args['time'] ?? '10:00 AM';
    final status = (args['status'] ?? 'Scheduled').toString().toUpperCase();
    final tokenNo = args['token_no']?.toString();
    final clinicId = args['clinic_id']?.toString();
    final qrToken = args['qr_token']?.toString() ?? '';
    final reason = args['reason'] ?? args['chief_complaint'] ?? 'General Consultation';

    return Scaffold(
      appBar: AppBar(title: const Text('Appointment Details')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  const CircleAvatar(
                    radius: 36,
                    child: Icon(Icons.person, size: 40),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    doctorName,
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Chip(label: Text(status)),
                  const Divider(height: 32),
                  ListTile(
                    leading: const Icon(Icons.calendar_today),
                    title: const Text('Date & Time'),
                    subtitle: Text('$date at $time'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.medical_services_outlined),
                    title: const Text('Reason / Chief Complaint'),
                    subtitle: Text(reason),
                  ),
                  if (tokenNo != null)
                    ListTile(
                      leading: const Icon(Icons.confirmation_number_outlined),
                      title: const Text('Queue Token Number'),
                      subtitle: Text(
                        '#$tokenNo',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Colors.blue,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  const Text(
                    'QR Check-In Pass',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.grey.shade200),
                    ),
                    child: Column(
                      children: [
                        if (qrToken.isNotEmpty)
                          QrImageView(
                            data: qrToken,
                            version: QrVersions.auto,
                            size: 180.0,
                            backgroundColor: Colors.white,
                          )
                        else
                          const Icon(Icons.qr_code_2, size: 100, color: Colors.black87),
                        const SizedBox(height: 8),
                        Text(
                          qrToken.isNotEmpty ? qrToken : 'Pending server QR token',
                          style: const TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: Colors.grey,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (status != 'COMPLETED' && status != 'CANCELLED' && qrToken.isNotEmpty)
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: _checkingIn
                            ? null
                            : () => _checkIn(qrToken, clinicId: clinicId),
                        icon: _checkingIn
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.how_to_reg),
                        label: Text(_checkingIn ? 'Checking In...' : 'Self Check-in Now'),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
