import 'package:flutter/material.dart';
import 'package:careflow/widgets/common/notification_bell_button.dart';

class StaffDashboard extends StatelessWidget {
  const StaffDashboard({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Staff Dashboard'),
        actions: [
          NotificationBellButton(
            onPressed: () =>
                Navigator.pushNamed(context, '/clinic/notifications'),
          ),
        ],
      ),
      body: const Center(
        child: Text('Welcome to Staff Dashboard'),
      ),
    );
  }
}
