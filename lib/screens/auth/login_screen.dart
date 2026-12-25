import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/utils/phone_utils.dart';
import '../../services/auth_service.dart';

enum LoginRole {
  patient,
  doctor,
  clinic,
  family,
  staff,
}

typedef LoginHandler = Future<AuthResult> Function({
  required String identifier,
  required String password,
  String? expectedRole,
});

class LoginScreen extends StatefulWidget {
  final LoginRole initialRole;
  final LoginHandler? onLoginForTesting;

  const LoginScreen({
    super.key,
    this.initialRole = LoginRole.patient,
    this.onLoginForTesting,
  });

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  final TextEditingController _identifierController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  bool _isLoading = false;
  bool _obscurePassword = true;
  String? _inlineError;

  late LoginRole _selectedRole;

  @override
  void initState() {
    super.initState();
    _selectedRole = widget.initialRole;
    _identifierController.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _identifierController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  bool get _typingPhone {
    final text = _identifierController.text.trim();
    return text.isNotEmpty && !text.contains('@') && RegExp(r'^[\d+\s\-()]+$').hasMatch(text);
  }

  String get _roleTitle {
    switch (_selectedRole) {
      case LoginRole.patient:
        return 'Patient';
      case LoginRole.doctor:
        return 'Doctor';
      case LoginRole.clinic:
        return 'Clinic';
      case LoginRole.family:
        return 'Family';
      case LoginRole.staff:
        return 'Staff';
    }
  }

  String get _roleDescription {
    return 'Sign in to continue to your CareFlow account.';
  }

  String get _loginButtonText {
    return 'Login as $_roleTitle';
  }

  String _roleToDatabaseValue(LoginRole role) {
    switch (role) {
      case LoginRole.patient:
        return 'patient';
      case LoginRole.doctor:
        return 'doctor';
      case LoginRole.clinic:
        return 'clinic';
      case LoginRole.family:
        return 'family';
      case LoginRole.staff:
        return 'staff';
    }
  }

  Future<void> _login() async {
    if (_isLoading) {
      return;
    }

    final form = _formKey.currentState;

    if (form == null || !form.validate()) {
      return;
    }

    final rawIdentifier = _identifierController.text.trim();
    final identifier = rawIdentifier.contains('@')
        ? AuthService.normalizeEmail(rawIdentifier)
        : (PhoneUtils.normalizePhoneIn(rawIdentifier) ?? rawIdentifier);
    final password = _passwordController.text;

    FocusScope.of(context).unfocus();

    setState(() {
      _isLoading = true;
      _inlineError = null;
    });

    bool loginCompleted = false;

    try {
      final expectedRole = _roleToDatabaseValue(_selectedRole);
      final result = widget.onLoginForTesting != null
          ? await widget.onLoginForTesting!(
              identifier: identifier,
              password: password,
              expectedRole: expectedRole,
            )
          : await AuthService().login(
              identifier: identifier,
              password: password,
              expectedRole: expectedRole,
            );

      if (!mounted) {
        return;
      }

      if (!result.success) {
        _showError(
          result.error ?? AuthService.genericInvalidCredentialsMessage,
        );
        return;
      }

      loginCompleted = true;

      if (widget.onLoginForTesting == null) {
        Navigator.pushNamedAndRemoveUntil(
          context,
          result.destinationRoute ?? '/patient/dashboard',
          (route) => false,
          arguments: result.destinationArgs,
        );
      } else {
        setState(() => _isLoading = false);
      }
    } on AuthException catch (error) {
      if (!mounted) {
        return;
      }

      _showError(AuthService.friendlyAuthError(error));
    } catch (error) {
      if (!mounted) {
        return;
      }

      _showError(
        'Unable to login right now: ${error.toString()}',
      );
    } finally {
      if (mounted && !loginCompleted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  void _showError(String message) {
    setState(() => _inlineError = message);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.all(16),
          duration: const Duration(seconds: 4),
        ),
      );
  }

  void _openForgotPassword() {
    Navigator.pushNamed(
      context,
      '/auth/forgot',
    );
  }

  void _openRegister() {
    if (_selectedRole == LoginRole.clinic) {
      Navigator.pushNamed(context, '/auth/register-clinic');
      return;
    }
    if (_selectedRole == LoginRole.patient) {
      Navigator.pushNamed(context, '/auth/register-patient');
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    const Color primaryBlue = Color(0xFF1976D2);
    const Color background = Color(0xFFF7FAFC);
    const Color textPrimary = Color(0xFF172033);
    const Color textSecondary = Color(0xFF667085);

    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            keyboardDismissBehavior:
                ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.symmetric(
              horizontal: 24,
              vertical: 32,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: 460,
              ),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(24),
                              boxShadow: [
                                BoxShadow(
                                  color: primaryBlue.withValues(alpha: 0.10),
                                  blurRadius: 20,
                                  offset: const Offset(0, 8),
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(16),
                              child: Image.asset(
                                'assets/images/careflow_logo.png',
                                width: 136,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Connected care, better health.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 14,
                              color: textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 32),

                    Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(24),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: 0.06,
                            ),
                            blurRadius: 24,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment:
                            CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Welcome back',
                            style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w800,
                              color: textPrimary,
                            ),
                          ),

                          const SizedBox(height: 8),

                          Text(
                            _roleDescription,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13.5,
                              height: 1.4,
                              color: textSecondary,
                            ),
                          ),

                          const SizedBox(height: 24),

                          const Text(
                            'Login as',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: textPrimary,
                            ),
                          ),

                          const SizedBox(height: 10),

                          Row(
                            children: [
                              Expanded(
                                child: _RoleButton(
                                  title: 'Patient',
                                  icon: Icons.person_outline,
                                  selected:
                                      _selectedRole ==
                                          LoginRole.patient,
                                  onTap: () {
                                    if (_isLoading) {
                                      return;
                                    }

                                    setState(() {
                                      _selectedRole =
                                          LoginRole.patient;
                                    });
                                  },
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _RoleButton(
                                  title: 'Doctor',
                                  icon:
                                      Icons.medical_services_outlined,
                                  selected:
                                      _selectedRole ==
                                          LoginRole.doctor,
                                  onTap: () {
                                    if (_isLoading) {
                                      return;
                                    }

                                    setState(() {
                                      _selectedRole =
                                          LoginRole.doctor;
                                    });
                                  },
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _RoleButton(
                                  title: 'Clinic',
                                  icon:
                                      Icons.local_hospital_outlined,
                                  selected:
                                      _selectedRole ==
                                          LoginRole.clinic,
                                  onTap: () {
                                    if (_isLoading) {
                                      return;
                                    }

                                    setState(() {
                                      _selectedRole =
                                          LoginRole.clinic;
                                    });
                                  },
                                ),
                              ),
                            ],
                          ),

                          const SizedBox(height: 24),

                          if (_inlineError != null) ...[
                            Container(
                              key: const Key('login_error_banner'),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFEF2F2),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: const Color(0xFFFCA5A5),
                                ),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Icon(
                                    Icons.error_outline_rounded,
                                    color: Color(0xFFDC2626),
                                    size: 18,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _inlineError!,
                                      style: const TextStyle(
                                        color: Color(0xFF991B1B),
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        height: 1.35,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 18),
                          ],

                          const Text(
                            'Email or Phone number',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: textPrimary,
                            ),
                          ),

                          const SizedBox(height: 8),

                          TextFormField(
                            key: const Key('email_field'),
                            controller: _identifierController,
                            enabled: !_isLoading,
                            keyboardType: TextInputType.emailAddress,
                            textInputAction: TextInputAction.next,
                            autofillHints: const [
                              AutofillHints.username,
                              AutofillHints.email,
                              AutofillHints.telephoneNumber,
                            ],
                            decoration: _inputDecoration(
                              hintText: 'e.g., 98765 43210 or aarav@gmail.com',
                              prefixIcon: _typingPhone
                                  ? Icons.phone_android_rounded
                                  : Icons.person_outline_rounded,
                              primaryBlue: primaryBlue,
                              suffixIcon: _typingPhone
                                  ? Padding(
                                      padding: const EdgeInsets.only(right: 10),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFEAF4FF),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: const Text(
                                          '+91',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: primaryBlue,
                                          ),
                                        ),
                                      ),
                                    )
                                  : null,
                            ),
                            validator: (value) {
                              final input = value?.trim() ?? '';
                              if (input.isEmpty) {
                                return 'Please enter your email or phone number';
                              }
                              if (input.contains('@')) {
                                if (!PhoneUtils.looksLikeEmail(input)) {
                                  return 'Please enter a valid email address';
                                }
                                return null;
                              }
                              if (!PhoneUtils.looksLikePhone(input) ||
                                  PhoneUtils.normalizePhoneIn(input) == null) {
                                return 'Enter a valid email or 10-digit phone number';
                              }
                              return null;
                            },
                          ),

                          const SizedBox(height: 6),

                          Text(
                            _typingPhone
                                ? 'Signing in with your registered mobile number (no SMS OTP needed).'
                                : 'Use your registered Email ID or 10-digit mobile number.',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: textSecondary,
                            ),
                          ),

                          const SizedBox(height: 18),

                          const Text(
                            'Password',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: textPrimary,
                            ),
                          ),

                          const SizedBox(height: 8),

                          TextFormField(
                            key: const Key('password_field'),
                            controller: _passwordController,
                            enabled: !_isLoading,
                            obscureText: _obscurePassword,
                            textInputAction:
                                TextInputAction.done,
                            autofillHints: const [
                              AutofillHints.password,
                            ],
                            onFieldSubmitted: (_) {
                              if (!_isLoading) {
                                _login();
                              }
                            },
                            decoration: _inputDecoration(
                              hintText:
                                  'e.g., Min. 6 characters',
                              prefixIcon:
                                  Icons.lock_outline,
                              primaryBlue: primaryBlue,
                              suffixIcon: IconButton(
                                tooltip: _obscurePassword
                                    ? 'Show password'
                                    : 'Hide password',
                                icon: Icon(
                                  _obscurePassword
                                      ? Icons
                                          .visibility_outlined
                                      : Icons
                                          .visibility_off_outlined,
                                ),
                                onPressed: _isLoading
                                    ? null
                                    : () {
                                        setState(() {
                                          _obscurePassword =
                                              !_obscurePassword;
                                        });
                                      },
                              ),
                            ),
                            validator: (value) {
                              if (value == null ||
                                  value.isEmpty) {
                                return 'Please enter your password';
                              }

                              if (value.length < 6) {
                                return 'Password must be at least 6 characters';
                              }

                              return null;
                            },
                          ),

                          const SizedBox(height: 8),

                          Align(
                            alignment:
                                Alignment.centerRight,
                            child: TextButton(
                              onPressed: _isLoading
                                  ? null
                                  : _openForgotPassword,
                              child: const Text(
                                'Forgot password?',
                              ),
                            ),
                          ),

                          const SizedBox(height: 10),

                          SizedBox(
                            height: 54,
                            child: ElevatedButton(
                              key: const Key('submit_login_button'),
                              onPressed:
                                  _isLoading ? null : _login,
                              style:
                                  ElevatedButton.styleFrom(
                                backgroundColor:
                                    primaryBlue,
                                foregroundColor:
                                    Colors.white,
                                disabledBackgroundColor:
                                    primaryBlue.withValues(
                                  alpha: 0.5,
                                ),
                                shape:
                                    RoundedRectangleBorder(
                                  borderRadius:
                                      BorderRadius.circular(14),
                                ),
                                elevation: 0,
                              ),
                              child: _isLoading
                                  ? const SizedBox(
                                      width: 22,
                                      height: 22,
                                      child:
                                          CircularProgressIndicator(
                                        strokeWidth: 2.5,
                                        color: Colors.white,
                                      ),
                                    )
                                  : Text(
                                      _loginButtonText,
                                      style:
                                          const TextStyle(
                                        fontSize: 16,
                                        fontWeight:
                                            FontWeight.w700,
                                      ),
                                    ),
                            ),
                          ),

                          const SizedBox(height: 22),

                          if (_selectedRole == LoginRole.patient ||
                              _selectedRole == LoginRole.clinic)
                            Wrap(
                              alignment: WrapAlignment.center,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  _selectedRole == LoginRole.clinic
                                      ? 'New clinic? '
                                      : "Don't have an account? ",
                                  style: const TextStyle(
                                    color: textSecondary,
                                  ),
                                ),
                                TextButton(
                                  onPressed: _isLoading ? null : _openRegister,
                                  child: Text(
                                    _selectedRole == LoginRole.clinic
                                        ? 'Register as Clinic'
                                        : 'Register as Patient',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            )
                          else if (_selectedRole == LoginRole.doctor)
                            const Text(
                              'Doctor accounts are created by your Clinic. Sign in using the email and password provided by your clinic administrator.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: textSecondary,
                                height: 1.4,
                              ),
                            ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 20),

                    const Text(
                      'Your health information is protected and securely managed.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        color: textSecondary,
                      ),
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

  InputDecoration _inputDecoration({
    required String hintText,
    required IconData prefixIcon,
    required Color primaryBlue,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      hintText: hintText,
      prefixIcon: Icon(prefixIcon),
      suffixIcon: suffixIcon,
      suffixIconConstraints: const BoxConstraints(minHeight: 32, minWidth: 32),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(
          color: Color(0xFFE4EAF0),
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(
          color: primaryBlue,
          width: 2,
        ),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(
          color: Color(0xFFE53935),
        ),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(
          color: Color(0xFFE53935),
          width: 2,
        ),
      ),
      filled: true,
      fillColor: const Color(0xFFF9FBFD),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: 16,
        vertical: 16,
      ),
    );
  }
}

class _RoleButton extends StatelessWidget {
  final String title;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _RoleButton({
    required this.title,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    const Color primaryBlue = Color(0xFF1976D2);
    const Color primaryGreen = Color(0xFF26A69A);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(
          horizontal: 8,
          vertical: 12,
        ),
        decoration: BoxDecoration(
          color: selected
              ? const Color(0xFFEAF4FF)
              : const Color(0xFFF9FBFD),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? primaryBlue
                : const Color(0xFFE4EAF0),
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 24,
              color: selected
                  ? primaryBlue
                  : const Color(0xFF667085),
            ),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected
                      ? FontWeight.w700
                      : FontWeight.w500,
                  color: selected
                      ? primaryBlue
                      : const Color(0xFF667085),
                ),
              ),
            ),
            if (selected) ...[
              const SizedBox(height: 4),
              Container(
                width: 5,
                height: 5,
                decoration: const BoxDecoration(
                  color: primaryGreen,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}