import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/app_colors.dart';
import '../../../services/notification_service.dart';
import '../../../services/report_analysis_service.dart';

class PatientProfileScreen extends StatefulWidget {
  const PatientProfileScreen({super.key});

  @override
  State<PatientProfileScreen> createState() => _PatientProfileScreenState();
}

class _PatientProfileScreenState extends State<PatientProfileScreen> {
  final ReportAnalysisService _reportService = ReportAnalysisService();

  String _name = 'Patient';
  String _email = '';
  int _reportsCount = 0;
  bool _uploading = false;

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

      try {
        final reports = await _reportService.loadPatientReports(patientId: user.id);
        if (mounted) {
          setState(() => _reportsCount = reports.length);
        }
      } catch (_) {}
    }
  }

  Future<void> _uploadReportFromProfile() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null || _uploading) return;

    try {
      final PlatformFile? file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
      );
      if (file == null) return;

      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not read the selected file.')),
          );
        }
        return;
      }

      if (mounted) setState(() => _uploading = true);

      final ext = (file.extension ??
              (file.name.contains('.') ? file.name.split('.').last : 'pdf'))
          .toLowerCase();
      final mimeType = ext == 'pdf'
          ? 'application/pdf'
          : ext == 'png'
              ? 'image/png'
              : 'image/jpeg';

      final res = await _reportService.uploadAndAnalyze(
        patientId: user.id,
        fileName: file.name,
        bytes: bytes,
        mimeType: mimeType,
      );

      final persistence = res['persistence'] is Map
          ? Map<String, dynamic>.from(res['persistence'] as Map)
          : <String, dynamic>{};
      if (persistence['storage_saved'] != true ||
          persistence['db_saved'] != true) {
        throw Exception('Report save verification failed.');
      }

      await _loadProfile();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.primaryGreen,
            content: Text('Uploaded "${file.name}" permanently to your records.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Upload failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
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
    final initial = _name.isNotEmpty ? _name[0].toUpperCase() : 'P';

    return Scaffold(
      appBar: AppBar(title: const Text('My Profile')),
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
          const SizedBox(height: 18),
          Card(
            child: ListTile(
              leading: const Icon(Icons.upload_file_rounded, color: AppColors.primaryBlue),
              title: const Text('Upload Medical Report / Photo'),
              subtitle: Text(
                _uploading
                    ? 'Uploading to permanent storage...'
                    : '$_reportsCount saved report(s) in your profile',
              ),
              trailing: _uploading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.add_circle_outline, color: AppColors.primaryBlue),
              onTap: _uploading ? null : _uploadReportFromProfile,
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.folder_shared_outlined),
              title: const Text('Medical History & Reports'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pushNamed(context, '/patient/records'),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.emergency_outlined),
              title: const Text('Emergency Contacts'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pushNamed(context, '/patient/emergency'),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.shield_outlined),
              title: const Text('Doctor Access & Consent'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pushNamed(context, '/patient/consent'),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.notifications_none),
              title: const Text('Notifications'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pushNamed(context, '/patient/notifications'),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.tune_rounded),
              title: const Text('Notification Settings'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pushNamed(context, '/notifications/settings'),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.lock_outline),
              title: const Text('Change Password'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pushNamed(context, '/auth/forgot'),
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
