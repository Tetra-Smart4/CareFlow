import 'package:flutter/material.dart';
import '../../core/theme/color_tokens.dart';
import '../../core/utils/phone_utils.dart';
import '../../services/auth_service.dart';
import '../../services/location_helper.dart';
import '../../widgets/location_capture_card.dart';

typedef PatientRegisterHandler = Future<AuthResult> Function({
  required String email,
  required String password,
  required String fullName,
  required String phone,
  required String city,
});

class PatientRegistrationScreen extends StatefulWidget {
  final PatientRegisterHandler? onRegisterForTesting;

  const PatientRegistrationScreen({
    super.key,
    this.onRegisterForTesting,
  });

  @override
  State<PatientRegistrationScreen> createState() =>
      _PatientRegistrationScreenState();
}

class _PatientRegistrationScreenState extends State<PatientRegistrationScreen> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  final TextEditingController _fullNameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _cityController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _confirmPasswordController =
      TextEditingController();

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
        if (_cityController.text.trim().isEmpty) {
          _cityController.text = res.location!.displaySummary;
        }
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
        _errorMessage =
            'Please accept the Terms of Service to create an account.';
      });
      return;
    }

    FocusScope.of(context).unfocus();

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final rawPhone = _phoneController.text.trim();
      final normalizedPhone = PhoneUtils.normalizePhoneIn(rawPhone) ?? rawPhone;
      final result = widget.onRegisterForTesting != null
          ? await widget.onRegisterForTesting!(
              email: _emailController.text.trim(),
              password: _passwordController.text,
              fullName: _fullNameController.text.trim(),
              phone: normalizedPhone,
              city: _cityController.text.trim(),
            )
          : await AuthService().registerPatient(
              email: _emailController.text.trim(),
              password: _passwordController.text,
              fullName: _fullNameController.text.trim(),
              phone: normalizedPhone,
              city: _cityController.text.trim(),
              latitude: _latitude,
              longitude: _longitude,
              locationSummary: _locationSummary,
            );

      if (!mounted) return;

      if (!result.success) {
        setState(() {
          _isLoading = false;
          _errorMessage =
              result.error ?? 'Unable to create account. Please try again.';
        });
        return;
      }

      if (widget.onRegisterForTesting != null) {
        setState(() => _isLoading = false);
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: ColorTokens.careGreen,
          content: Text(
            result.requiresEmailConfirmation
                ? 'Account created! Please check your email inbox to confirm before signing in.'
                : 'Account created! Welcome to CareFlow.',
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
                                Icons.person_add_rounded,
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
                                    'Create Patient Account',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w800,
                                      color: ColorTokens.darkNavy,
                                    ),
                                  ),
                                  SizedBox(height: 2),
                                  Text(
                                    'Quick sign-up to book doctors and manage your health.',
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
                        const SizedBox(height: 20),

                        if (_errorMessage != null) ...[
                          Container(
                            key: const Key('registration_error_banner'),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: ColorTokens.error.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: ColorTokens.error.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Text(
                              _errorMessage!,
                              style: const TextStyle(
                                color: ColorTokens.error,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                        ],

                        _buildField(
                          'Full Name',
                          TextFormField(
                            key: const Key('patient_name_field'),
                            controller: _fullNameController,
                            textCapitalization: TextCapitalization.words,
                            textInputAction: TextInputAction.next,
                            decoration: _inputDecoration(
                              'e.g., Aarav Sharma',
                              Icons.person_outline_rounded,
                            ),
                            validator: (v) => (v == null || v.trim().isEmpty)
                                ? 'Please enter your full name.'
                                : null,
                          ),
                        ),
                        const SizedBox(height: 14),

                        _buildField(
                          'Mobile Number',
                          TextFormField(
                            key: const Key('patient_phone_field'),
                            controller: _phoneController,
                            keyboardType: TextInputType.phone,
                            textInputAction: TextInputAction.next,
                            decoration: _inputDecoration(
                              'e.g., 98765 43210',
                              Icons.phone_outlined,
                            ).copyWith(
                              prefixText: '+91  ',
                              prefixStyle: const TextStyle(
                                fontWeight: FontWeight.w800,
                                color: ColorTokens.darkNavy,
                                fontSize: 14.5,
                              ),
                            ),
                            validator: (v) {
                              final s = v?.trim() ?? '';
                              if (s.isEmpty) {
                                return 'Please enter your 10-digit mobile number.';
                              }
                              if (PhoneUtils.normalizePhoneIn(s) == null) {
                                return 'Enter a valid 10-digit Indian mobile number.';
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(height: 5),
                        const Text(
                          'Used for login & family alerts (no SMS OTP required)',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: ColorTokens.primaryBlue,
                          ),
                        ),
                        const SizedBox(height: 14),

                        _buildField(
                          'Email ID',
                          TextFormField(
                            key: const Key('patient_email_field'),
                            controller: _emailController,
                            keyboardType: TextInputType.emailAddress,
                            textInputAction: TextInputAction.next,
                            decoration: _inputDecoration(
                              'e.g., aarav.sharma@gmail.com',
                              Icons.email_outlined,
                            ),
                            validator: (v) {
                              final s = v?.trim() ?? '';
                              if (s.isEmpty) {
                                return 'Please enter your email ID.';
                              }
                              if (!PhoneUtils.looksLikeEmail(s)) {
                                return 'Please enter a valid email address.';
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(height: 14),

                        _buildField(
                          'Role',
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: ColorTokens.lightBlue,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: ColorTokens.primaryBlue
                                    .withValues(alpha: 0.25),
                              ),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.person_rounded,
                                  size: 18,
                                  color: ColorTokens.primaryBlue,
                                ),
                                const SizedBox(width: 8),
                                const Expanded(
                                  child: Text(
                                    'Patient Account (also receives family alerts)',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: ColorTokens.darkNavy,
                                    ),
                                  ),
                                ),
                                TextButton(
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    minimumSize: Size.zero,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: () => Navigator.pushReplacementNamed(
                                    context,
                                    '/auth/register-clinic',
                                  ),
                                  child: const Text(
                                    'Clinic?',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),

                        _buildField(
                          'City / Location',
                          TextFormField(
                            key: const Key('patient_city_field'),
                            controller: _cityController,
                            textInputAction: TextInputAction.next,
                            decoration: _inputDecoration(
                              'e.g., Hyderabad',
                              Icons.location_city_outlined,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),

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
                          helperText: 'Or tap Use Current Location instead of typing.',
                        ),
                        const SizedBox(height: 14),

                        _buildField(
                          'Password',
                          TextFormField(
                            key: const Key('patient_password_field'),
                            controller: _passwordController,
                            obscureText: _obscurePassword,
                            textInputAction: TextInputAction.next,
                            decoration: _inputDecoration(
                              'e.g., Min. 6 characters',
                              Icons.lock_outline_rounded,
                              suffix: IconButton(
                                icon: Icon(
                                  _obscurePassword
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                  size: 19,
                                ),
                                onPressed: () => setState(
                                    () => _obscurePassword = !_obscurePassword),
                              ),
                            ),
                            validator: (v) {
                              if (v == null || v.isEmpty) {
                                return 'Please enter a password.';
                              }
                              if (v.length < 6) {
                                return 'Password must be at least 6 characters.';
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(height: 14),

                        _buildField(
                          'Confirm Password',
                          TextFormField(
                            key: const Key('patient_confirm_password_field'),
                            controller: _confirmPasswordController,
                            obscureText: _obscureConfirmPassword,
                            textInputAction: TextInputAction.done,
                            decoration: _inputDecoration(
                              'e.g., Re-enter password',
                              Icons.lock_reset_outlined,
                              suffix: IconButton(
                                icon: Icon(
                                  _obscureConfirmPassword
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                  size: 19,
                                ),
                                onPressed: () => setState(() =>
                                    _obscureConfirmPassword =
                                        !_obscureConfirmPassword),
                              ),
                            ),
                            validator: (v) {
                              if (v == null || v.isEmpty) {
                                return 'Please confirm your password.';
                              }
                              if (v != _passwordController.text) {
                                return 'Passwords do not match.';
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(height: 10),

                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          value: _acceptedTerms,
                          onChanged: (val) =>
                              setState(() => _acceptedTerms = val ?? false),
                          title: const Text(
                            'I agree to the Terms of Service and Privacy Policy.',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: ColorTokens.textSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),

                        SizedBox(
                          height: 52,
                          child: ElevatedButton(
                            key: const Key('submit_patient_registration_button'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: ColorTokens.primaryBlue,
                              foregroundColor: Colors.white,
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
                                      valueColor: AlwaysStoppedAnimation<Color>(
                                        Colors.white,
                                      ),
                                    ),
                                  )
                                : const Text(
                                    'Create Patient Account',
                                    style: TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(height: 14),

                        Center(
                          child: TextButton(
                            onPressed: () => Navigator.pushReplacementNamed(
                              context,
                              '/auth/login',
                            ),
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
          ),
        ),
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
}
