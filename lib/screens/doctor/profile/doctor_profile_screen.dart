import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class DoctorProfileScreen extends StatefulWidget {
  const DoctorProfileScreen({super.key});

  @override
  State<DoctorProfileScreen> createState() => _DoctorProfileScreenState();
}

class _DoctorProfileScreenState extends State<DoctorProfileScreen> {
  String _doctorName = 'Doctor';
  String _email = '';

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    final client = Supabase.instance.client;
    final user = client.auth.currentUser;
    if (user != null) {
      _email = user.email ?? '';
      try {
        final profile = await client
            .from('profiles')
            .select('full_name')
            .eq('id', user.id)
            .maybeSingle();
        if (profile != null && profile['full_name'] != null) {
          final n = profile['full_name'].toString().trim();
          if (n.isNotEmpty && mounted) {
            setState(() {
              _doctorName = n.toLowerCase().startsWith('dr.') ? n : 'Dr. $n';
            });
          }
        } else {
          final meta = user.userMetadata ?? {};
          final n = meta['full_name'] ?? meta['name'];
          if (n is String && n.trim().isNotEmpty && mounted) {
            setState(() {
              _doctorName = n.toLowerCase().startsWith('dr.') ? n.trim() : 'Dr. ${n.trim()}';
            });
          }
        }
      } catch (_) {}
    }
  }

  Future<void> _logout() async {
    await Supabase.instance.client.auth.signOut();
    if (mounted) {
      Navigator.pushNamedAndRemoveUntil(context, '/auth/login', (_) => false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('My Profile & Availability')),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          const CircleAvatar(radius: 38, child: Icon(Icons.person, size: 38)),
          const SizedBox(height: 10),
          Center(
            child: Text(
              _doctorName,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
          ),
          if (_email.isNotEmpty)
            Center(
              child: Text(
                _email,
                style: const TextStyle(color: Colors.grey, fontSize: 13),
              ),
            ),
          const SizedBox(height: 18),
          Card(
            child: ListTile(
              leading: const Icon(Icons.calendar_month_outlined, size: 22),
              title: const Text('My Schedule & Calendar'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pushNamed(context, '/doctor/calendar'),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.event_note_outlined, size: 22),
              title: const Text('Appointments'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pushNamed(context, '/doctor/appointments'),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.notifications_none, size: 22),
              title: const Text('Notifications'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pushNamed(context, '/doctor/notifications'),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.lock_outline, size: 22),
              title: const Text('Change Password'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pushNamed(context, '/auth/forgot-password'),
            ),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: _logout,
            child: const Text('Logout', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }
}
