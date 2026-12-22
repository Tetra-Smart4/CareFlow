import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../services/notification_service.dart';

class AdminProfileScreen extends StatefulWidget {
  const AdminProfileScreen({super.key});

  @override
  State<AdminProfileScreen> createState() => _AdminProfileScreenState();
}

class _AdminProfileScreenState extends State<AdminProfileScreen> {
  String _name = 'Admin';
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
          if (n.isNotEmpty && mounted) setState(() => _name = n);
        } else {
          final meta = user.userMetadata ?? {};
          final n = meta['full_name'] ?? meta['name'];
          if (n is String && n.trim().isNotEmpty && mounted) {
            setState(() => _name = n.trim());
          }
        }
      } catch (_) {}
    }
  }

  Future<void> _logout() async {
    try {
      await NotificationService.instance.clearCurrentDeviceToken();
    } catch (_) {}
    await Supabase.instance.client.auth.signOut();
    if (mounted) {
      Navigator.pushNamedAndRemoveUntil(context, '/auth/roles', (_) => false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final initial = _name.isNotEmpty ? _name[0].toUpperCase() : 'A';

    return Scaffold(
      appBar: AppBar(title: const Text('Admin Profile')),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          CircleAvatar(
            radius: 38,
            child: Text(initial, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.bold)),
          ),
          const SizedBox(height: 10),
          Center(
            child: Text(
              _name,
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
          const Center(
            child: Text(
              'Clinic Administrator',
              style: TextStyle(color: Colors.grey, fontSize: 13),
            ),
          ),
          const SizedBox(height: 18),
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
              leading: const Icon(Icons.manage_accounts_outlined, size: 22),
              title: const Text('User Management'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pushNamed(context, '/admin/users'),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.notifications_none, size: 22),
              title: const Text('Clinic Notifications'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pushNamed(context, '/admin/notifications'),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.lock_outline, size: 22),
              title: const Text('Change Password'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pushNamed(context, '/auth/forgot'),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.help_outline, size: 22),
              title: const Text('About & Support'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pushNamed(context, '/admin/more'),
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
