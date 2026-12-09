import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:careflow/services/follow_up_service.dart';

class FollowUpsScreen extends StatefulWidget {
  final bool? initialLoadingForTesting;
  final List<Map<String, dynamic>>? initialFollowUpsForTesting;

  const FollowUpsScreen({
    super.key,
    this.initialLoadingForTesting,
    this.initialFollowUpsForTesting,
  });

  @override
  State<FollowUpsScreen> createState() => _FollowUpsScreenState();
}

class _FollowUpsScreenState extends State<FollowUpsScreen> {
  final FollowUpService _service = FollowUpService();
  bool _loading = true;
  List<Map<String, dynamic>> _followUps = [];

  @override
  void initState() {
    super.initState();
    if (widget.initialFollowUpsForTesting != null) {
      _followUps =
          List<Map<String, dynamic>>.from(widget.initialFollowUpsForTesting!);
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
        final list = await _service.load(patientId: user.id);
        if (mounted) setState(() => _followUps = list);
      } catch (_) {}
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Follow-ups'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _fetch),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _followUps.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: const [
                        Icon(
                          Icons.event_repeat_outlined,
                          size: 56,
                          color: Colors.grey,
                        ),
                        SizedBox(height: 16),
                        Text(
                          'No Follow-ups Scheduled',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        SizedBox(height: 8),
                        Text(
                          'Your scheduled post-consultation reviews will appear here.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _followUps.length,
                  itemBuilder: (context, index) {
                    final item = _followUps[index];
                    final date = item['follow_up_date'] ?? item['date'] ?? '';
                    final doctor = item['doctor_name'] ?? 'Doctor';
                    final notes = item['notes'] ?? 'Scheduled review';
                    final status = item['status'] ?? 'Scheduled';

                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: ListTile(
                        leading: const Icon(Icons.event_repeat),
                        title: Text(
                          doctor,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text('$date • $notes'),
                        trailing: Chip(label: Text(status.toString().toUpperCase())),
                      ),
                    );
                  },
                ),
    );
  }
}
