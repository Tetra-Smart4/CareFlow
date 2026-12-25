import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/utils/phone_utils.dart';
import '../../services/auth_service.dart';

typedef SendOtpHandler = Future<AuthResult> Function({required String email});
typedef VerifyOtpChangePasswordHandler = Future<AuthResult> Function({
  required String email,
  required String otp,
  required String newPassword,
});

class ForgotPasswordScreen extends StatefulWidget {
  final SendOtpHandler? onSendOtpForTesting;
  final VerifyOtpChangePasswordHandler? onVerifyAndUpdateForTesting;

  const ForgotPasswordScreen({
    super.key,
    this.onSendOtpForTesting,
    this.onVerifyAndUpdateForTesting,
  });

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final TextEditingController emailController = TextEditingController();
  final TextEditingController otpController = TextEditingController();
  final TextEditingController newPasswordController = TextEditingController();
  final TextEditingController confirmPasswordController =
      TextEditingController();

  bool loading = false;
  bool sent = false;
  bool showOtpFields = false;
  bool passwordUpdated = false;
  bool obscureNew = true;
  bool obscureConfirm = true;
  String? errorMessage;

  static const Color primaryBlue = Color(0xFF1479D1);
  static const Color careGreen = Color(0xFF15803D);
  static const Color background = Color(0xFFF7FBFF);
  static const Color border = Color(0xFFD6E6F3);
  static const Color textDark = Color(0xFF12304A);
  static const Color textGrey = Color(0xFF6B7C8D);
  static const Color lightBlue = Color(0xFFEAF6FF);

  @override
  void initState() {
    super.initState();
    try {
      final currentEmail = Supabase.instance.client.auth.currentUser?.email;
      if (currentEmail != null && currentEmail.trim().isNotEmpty) {
        emailController.text = currentEmail.trim();
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    emailController.dispose();
    otpController.dispose();
    newPasswordController.dispose();
    confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> sendResetOtp() async {
    final email = emailController.text.trim();
    if (email.isEmpty || !PhoneUtils.looksLikeEmail(email)) {
      setState(() => errorMessage = 'Please enter a valid email address.');
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() {
      loading = true;
      errorMessage = null;
      passwordUpdated = false;
    });

    final result = widget.onSendOtpForTesting != null
        ? await widget.onSendOtpForTesting!(email: email)
        : await AuthService().sendPasswordResetOtp(email: email);

    if (!mounted) return;
    setState(() {
      loading = false;
      if (result.success) {
        sent = true;
        showOtpFields = true;
      } else {
        errorMessage =
            result.error ?? 'Unable to send OTP email. Please try again.';
      }
    });

    if (result.success) {
      _showMessage('Email OTP / reset link sent to $email.');
    }
  }

  Future<void> verifyAndChangePassword() async {
    final email = emailController.text.trim();
    final otp = otpController.text.trim();
    final newPassword = newPasswordController.text;
    final confirmPassword = confirmPasswordController.text;

    if (!PhoneUtils.looksLikeEmail(email)) {
      setState(() => errorMessage = 'Please enter a valid email address.');
      return;
    }
    if (otp.length < 6) {
      setState(
        () => errorMessage = 'Please enter the 6-digit OTP from your email.',
      );
      return;
    }
    if (newPassword.length < 6) {
      setState(
        () => errorMessage = 'New password must be at least 6 characters.',
      );
      return;
    }
    if (newPassword != confirmPassword) {
      setState(() => errorMessage = 'Passwords do not match.');
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() {
      loading = true;
      errorMessage = null;
    });

    final result = widget.onVerifyAndUpdateForTesting != null
        ? await widget.onVerifyAndUpdateForTesting!(
            email: email,
            otp: otp,
            newPassword: newPassword,
          )
        : await AuthService().verifyPasswordResetOtpAndUpdatePassword(
            email: email,
            otp: otp,
            newPassword: newPassword,
          );

    if (!mounted) return;
    setState(() {
      loading = false;
      if (result.success) {
        passwordUpdated = true;
      } else {
        errorMessage = result.error ??
            'Could not verify OTP or update password. Please try again.';
      }
    });

    if (result.success) {
      _showMessage('Password updated successfully.');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.all(16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
  }

  InputDecoration _decoration({
    required String label,
    required IconData icon,
    String? hint,
    Widget? suffix,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: Icon(icon, color: primaryBlue),
      suffixIcon: suffix,
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: const BorderSide(color: border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: const BorderSide(color: border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: const BorderSide(color: primaryBlue, width: 1.5),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: textDark,
        elevation: 0,
        title: const Text(
          'Change Password (Email OTP)',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 30),
              children: [
                Center(
                  child: Container(
                    width: 76,
                    height: 76,
                    decoration: BoxDecoration(
                      color: passwordUpdated
                          ? const Color(0xFFDCFCE7)
                          : lightBlue,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Icon(
                      passwordUpdated
                          ? Icons.verified_user_rounded
                          : Icons.lock_reset_rounded,
                      size: 40,
                      color: passwordUpdated ? careGreen : primaryBlue,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  passwordUpdated
                      ? 'Password changed'
                      : 'Reset or change password',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 25,
                    fontWeight: FontWeight.w800,
                    color: textDark,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  passwordUpdated
                      ? 'You can now log in using your email or phone number with your new password.'
                      : 'We will send a free 6-digit OTP code to your registered email address (no SMS charges).',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13.5,
                    height: 1.45,
                    color: textGrey,
                  ),
                ),
                const SizedBox(height: 24),
                if (errorMessage != null) ...[
                  Container(
                    key: const Key('otp_error_banner'),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFCA5A5)),
                    ),
                    child: Text(
                      errorMessage!,
                      style: const TextStyle(
                        color: Color(0xFF991B1B),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                if (!passwordUpdated) ...[
                  TextField(
                    key: const Key('otp_reset_email_field'),
                    controller: emailController,
                    enabled: !loading,
                    keyboardType: TextInputType.emailAddress,
                    textInputAction:
                        showOtpFields ? TextInputAction.next : TextInputAction.done,
                    onSubmitted: (_) {
                      if (!loading && !showOtpFields) sendResetOtp();
                    },
                    decoration: _decoration(
                      label: 'Registered Email Address',
                      hint: 'e.g., aarav@gmail.com',
                      icon: Icons.email_outlined,
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    height: 52,
                    child: ElevatedButton(
                      key: const Key('otp_send_btn'),
                      onPressed: loading ? null : sendResetOtp,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: primaryBlue,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(13),
                        ),
                      ),
                      child: loading && !showOtpFields
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                color: Colors.white,
                                strokeWidth: 2.5,
                              ),
                            )
                          : Text(
                              sent ? 'Resend OTP Code' : 'Send Email OTP',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                    ),
                  ),
                  if (!showOtpFields)
                    Align(
                      alignment: Alignment.center,
                      child: TextButton(
                        key: const Key('otp_already_have_code_btn'),
                        onPressed: () => setState(() => showOtpFields = true),
                        child: const Text(
                          'Already have an OTP code?',
                          style: TextStyle(
                            color: primaryBlue,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  if (sent) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(13),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEAF8F0),
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(color: const Color(0xFFB9E3C8)),
                      ),
                      child: const Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.check_circle_outline,
                            color: Colors.green,
                            size: 20,
                          ),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Check your inbox for the 6-digit OTP code (or reset link) and enter it below.',
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.4,
                                color: Color(0xFF23643A),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (showOtpFields) ...[
                    const SizedBox(height: 18),
                    TextField(
                      key: const Key('otp_code_field'),
                      controller: otpController,
                      enabled: !loading,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.next,
                      decoration: _decoration(
                        label: '6-digit Email OTP Code',
                        hint: 'e.g., 123456',
                        icon: Icons.pin_outlined,
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      key: const Key('otp_new_password_field'),
                      controller: newPasswordController,
                      enabled: !loading,
                      obscureText: obscureNew,
                      textInputAction: TextInputAction.next,
                      decoration: _decoration(
                        label: 'New Password',
                        hint: 'Min. 6 characters',
                        icon: Icons.lock_outline,
                        suffix: IconButton(
                          icon: Icon(
                            obscureNew
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                          onPressed: () =>
                              setState(() => obscureNew = !obscureNew),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      key: const Key('otp_confirm_password_field'),
                      controller: confirmPasswordController,
                      enabled: !loading,
                      obscureText: obscureConfirm,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) {
                        if (!loading) verifyAndChangePassword();
                      },
                      decoration: _decoration(
                        label: 'Confirm New Password',
                        hint: 'Re-enter new password',
                        icon: Icons.lock_reset_outlined,
                        suffix: IconButton(
                          icon: Icon(
                            obscureConfirm
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                          onPressed: () =>
                              setState(() => obscureConfirm = !obscureConfirm),
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    SizedBox(
                      height: 52,
                      child: ElevatedButton(
                        key: const Key('otp_verify_update_btn'),
                        onPressed: loading ? null : verifyAndChangePassword,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: careGreen,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                          ),
                        ),
                        child: loading
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  color: Colors.white,
                                  strokeWidth: 2.5,
                                ),
                              )
                            : const Text(
                                'Verify OTP & Change Password',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                      ),
                    ),
                  ],
                ],
                const SizedBox(height: 22),
                Center(
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text(
                      'Back',
                      style: TextStyle(
                        color: primaryBlue,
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
    );
  }
}
