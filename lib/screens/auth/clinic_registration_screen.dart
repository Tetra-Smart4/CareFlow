import 'package:flutter/material.dart';
import '../../core/theme/color_tokens.dart';
import '../../core/utils/phone_utils.dart';
import '../../services/auth_service.dart';
import '../../services/location_helper.dart';
import '../../widgets/location_capture_card.dart';

class ClinicRegistrationScreen extends StatefulWidget {
  const ClinicRegistrationScreen({super.key});

  @override
  State<ClinicRegistrationScreen> createState() =>
      _ClinicRegistrationScreenState();
}

class _ClinicRegistrationScreenState extends State<ClinicRegistrationScreen> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  final TextEditingController _clinicNameController = TextEditingController();
  final TextEditingController _contactNameController = TextEditingController();
  final TextEditingController _clinicEmailController = TextEditingController();
  final TextEditingController _clinicPhoneController = TextEditingController();
  final TextEditingController _licenseNumberController =
      TextEditingController();
  final TextEditingController _specialtiesController = TextEditingController();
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
    _clinicNameController.dispose();
    _contactNameController.dispose();
    _clinicEmailController.dispose();
    _clinicPhoneController.dispose();
    _licenseNumberController.dispose();
    _specialtiesController.dispose();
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
        _errorMessage = null;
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
            'Please confirm facility authorization and accept terms to continue.';
      });
      return;
    }

    FocusScope.of(context).unfocus();

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final result = await AuthService().registerClinic(
        email: _clinicEmailController.text.trim(),
        password: _passwordController.text,
        clinicName: _clinicNameController.text.trim(),
        contactName: _contactNameController.text.trim(),
        phone: _clinicPhoneController.text.trim(),
        address: _cityController.text.trim(),
        city: _cityController.text.trim(),
        licenseNumber: _licenseNumberController.text.trim(),
        specialties: _specialtiesController.text.trim(),
        latitude: _latitude,
        longitude: _longitude,
        locationSummary: _locationSummary,
      );

      if (!mounted) return;

      if (!result.success) {
        setState(() {
          _isLoading = false;
          _errorMessage =
              result.error ?? 'Unable to register clinic. Please try again.';
        });
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: ColorTokens.careGreen,
          content: Text(
            result.requiresEmailConfirmation
                ? 'Clinic application submitted! Confirm your email inbox first, then log in.'
                : 'Clinic registration submitted for review.',
          ),
          duration: Duration(seconds: result.requiresEmailConfirmation ? 5 : 2),
        ),
      );

      Navigator.pushNamedAndRemoveUntil(
        context,
        result.destinationRoute ?? '/clinic/pending',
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
                                color: ColorTokens.careGreen
                                    .withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: const Icon(
                                Icons.local_hospital_rounded,
                                color: ColorTokens.careGreen,
                                size: 24,
                              ),
                            ),
                            const SizedBox(width: 12),
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Register Your Clinic',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w800,
                                      color: ColorTokens.darkNavy,
                                    ),
                                  ),
                                  SizedBox(height: 2),
                                  Text(
                                    'Enter clinic details for quick approval.',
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
                          'Clinic / Hospital Name',
                          TextFormField(
                            key: const Key('clinic_name_field'),
                            controller: _clinicNameController,
                            textCapitalization: TextCapitalization.words,
                            textInputAction: TextInputAction.next,
                            decoration: _inputDecoration(
                              'e.g., Apollo Care Clinic',
                              Icons.apartment_outlined,
                            ),
                            validator: (v) => (v == null || v.trim().isEmpty)
                                ? 'Please enter clinic name.'
                                : null,
                          ),
                        ),
                        const SizedBox(height: 14),

                        _buildField(
                          'Contact Person Name',
                          TextFormField(
                            key: const Key('contact_name_field'),
                            controller: _contactNameController,
                            textCapitalization: TextCapitalization.words,
                            textInputAction: TextInputAction.next,
                            decoration: _inputDecoration(
                              'e.g., Dr. Priya Nair',
                              Icons.person_outline_rounded,
                            ),
                            validator: (v) => (v == null || v.trim().isEmpty)
                                ? 'Please enter contact person name.'
                                : null,
                          ),
                        ),
                        const SizedBox(height: 14),

                        _buildField(
                          'Email Address',
                          TextFormField(
                            key: const Key('clinic_email_field'),
                            controller: _clinicEmailController,
                            keyboardType: TextInputType.emailAddress,
                            textInputAction: TextInputAction.next,
                            decoration: _inputDecoration(
                              'e.g., contact@apollocare.in',
                              Icons.email_outlined,
                            ),
                            validator: (v) {
                              final s = v?.trim() ?? '';
                              if (s.isEmpty) {
                                return 'Please enter email address.';
                              }
                              if (!s.contains('@') || !s.contains('.')) {
                                return 'Please enter a valid email address.';
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(height: 14),

                        _buildField(
                          'Phone Number',
                          TextFormField(
                            key: const Key('clinic_phone_field'),
                            controller: _clinicPhoneController,
                            keyboardType: TextInputType.phone,
                            textInputAction: TextInputAction.next,
                            decoration: _inputDecoration(
                              'e.g., 98480 12345',
                              Icons.phone_outlined,
                            ),
                            validator: (v) {
                              final s = v?.trim() ?? '';
                              if (s.isEmpty) {
                                return 'Please enter phone number.';
                              }
                              if (PhoneUtils.normalizePhoneIn(s) == null) {
                                return 'Enter a valid phone number.';
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(height: 14),

                        _buildField(
                          'Registration / License No.',
                          TextFormField(
                            key: const Key('clinic_license_field'),
                            controller: _licenseNumberController,
                            textInputAction: TextInputAction.next,
                            decoration: _inputDecoration(
                              'e.g., TS-MED-2026-1042',
                              Icons.verified_user_outlined,
                            ),
                            validator: (v) => (v == null || v.trim().isEmpty)
                                ? 'Please enter registration or license number.'
                                : null,
                          ),
                        ),
                        const SizedBox(height: 14),

                        _buildField(
                          'Specialties',
                          TextFormField(
                            key: const Key('clinic_specialties_field'),
                            controller: _specialtiesController,
                            textInputAction: TextInputAction.next,
                            decoration: _inputDecoration(
                              'e.g., General Physician, Pediatrics',
                              Icons.medical_services_outlined,
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),

                        _buildField(
                          'City / Area',
                          TextFormField(
                            key: const Key('clinic_city_field'),
                            controller: _cityController,
                            textInputAction: TextInputAction.next,
                            decoration: _inputDecoration(
                              'e.g., Banjara Hills, Hyderabad',
                              Icons.location_city_outlined,
                            ),
                            validator: (v) {
                              if ((v == null || v.trim().isEmpty) &&
                                  _latitude == null) {
                                return 'Enter city/area or tap Use Current Location.';
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(height: 10),

                        LocationCaptureCard(
                          buttonKey: const Key('clinic_use_location_button'),
                          isCapturing: _capturingLocation,
                          capturedSummary: _locationSummary,
                          errorText: _locationError,
                          accentColor: ColorTokens.careGreen,
                          onUseCurrentLocation: _captureLocation,
                          onClear: () => setState(() {
                            _latitude = null;
                            _longitude = null;
                            _locationSummary = null;
                          }),
                          helperText:
                              'Tap Use Current Location to set clinic GPS location automatically.',
                        ),
                        const SizedBox(height: 14),

                        _buildField(
                          'Password',
                          TextFormField(
                            key: const Key('clinic_password_field'),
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
                            key: const Key('clinic_confirm_password_field'),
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
                        const SizedBox(height: 14),

                        Container(
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: ColorTokens.warning.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: ColorTokens.warning.withValues(alpha: 0.3),
                            ),
                          ),
                          child: const Row(
                            children: [
                              Icon(
                                Icons.hourglass_top_rounded,
                                color: ColorTokens.warning,
                                size: 18,
                              ),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Clinic registrations enter PENDING review by Platform Admin before going live.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: ColorTokens.darkNavy,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),

                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          value: _acceptedTerms,
                          onChanged: (val) =>
                              setState(() => _acceptedTerms = val ?? false),
                          title: const Text(
                            'I am authorized to register this clinic and accept terms.',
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
                            key: const Key('submit_clinic_registration_button'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: ColorTokens.careGreen,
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
                                    'Register Clinic',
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
                              'Already registered? Login',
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
        borderSide: const BorderSide(color: ColorTokens.careGreen, width: 1.5),
      ),
    );
  }
}
