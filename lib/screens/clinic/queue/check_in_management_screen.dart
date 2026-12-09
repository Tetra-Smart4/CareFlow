import 'package:flutter/material.dart';
import '../../../core/theme/color_tokens.dart';
import 'qr_checkin_tab_screen.dart';

class CheckInManagementScreen extends StatelessWidget {
  const CheckInManagementScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ColorTokens.background,
      appBar: AppBar(
        title: const Text('Manual Patient Check-In'),
      ),
      body: const SafeArea(
        child: ManualPatientCheckInPanel(),
      ),
    );
  }
}
