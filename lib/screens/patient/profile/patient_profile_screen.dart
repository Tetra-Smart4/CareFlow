import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_colors.dart';
import '../../../data/local/careflow_local_db.dart';
import '../../../services/notification_service.dart';
import '../../../services/offline_file_cache_service.dart';
import '../../../services/report_analysis_service.dart';

class PatientProfileScreen extends StatefulWidget {
  final String? initialNameForTesting;
  final String? initialPhoneForTesting;
  final String? initialEmailForTesting;
  final int? initialReportsCountForTesting;
  final int? initialUnreadCountForTesting;
  final bool skipInitialLoadForTesting;

  const PatientProfileScreen({
    super.key,
    this.initialNameForTesting,
    this.initialPhoneForTesting,
    this.initialEmailForTesting,
    this.initialReportsCountForTesting,
    this.initialUnreadCountForTesting,
    this.skipInitialLoadForTesting = false,
  });

  @override
  State<PatientProfileScreen> createState() => _PatientProfileScreenState();
}

class _PatientProfileScreenState extends State<PatientProfileScreen> {
  final ReportAnalysisService _reportService = ReportAnalysisService();

  String _name = 'Patient';
  String _phone = '';
  String _email = '';
  int _reportsCount = 0;
  int _unreadCount = 0;
  int _cachedCount = 0;
  bool _uploading = false;
  bool _clearingCache = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialNameForTesting != null) _name = widget.initialNameForTesting!;
    if (widget.initialPhoneForTesting != null) _phone = widget.initialPhoneForTesting!;
    if (widget.initialEmailForTesting != null) _email = widget.initialEmailForTesting!;
    if (widget.initialReportsCountForTesting != null) {
      _reportsCount = widget.initialReportsCountForTesting!;
      _cachedCount = widget.initialReportsCountForTesting!;
    }
    if (widget.initialUnreadCountForTesting != null) {
      _unreadCount = widget.initialUnreadCountForTesting!;
    }
    if (!widget.skipInitialLoadForTesting) {
      _loadProfile();
    }
  }

  SupabaseClient? get _safeClient {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadProfile() async {
    final client = _safeClient;
    final user = client?.auth.currentUser;
    if (client == null || user == null) return;

    _email = user.email ?? '';
    try {
      final profile = await client
          .from('profiles')
          .select('full_name, phone, phone_normalized')
          .eq('id', user.id)
          .maybeSingle();
      if (profile != null && mounted) {
        final n = (profile['full_name'] ?? '').toString().trim();
        final p = (profile['phone_normalized'] ?? profile['phone'] ?? '')
            .toString()
            .trim();
        setState(() {
          if (n.isNotEmpty) _name = n;
          if (p.isNotEmpty) _phone = p;
        });
      }
    } catch (_) {
      final meta = user.userMetadata ?? {};
      final n = (meta['full_name'] ?? meta['name'] ?? '').toString().trim();
      final p = (meta['phone'] ?? '').toString().trim();
      if (mounted) {
        setState(() {
          if (n.isNotEmpty) _name = n;
          if (p.isNotEmpty) _phone = p;
        });
      }
    }

    try {
      final reports = await _reportService.loadPatientReports(patientId: user.id);
      if (mounted) setState(() => _reportsCount = reports.length);
    } catch (_) {}

    try {
      final db = await CareFlowLocalDb.getInstance();
      final cachedReports = await db.getReportExtractions(user.id);
      if (mounted) setState(() => _cachedCount = cachedReports.length);
    } catch (_) {}

    try {
      final unreadRows = await client
          .from('careflow_notifications')
          .select('id')
          .eq('user_id', user.id)
          .eq('is_read', false)
          .limit(50);
      if (mounted) setState(() => _unreadCount = (unreadRows as List).length);
    } catch (_) {}
  }

  Future<void> _editProfileName() async {
    final ctrl = TextEditingController(text: _name);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Name'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Full Name',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (updated == null || updated.isEmpty) return;

    setState(() => _name = updated);
    try {
      final client = _safeClient;
      final user = client?.auth.currentUser;
      if (client != null && user != null) {
        await client
            .from('profiles')
            .update({'full_name': updated})
            .eq('id', user.id);
      }
    } catch (_) {}
  }

  Future<void> _uploadReportFromProfile() async {
    final user = _safeClient?.auth.currentUser;
    if (user == null || _uploading) return;

    try {
      final PlatformFile? file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return;

      if (mounted) setState(() => _uploading = true);
      final ext = (file.extension ??
              (file.name.contains('.') ? file.name.split('.').last : 'pdf'))
          .toLowerCase();
      final mimeType = ext == 'pdf'
          ? 'application/pdf'
          : ext == 'png'
              ? 'image/png'
              : 'image/jpeg';

      await _reportService.uploadAndAnalyze(
        patientId: user.id,
        fileName: file.name,
        bytes: bytes,
        mimeType: mimeType,
      );
      await _loadProfile();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.primaryGreen,
            content: Text('Saved "${file.name}" permanently to your vault.'),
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

  Future<void> _clearOfflineCache() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear Offline Cache?'),
        content: const Text(
          'This removes temporary downloaded copies on this phone. Your permanent reports and medicine logs stay safe in your CareFlow account.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear Cache'),
          ),
        ],
      ),
    );
    if (confirm != true || _clearingCache) return;

    setState(() => _clearingCache = true);
    try {
      final uid = _safeClient?.auth.currentUser?.id;
      if (uid != null) {
        await OfflineFileCacheService.instance.clearUserCache(uid);
      }
      if (mounted) {
        setState(() {
          _cachedCount = 0;
          _clearingCache = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Offline cache cleared safely.')),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _clearingCache = false);
    }
  }

  Future<void> _logout() async {
    try {
      await NotificationService.instance.clearCurrentDeviceToken();
    } catch (_) {}
    final client = _safeClient;
    if (client != null) {
      await client.auth.signOut();
    }
    if (mounted) {
      Navigator.pushNamedAndRemoveUntil(context, '/auth/login', (_) => false);
    }
  }

  Widget _groupCard(List<Widget> children) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: Colors.white,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: AppColors.border),
        ),
        child: Column(
          children: [
            for (int i = 0; i < children.length; i++) ...[
              children[i],
              if (i < children.length - 1)
                const Divider(height: 1, indent: 56, endIndent: 16),
            ],
          ],
        ),
      ),
    );
  }

  Widget _sectionLabel(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
      child: Text(
        text.toUpperCase(),
        style: const TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.6,
          color: AppColors.textSecondary,
        ),
      ),
    );
  }

  Widget _rowTile({
    Key? key,
    required IconData icon,
    required Color iconBg,
    required Color iconColor,
    required String title,
    String? subtitle,
    Widget? trailing,
    required VoidCallback? onTap,
  }) {
    return ListTile(
      key: key,
      minTileHeight: 58,
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: iconBg,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Icon(icon, color: iconColor, size: 20),
      ),
      title: Text(
        title,
        style: const TextStyle(
          fontSize: 14.5,
          fontWeight: FontWeight.w700,
          color: AppColors.textPrimary,
        ),
      ),
      subtitle: subtitle != null
          ? Text(
              subtitle,
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            )
          : null,
      trailing: trailing ??
          const Icon(
            Icons.chevron_right_rounded,
            color: AppColors.textSecondary,
          ),
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    final initial = _name.trim().isNotEmpty ? _name.trim()[0].toUpperCase() : 'P';

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        leading: IconButton(
          key: const Key('profile_back_btn'),
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
          onPressed: () => Navigator.maybePop(context),
        ),
        title: const Text('Profile & Settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          // 1. Compact Profile Header
          Container(
            key: const Key('profile_header_card'),
            padding: const EdgeInsets.all(16),
            margin: const EdgeInsets.only(bottom: 18),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    gradient: AppColors.primaryGradient,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    initial,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      if (_phone.isNotEmpty)
                        Text(
                          _phone,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      if (_email.isNotEmpty)
                        Text(
                          _email,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
                OutlinedButton(
                  key: const Key('profile_edit_btn'),
                  onPressed: _editProfileName,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(64, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  child: const Text('Edit'),
                ),
              ],
            ),
          ),

          // 2. Messages & Notifications
          _sectionLabel('Messages & Notifications'),
          _groupCard([
            _rowTile(
              key: const Key('profile_messages_tile'),
              icon: Icons.notifications_active_outlined,
              iconBg: const Color(0xFFEFF6FF),
              iconColor: AppColors.primaryBlue,
              title: 'Messages & Notifications',
              subtitle: _unreadCount > 0
                  ? '$_unreadCount unread alert${_unreadCount == 1 ? '' : 's'}'
                  : 'View clinic updates & missed-dose alerts',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_unreadCount > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.error,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '$_unreadCount',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  const SizedBox(width: 4),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: AppColors.textSecondary,
                  ),
                ],
              ),
              onTap: () => Navigator.pushNamed(context, '/patient/notifications'),
            ),
            _rowTile(
              key: const Key('profile_manage_notifications_tile'),
              icon: Icons.tune_rounded,
              iconBg: const Color(0xFFF1F5F9),
              iconColor: const Color(0xFF334155),
              title: 'Manage Notifications',
              subtitle: 'Exact alarms, quiet hours & reminder preferences',
              onTap: () => Navigator.pushNamed(context, '/notifications/settings'),
            ),
          ]),

          // 3. Emergency Contacts & Alerts
          _sectionLabel('Emergency Contacts & Alerts'),
          _groupCard([
            _rowTile(
              key: const Key('profile_emergency_tile'),
              icon: Icons.emergency_outlined,
              iconBg: const Color(0xFFFEF2F2),
              iconColor: AppColors.error,
              title: 'Emergency Contacts & Alerts',
              subtitle: 'Linked caretakers, Call Now, missed-dose alerts & SOS 108/112',
              onTap: () => Navigator.pushNamed(context, '/patient/emergency'),
            ),
            _rowTile(
              icon: Icons.shield_outlined,
              iconBg: const Color(0xFFECFDF5),
              iconColor: AppColors.primaryGreen,
              title: 'Doctor Access & Consent',
              subtitle: 'Control which doctors can view your reports',
              onTap: () => Navigator.pushNamed(context, '/patient/consent'),
            ),
          ]),

          // 4. Security & Change Password
          _sectionLabel('Security & Password'),
          _groupCard([
            _rowTile(
              key: const Key('profile_change_password_tile'),
              icon: Icons.lock_outline_rounded,
              iconBg: const Color(0xFFEEF2FF),
              iconColor: const Color(0xFF4F46E5),
              title: 'Change Password',
              subtitle: 'Free Email OTP verification. SMS OTP requires a paid SMS gateway.',
              onTap: () => Navigator.pushNamed(context, '/auth/forgot'),
            ),
          ]),

          // 5. Offline Data & Saved Reports
          _sectionLabel('Offline Data & Saved Reports'),
          _groupCard([
            _rowTile(
              icon: Icons.folder_shared_outlined,
              iconBg: const Color(0xFFF0FDF4),
              iconColor: AppColors.primaryGreen,
              title: 'Permanent Report Vault',
              subtitle: '$_reportsCount saved report${_reportsCount == 1 ? '' : 's'}',
              onTap: () => Navigator.pushNamed(context, '/patient/records'),
            ),
            _rowTile(
              icon: Icons.upload_file_rounded,
              iconBg: const Color(0xFFEFF6FF),
              iconColor: AppColors.primaryBlue,
              title: 'Upload Report / Photo',
              subtitle: _uploading
                  ? 'Saving permanently...'
                  : 'Add lab reports, urine/thyroid tests or prescriptions',
              trailing: _uploading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(
                      Icons.add_circle_outline,
                      color: AppColors.primaryBlue,
                    ),
              onTap: _uploading ? null : _uploadReportFromProfile,
            ),
            _rowTile(
              key: const Key('profile_clear_cache_tile'),
              icon: Icons.cleaning_services_outlined,
              iconBg: const Color(0xFFFFFBEB),
              iconColor: const Color(0xFFB45309),
              title: 'Clear Offline Cache',
              subtitle: '$_cachedCount cached item${_cachedCount == 1 ? '' : 's'} on this device',
              trailing: _clearingCache
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text(
                      'Clear',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFFB45309),
                      ),
                    ),
              onTap: _clearingCache ? null : _clearOfflineCache,
            ),
          ]),

          // 6. Sign Out
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const Key('profile_sign_out_btn'),
              onPressed: _logout,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.error,
                side: BorderSide(color: AppColors.error.withValues(alpha: 0.45)),
                minimumSize: const Size.fromHeight(50),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: const Icon(Icons.logout_rounded),
              label: const Text(
                'Sign Out',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
