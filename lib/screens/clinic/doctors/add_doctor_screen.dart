import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/color_tokens.dart';
import '../../../repositories/clinic_repository.dart';

class AddDoctorScreen extends StatefulWidget {
  final bool? isClinicApprovedForTesting;

  const AddDoctorScreen({super.key, this.isClinicApprovedForTesting});

  @override
  State<AddDoctorScreen> createState() => _AddDoctorScreenState();
}

class _AddDoctorScreenState extends State<AddDoctorScreen> {
  final _formKey = GlobalKey<FormState>();
  final _clinicRepo = ClinicRepository();

  final _nameController = TextEditingController();
  final _specializationController = TextEditingController();
  final _emailController = TextEditingController();
  final _phoneController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _isSaving = false;
  bool _obscurePassword = true;
  bool _isCheckingClinic = true;
  bool _isClinicApproved = true;
  String? _clinicStatusMessage;

  SupabaseClient get _client => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    if (widget.isClinicApprovedForTesting != null) {
      _isClinicApproved = widget.isClinicApprovedForTesting!;
      _isCheckingClinic = false;
      if (!_isClinicApproved) {
        _clinicStatusMessage =
            'Your clinic registration is awaiting platform administrator approval.';
      }
    } else {
      _checkClinicApproval();
    }
  }

  String _generateTempPassword() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789@#';
    final rng = math.Random.secure();
    return List.generate(10, (_) => chars[rng.nextInt(chars.length)]).join();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _specializationController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _checkClinicApproval() async {
    try {
      final user = _client.auth.currentUser;
      if (user == null) {
        setState(() {
          _isCheckingClinic = false;
          _isClinicApproved = false;
          _clinicStatusMessage = 'User not authenticated.';
        });
        return;
      }

      final clinicId = await _clinicRepo.getCurrentUserClinicId() ?? user.id;
      final clinic = await _clinicRepo.getById(clinicId);

      final isApprovedFlag = clinic?['is_approved'] == true;
      final status = (clinic?['status'] ?? 'pending').toString().trim().toLowerCase();
      if (!isApprovedFlag && status != 'approved') {
        setState(() {
          _isCheckingClinic = false;
          _isClinicApproved = false;
          _clinicStatusMessage = clinic == null
              ? 'Clinic record not found or awaiting platform administrator approval.'
              : 'Your clinic registration status is currently "$status". Only platform-approved clinics can invite and add doctors.';
        });
        return;
      }

      setState(() {
        _isCheckingClinic = false;
        _isClinicApproved = true;
      });
    } catch (_) {
      setState(() {
        _isCheckingClinic = false;
        _isClinicApproved = true;
      });
    }
  }

  Future<void> _saveDoctor() async {
    if (!_isClinicApproved) {
      _showError(_clinicStatusMessage ?? 'Clinic is not approved to add doctors.');
      return;
    }

    if (!_formKey.currentState!.validate()) {
      return;
    }

    if (_isSaving) {
      return;
    }

    setState(() {
      _isSaving = true;
    });

    try {
      final response = await _client.functions.invoke(
        'create-doctor',
        body: {
          'action': 'create',
          'full_name': _nameController.text.trim(),
          'specialization': _specializationController.text.trim(),
          'email': _emailController.text.trim().toLowerCase(),
          'phone': _phoneController.text.trim(),
          'password': _passwordController.text.trim(),
        },
      );

      final responseData = response.data;

      if (responseData is Map) {
        final success = responseData['success'] == true;

        if (!success) {
          final errorMessage =
              responseData['error']?.toString() ?? 'Unable to create doctor.';
          final details = responseData['details']?.toString();
          _showError(
            (details != null && details.isNotEmpty)
                ? '$errorMessage\n$details'
                : errorMessage,
          );
          return;
        }

        if (!mounted) return;

        final doctorData = responseData['doctor'];
        final message = responseData['message']?.toString() ??
            'Doctor account created successfully.';
        final createdEmail = (doctorData is Map
                ? doctorData['email']?.toString()
                : null) ??
            _emailController.text.trim().toLowerCase();
        final createdPassword = (doctorData is Map
                ? doctorData['initial_password']?.toString()
                : null) ??
            _passwordController.text.trim();
        final createdName = (doctorData is Map
                ? doctorData['full_name']?.toString()
                : null) ??
            _nameController.text.trim();

        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: const Row(
                children: [
                  Icon(
                    Icons.check_circle_rounded,
                    color: ColorTokens.careGreen,
                    size: 28,
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Doctor Request Submitted',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    message,
                    style: const TextStyle(
                      fontSize: 14,
                      color: ColorTokens.darkNavy,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: ColorTokens.lightBlue,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Doctor: $createdName',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 6),
                        SelectableText(
                          'Email: $createdEmail',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: ColorTokens.darkNavy,
                          ),
                        ),
                        const SizedBox(height: 4),
                        SelectableText(
                          'Initial Password: $createdPassword',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: ColorTokens.primaryBlue,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Status: Pending Platform Admin Approval (Hidden from patients until approved)',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: ColorTokens.warning,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Share these login credentials once approved by Platform Admin so the doctor can sign in immediately.',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: ColorTokens.textSecondary,
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton.icon(
                  onPressed: () {
                    Clipboard.setData(
                      ClipboardData(
                        text:
                            'CareFlow Doctor Login\nEmail: $createdEmail\nPassword: $createdPassword',
                      ),
                    );
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Doctor login credentials copied.'),
                        backgroundColor: ColorTokens.careGreen,
                      ),
                    );
                  },
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: const Text('Copy'),
                ),
                ElevatedButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: ColorTokens.primaryBlue,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('Done'),
                ),
              ],
            );
          },
        );

        if (!mounted) return;
        Navigator.of(context).pop(true);
        return;
      }

      _showError('Unexpected response from the server.');
    } on FunctionException catch (error) {
      final details = error.details;
      if (details is Map) {
        final message = details['error']?.toString() ??
            details['message']?.toString() ??
            'Unable to create doctor.';
        final extraDetails = details['details']?.toString();
        _showError(
          (extraDetails != null && extraDetails.isNotEmpty)
              ? '$message\n$extraDetails'
              : message,
        );
      } else {
        _showError(error.reasonPhrase ?? 'Unable to create doctor.');
      }
    } catch (error) {
      _showError('Unable to create doctor.\n$error');
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: ColorTokens.error,
        duration: const Duration(seconds: 5),
      ),
    );
  }

  Widget _buildField(String label, Widget input) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: ColorTokens.darkNavy,
            ),
          ),
        ),
        input,
      ],
    );
  }

  InputDecoration _inputDecoration(
    String hint,
    IconData icon, {
    Widget? suffix,
  }) {
    return InputDecoration(
      hintText: hint,
      prefixIcon: Icon(icon, size: 20, color: ColorTokens.textMuted),
      suffixIcon: suffix,
      filled: true,
      fillColor: ColorTokens.background,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: ColorTokens.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: ColorTokens.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: ColorTokens.primaryBlue, width: 1.5),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isCheckingClinic) {
      return Scaffold(
        backgroundColor: ColorTokens.background,
        appBar: AppBar(title: const Text('Add Doctor')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (!_isClinicApproved) {
      return Scaffold(
        backgroundColor: ColorTokens.background,
        appBar: AppBar(title: const Text('Add Doctor')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Card(
                elevation: 0,
                color: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                  side: const BorderSide(color: ColorTokens.border),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.lock_clock_rounded,
                        size: 56,
                        color: ColorTokens.warning,
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'Clinic Approval Required',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: ColorTokens.darkNavy,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _clinicStatusMessage ??
                            'Your clinic registration is awaiting platform administrator approval.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: ColorTokens.textSecondary,
                          fontSize: 13.5,
                        ),
                      ),
                      const SizedBox(height: 20),
                      ElevatedButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Back to Clinic Dashboard'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: ColorTokens.background,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: ColorTokens.darkNavy),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Card(
                elevation: 0,
                color: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                  side: const BorderSide(color: ColorTokens.border),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 46,
                              height: 46,
                              decoration: BoxDecoration(
                                color: ColorTokens.lightBlue,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: const Icon(
                                Icons.medical_services_outlined,
                                color: ColorTokens.primaryBlue,
                                size: 24,
                              ),
                            ),
                            const SizedBox(width: 12),
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Add Doctor',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w800,
                                      color: ColorTokens.darkNavy,
                                    ),
                                  ),
                                  SizedBox(height: 2),
                                  Text(
                                    'Set doctor credentials for your clinic.',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: ColorTokens.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),

                        Container(
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: ColorTokens.lightBlue,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Row(
                            children: [
                              Icon(
                                Icons.verified_user_outlined,
                                color: ColorTokens.primaryBlue,
                                size: 18,
                              ),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'New doctors stay pending until approved by the Platform Admin, then sign in with this password.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: ColorTokens.darkNavy,
                                    height: 1.35,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 18),

                        _buildField(
                          'Doctor Full Name',
                          TextFormField(
                            key: const Key('doctor_name_field'),
                            controller: _nameController,
                            textCapitalization: TextCapitalization.words,
                            textInputAction: TextInputAction.next,
                            enabled: !_isSaving,
                            decoration: _inputDecoration(
                              'e.g., Dr. Rohan Verma',
                              Icons.person_outline_rounded,
                            ),
                            validator: (v) => (v == null || v.trim().isEmpty)
                                ? 'Doctor full name is required'
                                : null,
                          ),
                        ),
                        const SizedBox(height: 14),

                        _buildField(
                          'Specialization',
                          TextFormField(
                            key: const Key('doctor_specialization_field'),
                            controller: _specializationController,
                            textCapitalization: TextCapitalization.words,
                            textInputAction: TextInputAction.next,
                            enabled: !_isSaving,
                            decoration: _inputDecoration(
                              'e.g., General Medicine',
                              Icons.medical_services_outlined,
                            ),
                            validator: (v) => (v == null || v.trim().isEmpty)
                                ? 'Specialization is required'
                                : null,
                          ),
                        ),
                        const SizedBox(height: 14),

                        _buildField(
                          'Email Address',
                          TextFormField(
                            key: const Key('doctor_email_field'),
                            controller: _emailController,
                            keyboardType: TextInputType.emailAddress,
                            textInputAction: TextInputAction.next,
                            enabled: !_isSaving,
                            decoration: _inputDecoration(
                              'e.g., dr.rohan@clinic.in',
                              Icons.email_outlined,
                            ),
                            validator: (v) {
                              final s = v?.trim() ?? '';
                              if (s.isEmpty) return 'Email is required';
                              if (!s.contains('@') || !s.contains('.')) {
                                return 'Enter a valid email address';
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(height: 14),

                        _buildField(
                          'Phone Number',
                          TextFormField(
                            key: const Key('doctor_phone_field'),
                            controller: _phoneController,
                            keyboardType: TextInputType.phone,
                            textInputAction: TextInputAction.next,
                            enabled: !_isSaving,
                            decoration: _inputDecoration(
                              'e.g., 91234 56789',
                              Icons.phone_outlined,
                            ),
                            validator: (v) {
                              final s = v?.trim() ?? '';
                              if (s.isEmpty) return 'Phone number is required';
                              if (s.length < 8) {
                                return 'Enter a valid phone number';
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(height: 14),

                        _buildField(
                          'Initial Password',
                          TextFormField(
                            key: const Key('doctor_password_field'),
                            controller: _passwordController,
                            obscureText: _obscurePassword,
                            textInputAction: TextInputAction.done,
                            enabled: !_isSaving,
                            decoration: _inputDecoration(
                              'e.g., Welcome@123',
                              Icons.lock_outline_rounded,
                              suffix: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Generate password',
                                    icon: const Icon(
                                      Icons.refresh_rounded,
                                      size: 19,
                                    ),
                                    onPressed: _isSaving
                                        ? null
                                        : () => setState(() {
                                              _passwordController.text =
                                                  _generateTempPassword();
                                            }),
                                  ),
                                  IconButton(
                                    tooltip: _obscurePassword ? 'Show' : 'Hide',
                                    icon: Icon(
                                      _obscurePassword
                                          ? Icons.visibility_outlined
                                          : Icons.visibility_off_outlined,
                                      size: 19,
                                    ),
                                    onPressed: () => setState(() =>
                                        _obscurePassword = !_obscurePassword),
                                  ),
                                ],
                              ),
                            ),
                            validator: (v) {
                              final s = v?.trim() ?? '';
                              if (s.isEmpty) {
                                return 'Initial password is required';
                              }
                              if (s.length < 6) {
                                return 'Password must be at least 6 characters';
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(height: 22),

                        SizedBox(
                          height: 52,
                          child: ElevatedButton.icon(
                            key: const Key('create_doctor_submit_button'),
                            onPressed: _isSaving ? null : _saveDoctor,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: ColorTokens.primaryBlue,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                              elevation: 0,
                            ),
                            icon: _isSaving
                                ? const SizedBox.shrink()
                                : const Icon(Icons.person_add_alt_1_rounded,
                                    size: 20),
                            label: _isSaving
                                ? const SizedBox(
                                    height: 22,
                                    width: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Text(
                                    'Create Doctor Account',
                                    style: TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
