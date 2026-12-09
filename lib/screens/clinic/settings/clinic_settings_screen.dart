import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/color_tokens.dart';
import '../../../repositories/clinic_repository.dart';
import '../../../services/auth_service.dart';

/// Interactive Clinic Settings screen accessible via More -> Clinic Settings
/// (`/clinic/settings`).
class ClinicSettingsScreen extends StatefulWidget {
  final bool? initialLoadingForTesting;

  const ClinicSettingsScreen({super.key, this.initialLoadingForTesting});

  @override
  State<ClinicSettingsScreen> createState() => _ClinicSettingsScreenState();
}

class _ClinicSettingsScreenState extends State<ClinicSettingsScreen> {
  final ClinicRepository _clinicRepo = ClinicRepository();

  bool _isLoading = true;
  String? _clinicUuid;
  String _clinicName = 'CareFlow Clinic';
  String _servicesSummary = 'General Medicine, Family Care, Lab Diagnostics';
  String _workingHours = 'Mon - Sat • 09:00 AM - 08:00 PM';
  int _slotMinutes = 15;
  bool _autoConfirmCheckIn = true;
  bool _lowStockAlerts = true;
  bool _patientNotifications = true;

  @override
  void initState() {
    super.initState();
    if (widget.initialLoadingForTesting == false) {
      _isLoading = false;
    } else {
      _loadClinicSettings();
    }
  }

  Future<void> _loadClinicSettings() async {
    try {
      final user = Supabase.instance.client.auth.currentUser;
      final clinicId = await _clinicRepo.getCurrentUserClinicId() ?? user?.id;
      if (clinicId != null && clinicId.isNotEmpty) {
        final row = await _clinicRepo.getById(clinicId);
        if (row != null && mounted) {
          final specs = row['specialties'];
          setState(() {
            _clinicUuid = row['id']?.toString();
            final n = row['name']?.toString().trim();
            if (n != null && n.isNotEmpty) _clinicName = n;
            if (specs is List && specs.isNotEmpty) {
              _servicesSummary = specs.join(', ');
            } else if (specs is String && specs.trim().isNotEmpty) {
              _servicesSummary = specs.trim();
            }
          });
        }
      }
    } catch (_) {
      // Safe fallback when Supabase isn't initialized in widget tests.
    }
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _editServices() async {
    final ctrl = TextEditingController(text: _servicesSummary);
    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clinic Services & Specialties'),
        content: TextField(
          controller: ctrl,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Services (comma-separated)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (save == true && ctrl.text.trim().isNotEmpty) {
      final list = ctrl.text
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      try {
        if (_clinicUuid != null && _clinicUuid!.isNotEmpty) {
          await Supabase.instance.client
              .from('clinics')
              .update({'specialties': list})
              .eq('id', _clinicUuid!);
        }
      } catch (_) {}
      if (mounted) {
        setState(() => _servicesSummary = list.join(', '));
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Clinic services updated')),
        );
      }
    }
    ctrl.dispose();
  }

  Future<void> _editWorkingHours() async {
    final ctrl = TextEditingController(text: _workingHours);
    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Working Hours'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: 'Clinic Schedule',
            hintText: 'e.g. Mon - Sat • 09:00 AM - 08:00 PM',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (save == true && ctrl.text.trim().isNotEmpty && mounted) {
      setState(() => _workingHours = ctrl.text.trim());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Working hours updated')),
      );
    }
    ctrl.dispose();
  }

  Future<void> _editAppointmentRules() async {
    var tempSlot = _slotMinutes;
    var tempAuto = _autoConfirmCheckIn;
    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Appointment & Queue Rules'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Default Consultation Slot',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [10, 15, 20, 30].map((m) {
                  final selected = tempSlot == m;
                  return ChoiceChip(
                    label: Text('$m min'),
                    selected: selected,
                    onSelected: (_) => setDialogState(() => tempSlot = m),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Auto-issue token on QR scan'),
                value: tempAuto,
                onChanged: (v) => setDialogState(() => tempAuto = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    if (save == true && mounted) {
      setState(() {
        _slotMinutes = tempSlot;
        _autoConfirmCheckIn = tempAuto;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Appointment rules updated')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ColorTokens.background,
      appBar: AppBar(title: const Text('Clinic Settings')),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: const BorderSide(color: ColorTokens.border),
                  ),
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(
                          Icons.local_hospital_outlined,
                          color: ColorTokens.primaryBlue,
                        ),
                        title: const Text(
                          'Clinic Information',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(_clinicName),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => Navigator.pushNamed(context, '/clinic/info'),
                      ),
                      const Divider(height: 1, indent: 56),
                      ListTile(
                        leading: const Icon(
                          Icons.medical_services_outlined,
                          color: ColorTokens.primaryBlue,
                        ),
                        title: const Text(
                          'Clinic Services',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          _servicesSummary,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: const Icon(Icons.edit_outlined, size: 18),
                        onTap: _editServices,
                      ),
                      const Divider(height: 1, indent: 56),
                      ListTile(
                        leading: const Icon(
                          Icons.access_time_rounded,
                          color: ColorTokens.primaryBlue,
                        ),
                        title: const Text(
                          'Working Hours',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(_workingHours),
                        trailing: const Icon(Icons.edit_outlined, size: 18),
                        onTap: _editWorkingHours,
                      ),
                      const Divider(height: 1, indent: 56),
                      ListTile(
                        leading: const Icon(
                          Icons.rule_rounded,
                          color: ColorTokens.primaryBlue,
                        ),
                        title: const Text(
                          'Appointment Rules',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          '$_slotMinutes min slot • ${_autoConfirmCheckIn ? 'Instant QR queue token' : 'Manual queue confirmation'}',
                        ),
                        trailing: const Icon(Icons.tune_rounded, size: 18),
                        onTap: _editAppointmentRules,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const Padding(
                  padding: EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(
                    'NOTIFICATION SETTINGS',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.7,
                      color: ColorTokens.textSecondary,
                    ),
                  ),
                ),
                Card(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: const BorderSide(color: ColorTokens.border),
                  ),
                  child: Column(
                    children: [
                      SwitchListTile(
                        secondary: const Icon(
                          Icons.inventory_2_outlined,
                          color: ColorTokens.warning,
                        ),
                        title: const Text(
                          'Low Stock & Expiry Alerts',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: const Text(
                          'Warn staff when stock drops below reorder threshold',
                        ),
                        value: _lowStockAlerts,
                        onChanged: (v) => setState(() => _lowStockAlerts = v),
                      ),
                      const Divider(height: 1, indent: 56),
                      SwitchListTile(
                        secondary: const Icon(
                          Icons.notifications_active_outlined,
                          color: ColorTokens.careGreen,
                        ),
                        title: const Text(
                          'Patient Report & Prescription Alerts',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: const Text(
                          'Notify patient account automatically upon upload',
                        ),
                        value: _patientNotifications,
                        onChanged: (v) =>
                            setState(() => _patientNotifications = v),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                OutlinedButton.icon(
                  onPressed: () async {
                    try {
                      await AuthService().signOut();
                    } catch (_) {}
                    if (context.mounted) {
                      Navigator.pushNamedAndRemoveUntil(
                        context,
                        '/auth/login',
                        (r) => false,
                      );
                    }
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: ColorTokens.error,
                    side: const BorderSide(color: ColorTokens.error),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  icon: const Icon(Icons.logout_rounded),
                  label: const Text('Sign Out of Clinic Account'),
                ),
              ],
            ),
    );
  }
}
