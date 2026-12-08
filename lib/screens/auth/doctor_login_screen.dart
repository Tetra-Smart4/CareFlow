import 'package:flutter/material.dart';

import 'login_screen.dart';

class DoctorLoginScreen extends StatelessWidget {
  const DoctorLoginScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const LoginScreen(
      initialRole: LoginRole.doctor,
    );
  }
}
