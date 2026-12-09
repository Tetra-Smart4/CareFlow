import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../repositories/notification_repository.dart';

class PatientNotificationsScreen extends StatefulWidget {
  final bool? initialLoadingForTesting;
  final List<Map<String, dynamic>>? initialNotificationsForTesting;

  const PatientNotificationsScreen({
    super.key,
    this.initialLoadingForTesting,
    this.initialNotificationsForTesting,
  });

  @override
  State<PatientNotificationsScreen> createState() =>
      _PatientNotificationsScreenState();
}

class _PatientNotificationsScreenState
    extends State<PatientNotificationsScreen> {
  final NotificationRepository _repo = NotificationRepository();
  bool _loading = true;
  List<Map<String, dynamic>> _notifications = [];

  @override
  void initState() {
    super.initState();
    if (widget.initialNotificationsForTesting != null) {
      _notifications = List<Map<String, dynamic>>.from(
        widget.initialNotificationsForTesting!,
      );
    }
    if (widget.initialLoadingForTesting == false) {
      _loading = false;
    } else {
      _fetch();
    }
  }

  Future<void> _fetch() async {
    setState(() => _loading = true);
    User? user;
    try {
      user = Supabase.instance.client.auth.currentUser;
    } catch (_) {}
    if (user != null) {
      try {
        final data = await _repo.list(userId: user.id);
        if (mounted) {
          setState(() {
            _notifications = data;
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
        title: const Text('Notifications'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _fetch,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _notifications.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: const [
                        Icon(Icons.notifications_none,
                            size: 56, color: Colors.grey),
                        SizedBox(height: 16),
                        Text(
                          'No Notifications Yet',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        SizedBox(height: 8),
                        Text(
                          'Appointment updates, medication reminders, and doctor notes will appear here.',
                          style: TextStyle(color: Colors.grey),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _notifications.length,
                  itemBuilder: (context, i) {
                    final n = _notifications[i];
                    final title = n['title'] ?? 'Notification';
                    final msg = n['message'] ?? n['body'] ?? '';

                    return Card(
                      child: ListTile(
                        leading: const CircleAvatar(
                          child: Icon(Icons.notifications_none),
                        ),
                        title: Text(
                          title,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(msg),
                      ),
                    );
                  },
                ),
    );
  }
}
