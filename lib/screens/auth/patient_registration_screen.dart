import 'package:flutter/material.dart';
import '../../core/theme/color_tokens.dart';
import '../../services/auth_service.dart';
import '../../services/location_helper.dart';
import '../../widgets/location_capture_card.dart';

class PatientRegistrationScreen extends StatefulWidget {
  const PatientRegistrationScreen({super.key});

  @override
  State<PatientRegistrationScreen> createState() => _PatientRegistrationScreenState();
}

class _PatientRegistrationScreenState extends State<PatientRegistrationScreen> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  // ACCOUNT & SECURITY DETAILS
  final TextEditingController _fullNameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _cityController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _confirmPasswordController = TextEditingController();

  double? _latitude;
  double? _longitude;
  String? _locationSummary;
  bool _capturingLocation = false;
  String? _locationError;

  bool _obscurePassword = true;
  bool _obscureConfirmPassword = true;
  bool _isLoading = false;
  bool _acceptedTerms = true;
  String? _errorMessage;

  @override
  void dispose() {
    _fullNameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _cityController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _captureLocation() async {
    if (_capturingLocation) return;
    setState(() {
      _capturingLocation = true;
      _locationError = null;
    });

    final res = await LocationHelper.captureCurrentLocation();
    if (!mounted) return;

    setState(() {
      _capturingLocation = false;
      if (res.location != null) {
        _latitude = res.location!.latitude;
        _longitude = res.location!.longitude;
        _locationSummary = res.location!.displaySummary;
      } else {
        _locationError = res.error;
      }
    });
  }

  Future<void> _handleRegister() async {
    if (_isLoading) return;

    final form = _formKey.currentState;
    if (form == null || !form.validate()) return;

    if (!_acceptedTerms) {
      setState(() {
        _errorMessage = 'Please accept the Terms of Service to create an account.';
      });
      return;
    }

    FocusScope.of(context).unfocus();

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final result = await AuthService().registerPatient(
        email: _emailController.text.trim(),
        password: _passwordController.text,
        fullName: _fullNameController.text.trim(),
        phone: _phoneController.text.trim(),
        city: _cityController.text.trim(),
        latitude: _latitude,
        longitude: _longitude,
        locationSummary: _locationSummary,
      );

      if (!mounted) return;

      if (!result.success) {
        setState(() {
          _isLoading = false;
          _errorMessage = result.error ?? 'Unable to create your account. Please try again.';
        });
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: ColorTokens.careGreen,
          content: Text(
            result.requiresEmailConfirmation
                ? 'Account created! Please open the confirmation link in your email before signing in.'
                : 'Registration successful! Welcome to CareFlow.',
          ),
          duration: Duration(seconds: result.requiresEmailConfirmation ? 5 : 2),
        ),
      );

      Navigator.pushNamedAndRemoveUntil(
        context,
        result.destinationRoute ?? '/patient/dashboard',
        (route) => false,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = 'Registration error: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ColorTokens.background,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: ColorTokens.darkNavy),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          'Patient Registration',
          style: TextStyle(
            color: ColorTokens.darkNavy,
            fontWeight: FontWeight.w700,
            fontSize: 18,
          ),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final bool isWide = constraints.maxWidth >= 520;
              final double cardPaddingH = constraints.maxWidth < 400 ? 16.0 : 26.0;
              final double cardPaddingV = constraints.maxWidth < 400 ? 20.0 : 28.0;

              return SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: constraints.maxWidth < 360 ? 10.0 : 16.0,
                  vertical: 16.0,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: Card(
                    elevation: 0,
                    color: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                      side: const BorderSide(color: ColorTokens.border),
                    ),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: cardPaddingH,
                        vertical: cardPaddingV,
                      ),
                      child: Form(
                        key: _formKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Header
                            Row(
                              children: [
                                Container(
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    color: ColorTokens.lightBlue,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: const Icon(
                                    Icons.person_add_rounded,
                                    color: ColorTokens.primaryBlue,
                                    size: 26,
                                  ),
                                ),
                                const SizedBox(width: 14),
                                const Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Create Patient Account',
                                        style: TextStyle(
                                          fontSize: 20,
                                          fontWeight: FontWeight.w800,
                                          color: ColorTokens.darkNavy,
                                        ),
                                      ),
                                      Text(
                                        'Connect directly to appointments and doctors',
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: ColorTokens.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 24),

                            // Error Banner
                            if (_errorMessage != null) ...[
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: ColorTokens.error.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: ColorTokens.error.withValues(alpha: 0.3),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.error_outline_rounded,
                                      color: ColorTokens.error,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        _errorMessage!,
                                        style: const TextStyle(
                                          color: ColorTokens.error,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 20),
                            ],

                            // ==========================================
                            // SECTION 1: ACCOUNT DETAILS
                            // ==========================================
                            _buildSectionHeader('1. Account Details', Icons.lock_outline_rounded),
                            const SizedBox(height: 16),

                            // ROW 1: Full Name | Email Address
                            _buildResponsiveRow(
                              isWide,
                              [
                                _buildField(
                                  'Full Name *',
                                  TextFormField(
                                    key: const Key('patient_name_field'),
                                    controller: _fullNameController,
                                    textCapitalization: TextCapitalization.words,
                                    decoration: _inputDecoration(
                                      'e.g. John Doe',
                                      Icons.person_outline,
                                    ),
                                    validator: (v) =>
                                        (v == null || v.trim().isEmpty) ? 'Full Name is required.' : null,
                                  ),
                                ),
                                _buildField(
                                  'Email Address *',
                                  TextFormField(
                                    key: const Key('patient_email_field'),
                                    controller: _emailController,
                                    keyboardType: TextInputType.emailAddress,
                                    decoration: _inputDecoration(
                                      'e.g. john@example.com',
                                      Icons.email_outlined,
                                    ),
                                    validator: (v) {
                                      if (v == null || v.trim().isEmpty) return 'Email is required.';
                                      final email = v.trim();
                                      if (!email.contains('@') || !email.contains('.')) {
                                        return 'Please enter a valid email address.';
                                      }
                                      return null;
                                    },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),

                            // ROW 2: Phone Number | City / Area (Optional)
                            _buildResponsiveRow(
                              isWide,
                              [
                                _buildField(
                                  'Phone Number *',
                                  TextFormField(
                                    key: const Key('patient_phone_field'),
                                    controller: _phoneController,
                                    keyboardType: TextInputType.phone,
                                    decoration: _inputDecoration(
                                      'e.g. +91 9876543210',
                                      Icons.phone_outlined,
                                    ),
                                    validator: (v) {
                                      if (v == null || v.trim().isEmpty) {
                                        return 'Phone number is required.';
                                      }
                                      if (v.trim().length < 8) {
                                        return 'Please enter a valid phone number.';
                                      }
                                      return null;
                                    },
                                  ),
                                ),
                                _buildField(
                                  'City (Optional)',
                                  TextFormField(
                                    key: const Key('patient_city_field'),
                                    controller: _cityController,
                                    decoration: _inputDecoration(
                                      'e.g. Bengaluru',
                                      Icons.location_city_outlined,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),

                            // ROW 3: Password | Confirm Password
                            _buildResponsiveRow(
                              isWide,
                              [
                                _buildField(
                                  'Password *',
                                  TextFormField(
                                    key: const Key('patient_password_field'),
                                    controller: _passwordController,
                                    obscureText: _obscurePassword,
                                    decoration: _inputDecoration(
                                      'Min 6 chars',
                                      Icons.lock_outline,
                                      suffix: IconButton(
                                        icon: Icon(
                                          _obscurePassword ? Icons.visibility_off : Icons.visibility,
                                          size: 18,
                                        ),
                                        onPressed: () =>
                                            setState(() => _obscurePassword = !_obscurePassword),
                                      ),
                                    ),
                                    validator: (v) {
                                      if (v == null || v.isEmpty) return 'Password required.';
                                      if (v.length < 6) return 'Min 6 characters.';
                                      return null;
                                    },
                                  ),
                                ),
                                _buildField(
                                  'Confirm Password *',
                                  TextFormField(
                                    key: const Key('patient_confirm_password_field'),
                                    controller: _confirmPasswordController,
                                    obscureText: _obscureConfirmPassword,
                                    decoration: _inputDecoration(
                                      'Repeat password',
                                      Icons.lock_outline,
                                      suffix: IconButton(
                                        icon: Icon(
                                          _obscureConfirmPassword
                                              ? Icons.visibility_off
                                              : Icons.visibility,
                                          size: 18,
                                        ),
                                        onPressed: () => setState(
                                            () => _obscureConfirmPassword = !_obscureConfirmPassword),
                                      ),
                                    ),
                                    validator: (v) {
                                      if (v == null || v.isEmpty) return 'Confirm password.';
                                      if (v != _passwordController.text) {
                                        return 'Passwords do not match.';
                                      }
                                      return null;
                                    },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 20),

                            // ==========================================
                            // SECTION 2: LOCATION (USE CURRENT LOCATION)
                            // ==========================================
                            _buildSectionHeader(
                              '2. Location (Optional)',
                              Icons.my_location_rounded,
                            ),
                            const SizedBox(height: 12),

                            LocationCaptureCard(
                              buttonKey: const Key('patient_use_location_button'),
                              isCapturing: _capturingLocation,
                              capturedSummary: _locationSummary,
                              errorText: _locationError,
                              onUseCurrentLocation: _captureLocation,
                              onClear: () => setState(() {
                                _latitude = null;
                                _longitude = null;
                                _locationSummary = null;
                              }),
                              helperText:
                                  'Tap "Use Current Location" to help match nearby doctors and clinics.',
                            ),
                            const SizedBox(height: 18),

                            // Important UX Notice (Emergency contacts configured post-login)
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: ColorTokens.lightBlue.withValues(alpha: 0.4),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: ColorTokens.border),
                              ),
                              child: const Row(
                                children: [
                                  Icon(Icons.info_outline, color: ColorTokens.primaryBlue, size: 20),
                                  SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      'Emergency contacts and medical history will be safely added inside your account profile after login.',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: ColorTokens.darkNavy,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),

                            // Terms Checkbox
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              controlAffinity: ListTileControlAffinity.leading,
                              value: _acceptedTerms,
                              onChanged: (val) => setState(() => _acceptedTerms = val ?? false),
                              title: const Text(
                                'I agree to CareFlow Terms of Service and Privacy Policy.',
                                style: TextStyle(fontSize: 13, color: ColorTokens.textSecondary),
                              ),
                            ),
                            const SizedBox(height: 20),

                            // [ SUBMIT REGISTRATION ]
                            ElevatedButton(
                              key: const Key('submit_patient_registration_button'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: ColorTokens.primaryBlue,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(vertical: 16),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                elevation: 0,
                              ),
                              onPressed: _isLoading ? null : _handleRegister,
                              child: _isLoading
                                  ? const SizedBox(
                                      height: 22,
                                      width: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.5,
                                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                                      ),
                                    )
                                  : const Text(
                                      'Register as Patient',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                            ),
                            const SizedBox(height: 20),

                            // Back to login
                            Center(
                              child: TextButton(
                                onPressed: () =>
                                    Navigator.pushReplacementNamed(context, '/auth/login'),
                                child: const Text(
                                  'Already have an account? Login',
                                  style: TextStyle(
                                    color: ColorTokens.primaryBlue,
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
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildResponsiveRow(
    bool isWide,
    List<Widget> children, {
    double spacing = 14.0,
  }) {
    if (!isWide || children.length <= 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (int i = 0; i < children.length; i++) ...[
            if (i > 0) SizedBox(height: spacing),
            children[i],
          ],
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (int i = 0; i < children.length; i++) ...[
          if (i > 0) SizedBox(width: spacing),
          Expanded(child: children[i]),
        ],
      ],
    );
  }

  Widget _buildField(String label, Widget input) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildLabel(label),
        input,
      ],
    );
  }

  Widget _buildSectionHeader(String title, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 18, color: ColorTokens.primaryBlue),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: ColorTokens.darkNavy,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: ColorTokens.darkNavy,
        ),
      ),
    );
  }

  InputDecoration _inputDecoration(String hint, IconData icon, {Widget? suffix}) {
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
}
