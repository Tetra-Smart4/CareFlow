import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/color_tokens.dart';
import '../../../repositories/clinic_repository.dart';
import '../../../services/auth_service.dart';

typedef ClinicInformationScreen = AdminProfileScreen;

/// Clinic Information & Profile screen accessible via More -> Clinic Information
/// (`/clinic/info` and `/clinic/profile`). Displays verified clinic identity,
/// contact details, registration metadata, specialties, and allows safe
/// clinic profile updates.
class AdminProfileScreen extends StatefulWidget {
  final bool? initialLoadingForTesting;
  final Map<String, dynamic>? initialClinicForTesting;
  final String title;

  const AdminProfileScreen({
    super.key,
    this.initialLoadingForTesting,
    this.initialClinicForTesting,
    this.title = 'Clinic Information',
  });

  @override
  State<AdminProfileScreen> createState() => _AdminProfileScreenState();
}

class _AdminProfileScreenState extends State<AdminProfileScreen> {
  final ClinicRepository _clinicRepo = ClinicRepository();

  bool _isLoading = true;
  bool _isSaving = false;
  Map<String, dynamic>? _clinic;

  @override
  void initState() {
    super.initState();
    if (widget.initialClinicForTesting != null) {
      _clinic = Map<String, dynamic>.from(widget.initialClinicForTesting!);
      _isLoading = widget.initialLoadingForTesting ?? false;
    } else if (widget.initialLoadingForTesting == false) {
      _isLoading = false;
    } else {
      _loadClinicInfo();
    }
  }

  Future<void> _loadClinicInfo() async {
    if (mounted) setState(() => _isLoading = true);
    Map<String, dynamic>? row;
    try {
      final user = Supabase.instance.client.auth.currentUser;
      final clinicId = await _clinicRepo.getCurrentUserClinicId() ?? user?.id;
      if (clinicId != null && clinicId.isNotEmpty) {
        row = await _clinicRepo.getById(clinicId);
      }
      if (row == null && user != null) {
        final meta = user.userMetadata ?? const <String, dynamic>{};
        row = {
          'id': clinicId ?? user.id,
          'clinic_id': meta['clinic_id']?.toString() ?? 'CF-CLINIC',
          'name':
              meta['clinic_name']?.toString() ??
              meta['full_name']?.toString() ??
              'CareFlow Clinic',
          'email': user.email ?? '',
          'phone': meta['phone']?.toString() ?? '',
          'contact_person': meta['full_name']?.toString() ?? 'Clinic Admin',
          'clinic_type': 'Multi-Specialty Clinic',
          'status': 'active',
        };
      }
    } catch (_) {
      // Safe fallback when Supabase isn't initialized (e.g. widget tests).
    }
    if (mounted) {
      setState(() {
        _clinic = row;
        _isLoading = false;
      });
    }
  }

  String _val(String key, [String fallback = 'Not specified']) {
    final v = _clinic?[key]?.toString().trim();
    if (v == null || v.isEmpty) return fallback;
    return v;
  }

  String _specialtiesText() {
    final raw = _clinic?['specialties'];
    if (raw is List && raw.isNotEmpty) {
      return raw.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).join(', ');
    }
    if (raw is String && raw.trim().isNotEmpty) {
      return raw.trim();
    }
    return 'General Medicine, Family Care';
  }

  Future<void> _openEditDialog() async {
    final nameCtrl = TextEditingController(text: _val('name', ''));
    final contactCtrl = TextEditingController(text: _val('contact_person', ''));
    final phoneCtrl = TextEditingController(text: _val('phone', ''));
    final typeCtrl = TextEditingController(text: _val('clinic_type', ''));
    final addressCtrl = TextEditingController(text: _val('address', ''));
    final cityCtrl = TextEditingController(text: _val('city', ''));
    final stateCtrl = TextEditingController(text: _val('state', ''));
    final pincodeCtrl = TextEditingController(text: _val('pincode', ''));
    final specialtiesCtrl = TextEditingController(text: _specialtiesText());
    final descriptionCtrl = TextEditingController(text: _val('description', ''));

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Clinic Information'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Clinic Name *',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: contactCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Contact Person / Administrator',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: phoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'Phone Number',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: typeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Clinic Type',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: addressCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Street Address',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: cityCtrl,
                        decoration: const InputDecoration(
                          labelText: 'City',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: stateCtrl,
                        decoration: const InputDecoration(
                          labelText: 'State',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: pincodeCtrl,
                        decoration: const InputDecoration(
                          labelText: 'PIN Code',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: specialtiesCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Specialties (comma-separated)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: descriptionCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Clinic Overview / Services Note',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: ColorTokens.primaryBlue,
              foregroundColor: Colors.white,
            ),
            child: const Text('Save Changes'),
          ),
        ],
      ),
    );

    if (saved == true) {
      final specialtiesList = specialtiesCtrl.text
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();

      final updates = <String, dynamic>{
        if (nameCtrl.text.trim().isNotEmpty) 'name': nameCtrl.text.trim(),
        'contact_person': contactCtrl.text.trim(),
        'phone': phoneCtrl.text.trim(),
        'clinic_type': typeCtrl.text.trim(),
        'address': addressCtrl.text.trim(),
        'city': cityCtrl.text.trim(),
        'state': stateCtrl.text.trim(),
        'pincode': pincodeCtrl.text.trim(),
        'specialties': specialtiesList,
        'description': descriptionCtrl.text.trim(),
      };

      setState(() => _isSaving = true);
      var syncedRemote = false;
      try {
        final clinicUuid = _clinic?['id']?.toString();
        if (clinicUuid != null && clinicUuid.isNotEmpty) {
          await Supabase.instance.client
              .from('clinics')
              .update(updates)
              .eq('id', clinicUuid);
          syncedRemote = true;
        }
      } catch (_) {
        // Ignore when offline or Supabase isn't initialized in tests.
      }

      if (mounted) {
        setState(() {
          _clinic = {...?_clinic, ...updates};
          _isSaving = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              syncedRemote
                  ? 'Clinic information updated'
                  : 'Clinic information updated locally',
            ),
          ),
        );
      }
    }

    nameCtrl.dispose();
    contactCtrl.dispose();
    phoneCtrl.dispose();
    typeCtrl.dispose();
    addressCtrl.dispose();
    cityCtrl.dispose();
    stateCtrl.dispose();
    pincodeCtrl.dispose();
    specialtiesCtrl.dispose();
    descriptionCtrl.dispose();
  }

  Future<void> _signOut() async {
    try {
      await AuthService().signOut();
    } catch (_) {}
    if (mounted) {
      Navigator.pushNamedAndRemoveUntil(context, '/auth/login', (r) => false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final clinicName = _val('name', 'CareFlow Clinic');
    final clinicCode = _val('clinic_id', 'CF-CLINIC');
    final isApproved = _clinic?['is_approved'] == true ||
        _val('status', 'active').toLowerCase() == 'approved' ||
        _val('status', 'active').toLowerCase() == 'active';

    return Scaffold(
      backgroundColor: ColorTokens.background,
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          IconButton(
            tooltip: 'Edit Clinic Information',
            icon: const Icon(Icons.edit_outlined),
            onPressed: _isSaving ? null : _openEditDialog,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadClinicInfo,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: ColorTokens.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CircleAvatar(
                              radius: 26,
                              backgroundColor:
                                  ColorTokens.primaryBlue.withValues(alpha: 0.12),
                              child: const Icon(
                                Icons.local_hospital_rounded,
                                color: ColorTokens.primaryBlue,
                                size: 28,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    clinicName,
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w800,
                                      color: ColorTokens.darkNavy,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Clinic ID: $clinicCode',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: ColorTokens.textSecondary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: isApproved
                                    ? ColorTokens.careGreen
                                        .withValues(alpha: 0.12)
                                    : ColorTokens.warning
                                        .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                isApproved ? 'Verified' : 'Pending',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: isApproved
                                      ? ColorTokens.careGreen
                                      : ColorTokens.warning,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: _InfoChip(
                                icon: Icons.category_outlined,
                                label: _val(
                                  'clinic_type',
                                  'Multi-Specialty Clinic',
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _InfoChip(
                                icon: Icons.verified_user_outlined,
                                label:
                                    'Reg: ${_val('registration_number', 'On File')}',
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  const _SectionHeader('CONTACT & LOCATION'),
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: ColorTokens.border),
                    ),
                    child: Column(
                      children: [
                        _DetailRow(
                          icon: Icons.person_outline_rounded,
                          label: 'Contact Person',
                          value: _val('contact_person', 'Clinic Administrator'),
                        ),
                        const Divider(height: 1, indent: 52),
                        _DetailRow(
                          icon: Icons.phone_outlined,
                          label: 'Phone',
                          value: _val('phone', 'Add clinic phone'),
                        ),
                        const Divider(height: 1, indent: 52),
                        _DetailRow(
                          icon: Icons.email_outlined,
                          label: 'Email',
                          value: _val('email', 'Add clinic email'),
                        ),
                        const Divider(height: 1, indent: 52),
                        _DetailRow(
                          icon: Icons.location_on_outlined,
                          label: 'Address',
                          value: _formatAddress(),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  const _SectionHeader('SPECIALTIES & OVERVIEW'),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: ColorTokens.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Specialties',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: ColorTokens.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _specialtiesText(),
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: ColorTokens.darkNavy,
                          ),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Clinic Overview',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: ColorTokens.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _val(
                            'description',
                            'Outpatient consultations, digital prescriptions, diagnostics, and coordinated patient follow-ups.',
                          ),
                          style: const TextStyle(
                            fontSize: 13.5,
                            color: ColorTokens.darkNavy,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _isSaving ? null : _openEditDialog,
                          icon: const Icon(Icons.edit_rounded),
                          label: const Text('Edit Information'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: _signOut,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: ColorTokens.error,
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.logout_rounded),
                          label: const Text('Sign Out'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }

  String _formatAddress() {
    final parts = [
      _val('address', ''),
      _val('city', ''),
      _val('state', ''),
      _val('pincode', ''),
    ].where((p) => p.isNotEmpty).toList();
    return parts.isEmpty ? 'Add clinic address' : parts.join(', ');
  }
}

class _SectionHeader extends StatelessWidget {
  final String label;
  const _SectionHeader(this.label);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.7,
          color: ColorTokens.textSecondary,
        ),
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  final IconData icon;
  final String label;
  const _InfoChip({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: ColorTokens.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ColorTokens.border),
      ),
      child: Row(
        children: [
          Icon(icon, size: 15, color: ColorTokens.primaryBlue),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: ColorTokens.darkNavy,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      leading: Icon(icon, color: ColorTokens.primaryBlue, size: 20),
      title: Text(
        label,
        style: const TextStyle(fontSize: 12, color: ColorTokens.textSecondary),
      ),
      subtitle: Text(
        value,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: ColorTokens.darkNavy,
        ),
      ),
    );
  }
}
