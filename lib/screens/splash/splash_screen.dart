import 'dart:async';

import 'package:flutter/material.dart';
import 'package:careflow/services/auth_service.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();

    _timer = Timer(const Duration(seconds: 2), () async {
      if (!mounted) {
        return;
      }
      final route = await AuthService().getInitialRoute();
      if (!mounted) return;
      Navigator.pushReplacementNamed(context, route);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const Color primaryBlue = Color(0xFF1976D2);
    const Color textPrimary = Color(0xFF172033);
    const Color textSecondary = Color(0xFF667085);

    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // ----------------------------------------------------------
                // CAREFLOW LOGO
                // ----------------------------------------------------------
                Image.asset(
                  'assets/images/careflow_logo.png',
                  width: 220,
                  fit: BoxFit.contain,
                ),

                const SizedBox(height: 18),

                const Text(
                  'Connected care, better health.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 16,
                    color: textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),

                const SizedBox(height: 12),

                const Text(
                  'Your health journey in one place',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    color: textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),

                const SizedBox(height: 42),

                // ----------------------------------------------------------
                // LOADING INDICATOR
                // ----------------------------------------------------------

                const SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      primaryBlue,
                    ),
                  ),
                ),

                const SizedBox(height: 16),

                const Text(
                  'Getting things ready...',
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
    );
  }
}