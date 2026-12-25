import 'dart:async';

import 'package:flutter/material.dart';
import 'package:careflow/services/auth_service.dart';
import 'package:careflow/widgets/common/careflow_brand_title.dart';

/// Instagram-style minimalist splash screen: clean white canvas, centered
/// CareFlow logo with subtle ~1.1s fade & scale animation, then direct routing
/// to Home (signed in) or Login (signed out).
class PatientSplashScreen extends StatefulWidget {
  final Duration splashDelay;
  final Future<String> Function()? resolveInitialRouteForTesting;

  const PatientSplashScreen({
    super.key,
    this.splashDelay = const Duration(milliseconds: 1200),
    this.resolveInitialRouteForTesting,
  });

  @override
  State<PatientSplashScreen> createState() => _PatientSplashScreenState();
}

class _PatientSplashScreenState extends State<PatientSplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animationController;
  late final Animation<double> _fadeAnimation;
  late final Animation<double> _scaleAnimation;
  Timer? _navTimer;

  @override
  void initState() {
    super.initState();

    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1050),
    );

    _fadeAnimation = CurvedAnimation(
      parent: _animationController,
      curve: Curves.easeOut,
    );

    _scaleAnimation = Tween<double>(
      begin: 0.90,
      end: 1.0,
    ).animate(
      CurvedAnimation(
        parent: _animationController,
        curve: Curves.easeOutCubic,
      ),
    );

    _animationController.forward();

    _navTimer = Timer(widget.splashDelay, () async {
      if (!mounted) return;
      final route = widget.resolveInitialRouteForTesting != null
          ? await widget.resolveInitialRouteForTesting!()
          : await AuthService().getInitialRoute();
      if (!mounted) return;
      Navigator.pushReplacementNamed(context, route);
    });
  }

  @override
  void dispose() {
    _navTimer?.cancel();
    _animationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final logoWidth = screenWidth < 500 ? screenWidth * 0.68 : 300.0;

    return Scaffold(
      key: const Key('careflow_splash_screen'),
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Center(
          child: FadeTransition(
            opacity: _fadeAnimation,
            child: ScaleTransition(
              scale: _scaleAnimation,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Image.asset(
                    'assets/images/careflow_logo.png',
                    width: logoWidth,
                    fit: BoxFit.contain,
                    errorBuilder: (context, error, stackTrace) =>
                        const CareFlowBrandTitle(
                      iconSize: 64,
                      fontSize: 32,
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'Your Health Journey, Simple & Safe',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFF64748B),
                      letterSpacing: 0.2,
                    ),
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
