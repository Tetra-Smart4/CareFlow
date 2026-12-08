import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../repositories/doctor_repository.dart';

class DoctorProfileScreen extends StatefulWidget {
  const DoctorProfileScreen({super.key});

  @override
  State<DoctorProfileScreen> createState() => _DoctorProfileScreenState();
}

class _DoctorProfileScreenState extends State<DoctorProfileScreen> {
  final DoctorRepository _doctorRepo = DoctorRepository();

  String _doctorName = 'Doctor';
  String _email = '';
  String _specialization = '';
  String _qualification = '';
  bool _loadingFees = true;
  List<Map<String, dynamic>> _clinicAssociations = [];

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    User? user;
    try {
      user = Supabase.instance.client.auth.currentUser;
    } catch (_) {
      if (mounted) setState(() => _loadingFees = false);
      return;
    }
    if (user != null) {
      _email = user.email ?? '';
      try {
        final docDetails = await _doctorRepo.getById(user.id);
        if (docDetails != null) {
          final n = docDetails['full_name']?.toString().trim() ?? '';
          if (n.isNotEmpty) {
            _doctorName = n.toLowerCase().startsWith('dr.') ? n : 'Dr. $n';
          }
          _specialization =
              docDetails['specialization']?.toString().trim() ?? '';
          _qualification = docDetails['qualification']?.toString().trim() ?? '';
        } else {
          final meta = user.userMetadata ?? {};
          final n = meta['full_name'] ?? meta['name'];
          if (n is String && n.trim().isNotEmpty) {
            _doctorName = n.toLowerCase().startsWith('dr.')
                ? n.trim()
                : 'Dr. ${n.trim()}';
          }
        }
      } catch (_) {}

      try {
        final assocs = await _doctorRepo.getDoctorClinicAssociations(user.id);
        if (mounted) {
          setState(() {
            _clinicAssociations = assocs;
            _loadingFees = false;
          });
        }
      } catch (_) {
        if (mounted) setState(() => _loadingFees = false);
      }
    } else if (mounted) {
      setState(() => _loadingFees = false);
    }
  }

  Future<void> _proposeFeeDialog(Map<String, dynamic> assoc) async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return;

    final clinicId = assoc['clinic_id']?.toString() ?? '';
    final clinicName = assoc['clinic_name']?.toString() ?? 'Clinic';
    final currentFee = assoc['approved_fee']?.toString() ?? '';
    final feeCtrl = TextEditingController(text: currentFee);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Propose Fee • $clinicName'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Proposed fees are submitted for clinic administrator review and approval.',
              style: TextStyle(fontSize: 12.5, color: Colors.grey),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: feeCtrl,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Proposed Consultation Fee (₹)',
                prefixText: '₹ ',
                border: OutlineInputBorder(),
              ),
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
            child: const Text('Submit Proposal'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    final parsed = double.tryParse(feeCtrl.text.trim());
    if (parsed == null || parsed <= 0) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter a positive fee amount.')),
        );
      }
      return;
    }

    try {
      await _doctorRepo.proposeConsultationFee(user.id, clinicId, parsed);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Fee proposal ₹$parsed sent to $clinicName for approval.',
            ),
            backgroundColor: Colors.green,
          ),
        );
        _loadProfile();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to submit fee proposal: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _showChangePasswordDialog() async {
    final updated = await showDialog<bool>(
      context: context,
      builder: (_) => const _DoctorChangePasswordDialog(),
    );
    if (updated == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Password updated successfully.'),
          backgroundColor: Colors.green,
        ),
      );
    }
  }

  Future<void> _logout() async {
    await Supabase.instance.client.auth.signOut();
    if (mounted) {
      Navigator.pushNamedAndRemoveUntil(context, '/auth/roles', (_) => false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('My Profile & Availability')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: RefreshIndicator(
              onRefresh: _loadProfile,
              child: ListView(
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
                  if (_specialization.isNotEmpty || _qualification.isNotEmpty)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          [_specialization, _qualification]
                              .where((s) => s.isNotEmpty)
                              .join(' • '),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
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
                  const Text(
                    'Clinic Consultation Fees & Proposals',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  if (_loadingFees)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_clinicAssociations.isEmpty)
                    const Card(
                      child: ListTile(
                        leading: Icon(Icons.local_hospital_outlined),
                        title: Text('No Clinic Associations Yet'),
                        subtitle: Text(
                          'Clinic fee settings will appear once associated with an approved clinic.',
                        ),
                      ),
                    )
                  else
                    ..._clinicAssociations.map((assoc) {
                      final clinicName = assoc['clinic_name']?.toString() ?? 'Clinic';
                      final approvedFee = assoc['approved_fee'];
                      final proposedFee = assoc['proposed_fee'];
                      final proposalStatus =
                          (assoc['proposal_status'] ?? 'none').toString().toLowerCase();
                      final rejectionReason =
                          assoc['rejection_reason']?.toString().trim() ?? '';

                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Text(
                                      clinicName,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  Chip(
                                    label: Text(
                                      proposalStatus == 'none'
                                          ? 'ACTIVE FEE'
                                          : proposalStatus.toUpperCase(),
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Approved Fee: ${approvedFee != null ? '₹$approvedFee' : 'Not set'}',
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                              if (proposedFee != null && proposalStatus != 'none') ...[
                                const SizedBox(height: 4),
                                Text(
                                  'Proposed Fee: ₹$proposedFee ($proposalStatus)',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: proposalStatus == 'rejected'
                                        ? Colors.red
                                        : Colors.blueGrey,
                                  ),
                                ),
                              ],
                              if (proposalStatus == 'rejected' &&
                                  rejectionReason.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  'Reason: $rejectionReason',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.red,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 10),
                              Align(
                                alignment: Alignment.centerRight,
                                child: OutlinedButton.icon(
                                  onPressed: () => _proposeFeeDialog(assoc),
                                  icon: const Icon(Icons.currency_rupee, size: 16),
                                  label: const Text('Propose Fee'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  const SizedBox(height: 12),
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
                      key: const Key('doctor_change_password_tile'),
                      leading: const Icon(Icons.lock_outline, size: 22),
                      title: const Text('Change Password'),
                      subtitle: const Text('Update your login password directly'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _showChangePasswordDialog,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: _logout,
                    child: const Text('Logout', style: TextStyle(color: Colors.red)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DoctorChangePasswordDialog extends StatefulWidget {
  const _DoctorChangePasswordDialog();

  @override
  State<_DoctorChangePasswordDialog> createState() =>
      _DoctorChangePasswordDialogState();
}

class _DoctorChangePasswordDialogState
    extends State<_DoctorChangePasswordDialog> {
  final _formKey = GlobalKey<FormState>();
  final _newPasswordCtrl = TextEditingController();
  final _confirmPasswordCtrl = TextEditingController();
  bool _obscureNew = true;
  bool _obscureConfirm = true;
  bool _isSaving = false;
  String? _dialogError;

  @override
  void dispose() {
    _newPasswordCtrl.dispose();
    _confirmPasswordCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isSaving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() {
      _isSaving = true;
      _dialogError = null;
    });

    try {
      await Supabase.instance.client.auth.updateUser(
        UserAttributes(password: _newPasswordCtrl.text),
      );
      if (mounted) Navigator.of(context).pop(true);
    } on AuthException catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _dialogError = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _dialogError = 'Unable to update password: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Change Password'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Set a new personal login password to replace the temporary clinic password.',
                  style: TextStyle(fontSize: 13, color: Colors.black54),
                ),
                const SizedBox(height: 14),
                if (_dialogError != null) ...[
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.red.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _dialogError!,
                      style: const TextStyle(
                        color: Colors.red,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                TextFormField(
                  key: const Key('doctor_new_password_field'),
                  controller: _newPasswordCtrl,
                  obscureText: _obscureNew,
                  enabled: !_isSaving,
                  decoration: InputDecoration(
                    labelText: 'New Password',
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscureNew
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () =>
                          setState(() => _obscureNew = !_obscureNew),
                    ),
                  ),
                  validator: (v) {
                    if (v == null || v.isEmpty) {
                      return 'New password is required.';
                    }
                    if (v.length < 6) {
                      return 'Password must be at least 6 characters.';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('doctor_confirm_password_field'),
                  controller: _confirmPasswordCtrl,
                  obscureText: _obscureConfirm,
                  enabled: !_isSaving,
                  decoration: InputDecoration(
                    labelText: 'Confirm Password',
                    prefixIcon: const Icon(Icons.lock_reset_outlined),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscureConfirm
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () =>
                          setState(() => _obscureConfirm = !_obscureConfirm),
                    ),
                  ),
                  validator: (v) {
                    if (v == null || v.isEmpty) {
                      return 'Please confirm your password.';
                    }
                    if (v != _newPasswordCtrl.text) {
                      return 'Passwords do not match.';
                    }
                    return null;
                  },
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          key: const Key('doctor_submit_password_button'),
          onPressed: _isSaving ? null : _submit,
          child: _isSaving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Update Password'),
        ),
      ],
    );
  }
}
