import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../repositories/encounter_repository.dart';
import '../../../services/ai_health_service.dart';
import '../../../services/report_analysis_service.dart';

class HealthTimelineScreen extends StatefulWidget {
  const HealthTimelineScreen({super.key});

  @override
  State<HealthTimelineScreen> createState() => _HealthTimelineScreenState();
}

class _HealthTimelineScreenState extends State<HealthTimelineScreen> {
  final EncounterRepository _encounterRepo = EncounterRepository();
  final ReportAnalysisService _reportService = ReportAnalysisService();
  final AiHealthService _aiService = AiHealthService();

  bool _loading = true;
  List<Map<String, dynamic>> _events = [];

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    setState(() => _loading = true);
    final user = Supabase.instance.client.auth.currentUser;
    if (user != null) {
      final results = await Future.wait([
        _encounterRepo.list(patientId: user.id),
        _reportService.loadPatientReports(patientId: user.id),
        _aiService.loadLogs(patientId: user.id),
      ]);

      final merged = <Map<String, dynamic>>[];
      for (final c in results[0]) {
        merged.add({
          'source': 'Doctor Consultation',
          'badge_color': Colors.blue,
          'date': (c['consultation_date'] ?? c['created_at'] ?? '').toString().split('T').first,
          'title': c['diagnosis'] ?? c['chief_complaint'] ?? 'Consultation',
          'subtitle': c['notes'] ?? c['symptoms'] ?? '',
          'raw': c,
        });
      }
      for (final r in results[1]) {
        merged.add({
          'source': 'Verified Report',
          'badge_color': Colors.purple,
          'date': (r['report_date'] ?? r['created_at'] ?? '').toString().split('T').first,
          'title': '${r['report_type'] ?? 'Report'}: ${r['file_name'] ?? ''}',
          'subtitle': r['plain_summary'] ?? '',
          'raw': r,
        });
      }
      for (final l in results[2]) {
        final tags = l['structured_tags'];
        if (tags is Map &&
            (tags['is_timeline_event'] == false ||
                tags['person_scope'] == 'third_person' ||
                tags['is_third_person'] == true)) {
          continue;
        }
        final rawMsg = (l['raw_message'] ?? '').toString().trim();
        final aiReply = (l['ai_reply'] ?? '').toString().trim();
        if (rawMsg.isEmpty && aiReply.isEmpty) continue;
        merged.add({
          'source': 'Patient Log',
          'badge_color': Colors.teal,
          'date': (l['log_date'] ?? l['created_at'] ?? '').toString().split('T').first,
          'title': rawMsg.isNotEmpty ? rawMsg : 'Health Update',
          'subtitle': aiReply,
          'raw': l,
        });
      }

      merged.sort((a, b) => (b['date'] ?? '').toString().compareTo((a['date'] ?? '').toString()));
      if (mounted) {
        setState(() {
          _events = merged;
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
        title: const Text('Health Timeline'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _fetch,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _events.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.timeline_outlined,
                            size: 56, color: Colors.grey),
                        SizedBox(height: 16),
                        Text(
                          'No Timeline Events',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        SizedBox(height: 8),
                        Text(
                          'Consultations, uploaded medical reports, and AI health logs will appear here in chronological order.',
                          style: TextStyle(color: Colors.grey),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _fetch,
                  child: ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: _events.length,
                    itemBuilder: (context, i) {
                      final e = _events[i];
                      final color = e['badge_color'] as Color? ?? Colors.blue;
                      final source = e['source']?.toString() ?? 'Record';
                      final date = e['date']?.toString() ?? '';
                      final title = e['title']?.toString() ?? '';
                      final subtitle = e['subtitle']?.toString() ?? '';

                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: color.withValues(alpha: 0.12),
                            child: Icon(Icons.timeline, color: color),
                          ),
                          title: Text(
                            title,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '$date • $source',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: color,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (subtitle.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    subtitle,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
    );
  }
}
