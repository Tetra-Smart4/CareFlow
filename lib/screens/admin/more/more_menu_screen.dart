import 'package:flutter/material.dart';
import '../../../core/constants/app_constants.dart';

class MoreMenuScreen extends StatelessWidget {
  const MoreMenuScreen({super.key});

  void _showInfo(BuildContext context, String title, String content) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('More & About')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: const Icon(Icons.person_outline, size: 22),
              title: const Text('Admin Profile'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pushNamed(context, '/admin/profile'),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.tune_rounded, size: 22),
              title: const Text('Clinic Settings'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pushNamed(context, '/admin/settings'),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.info_outline, size: 22),
              title: const Text('About CareFlow'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _showInfo(
                context,
                'About CareFlow',
                'CareFlow connects clinics, doctors, and patients with real-time queue tracking, multi-year medical records, and CareFlow AI.',
              ),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.shield_outlined, size: 22),
              title: const Text('Privacy & Data Security'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _showInfo(
                context,
                'Privacy & Data Security',
                'All medical records, prescriptions, and logs are protected with Row-Level Security and explicit patient doctor-access consent controls.',
              ),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.support_agent_outlined, size: 22),
              title: const Text('Contact Support'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _showInfo(
                context,
                'Contact Support',
                'Clinic Support Helpline: ${AppConstants.supportPhone}',
              ),
            ),
          ),
          const Card(
            child: ListTile(
              leading: Icon(Icons.verified_outlined, size: 22),
              title: Text('App Version'),
              trailing: Text('v1.0.0', style: TextStyle(color: Colors.grey)),
            ),
          ),
        ],
      ),
    );
  }
}
