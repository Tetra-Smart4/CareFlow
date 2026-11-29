import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../repositories/follow_up_repository.dart';

class DoctorFollowUpsScreen extends StatefulWidget {
  const DoctorFollowUpsScreen({super.key});

  @override
  State<DoctorFollowUpsScreen> createState() => _DoctorFollowUpsScreenState();
}

class _DoctorFollowUpsScreenState extends State<DoctorFollowUpsScreen> {
  final FollowUpRepository _repo = FollowUpRepository();
  bool _loading = true;
  List<Map<String, dynamic>> _followups = [];

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    setState(() => _loading = true);
    final user = Supabase.instance.client.auth.currentUser;
    if (user != null) {
      final data = await _repo.list(doctorId: user.id);
      if (mounted) {
        setState(() {
          _followups = data;
          _loading = false;
        });
      }
    } else {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Follow-up Management'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _fetch,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _followups.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: const [
                        Icon(Icons.event_repeat_outlined,
                            size: 56, color: Colors.grey),
                        SizedBox(height: 16),
                        Text(
                          'No Follow-ups Pending',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        SizedBox(height: 8),
                        Text(
                          'Follow-up reviews scheduled during patient visits will appear here.',
                          style: TextStyle(color: Colors.grey),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _followups.length,
                  itemBuilder: (context, i) {
                    final f = _followups[i];
                    final date = f['due_date'] ?? f['follow_up_date'] ?? '';
                    final reason = f['notes'] ?? f['reason'] ?? 'Follow-up Review';
                    final status = (f['status'] ?? 'Pending').toString();

                    return Card(
                      child: ListTile(
                        leading: const CircleAvatar(
                          child: Icon(Icons.event_repeat),
                        ),
                        title: Text(reason),
                        subtitle: Text('Due: $date'),
                        trailing: Chip(label: Text(status)),
                      ),
                    );
                  },
                ),
    );
  }
}
