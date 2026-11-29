import 'package:flutter/material.dart';
import 'package:careflow/core/theme/app_colors.dart';

class AdminSplashScreen extends StatelessWidget {
  const AdminSplashScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.white,
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset(
            'assets/images/careflow_logo.png',
            width: 220,
            fit: BoxFit.contain,
          ),
          const SizedBox(height: 16),
          const Text(
            'Clinic Management\nBetter connected care.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.muted, fontSize: 15),
          ),
        ],
      ),
    ),
  );
}
