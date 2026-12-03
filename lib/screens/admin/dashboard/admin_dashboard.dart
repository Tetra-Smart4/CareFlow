import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:careflow/core/theme/app_colors.dart';
import 'package:careflow/widgets/common/module_card.dart';

IconData iconFor(String name) {
  const map = <String, IconData>{
    'search': Icons.search,
    'calendar': Icons.calendar_month,
    'queue': Icons.people_alt_outlined,
    'records': Icons.folder_open,
    'prescription': Icons.receipt_long,
    'medication': Icons.medication_outlined,
    'health': Icons.insights,
    'followup': Icons.event_repeat,
    'notification': Icons.notifications_none,
    'emergency': Icons.emergency,
    'profile': Icons.person_outline,
    'appointments': Icons.calendar_today,
    'patients': Icons.person_search,
    'consultation': Icons.medical_information,
    'history': Icons.history,
    'adherence': Icons.fact_check,
    'settings': Icons.settings,
    'quick': Icons.flash_on,
    'doctors': Icons.medical_services,
    'checkin': Icons.how_to_reg,
    'reports': Icons.description,
    'users': Icons.manage_accounts,
    'menu': Icons.menu,
    'more': Icons.more_horiz,
  };
  return map[name] ?? Icons.medical_services_outlined;
}

class AdminDashboard extends StatefulWidget {
  const AdminDashboard({super.key});
  @override
  State<AdminDashboard> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends State<AdminDashboard> {
  int selected = 0;
  String _adminName = 'Admin';
  int _patientsCount = 0;
  int _appointmentsCount = 0;
  int _pendingCount = 0;

  @override
  void initState() {
    super.initState();
    _loadAdminData();
  }

  Future<void> _loadAdminData() async {
    try {
      final client = Supabase.instance.client;
      final user = client.auth.currentUser;
      if (user != null) {
        try {
          final profile = await client
              .from('profiles')
              .select('full_name')
              .eq('id', user.id)
              .maybeSingle();
          if (profile != null && profile['full_name'] != null) {
            final name = profile['full_name'].toString().trim();
            if (name.isNotEmpty) {
              _adminName = name;
            }
          } else {
            final meta = user.userMetadata ?? {};
            final metaName = meta['full_name'] ?? meta['name'];
            if (metaName is String && metaName.trim().isNotEmpty) {
              _adminName = metaName;
            }
          }
        } catch (_) {}
      }

      // 1. Patients count
      try {
        final patients = await client
            .from('profiles')
            .select('id')
            .eq('role', 'patient');
        _patientsCount = (patients as List).length;
      } catch (_) {}

      // 2. Appointments count
      try {
        final appts = await client
            .from('careflow_appointments')
            .select('id');
        _appointmentsCount = (appts as List).length;
      } catch (_) {}

      // 3. Pending/Waiting queue count
      try {
        final pending = await client
            .from('careflow_queue')
            .select('id')
            .eq('status', 'WAITING');
        _pendingCount = (pending as List).length;
      } catch (_) {
        try {
          final pendingAppts = await client
              .from('careflow_appointments')
              .select('id')
              .inFilter('status', ['scheduled', 'pending', 'waiting']);
          _pendingCount = (pendingAppts as List).length;
        } catch (_) {}
      }
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() {});
      }
    }
  }

  void nav(int i) {
    if (i == 0) {
      setState(() => selected = 0);
      return;
    }
    final routes = [
      '/admin/dashboard',
      '/admin/appointments',
      '/admin/patients',
      '/admin/doctors',
      '/admin/more',
    ];
    Navigator.pushReplacementNamed(context, routes[i]);
  }

  @override
  Widget build(BuildContext context) {
    final modules = <Map<String, String>>[
      {
        'title': 'Appointments',
        'subtitle': 'Manage bookings',
        'icon': 'appointments',
        'route': '/admin/appointments',
      },
      {
        'title': 'Patients',
        'subtitle': 'Patient records',
        'icon': 'patients',
        'route': '/admin/patients',
      },
      {
        'title': 'Doctors',
        'subtitle': 'Doctor management',
        'icon': 'doctors',
        'route': '/admin/doctors',
      },
      {
        'title': 'Clinic Queue',
        'subtitle': 'Live queue',
        'icon': 'queue',
        'route': '/admin/queue',
      },
      {
        'title': 'Check-in',
        'subtitle': 'Front desk',
        'icon': 'checkin',
        'route': '/admin/checkin',
      },
      {
        'title': 'Medical Records',
        'subtitle': 'Patient records',
        'icon': 'records',
        'route': '/admin/records',
      },
      {
        'title': 'Prescriptions',
        'subtitle': 'Medication records',
        'icon': 'prescription',
        'route': '/admin/prescriptions',
      },
      {
        'title': 'Follow-ups',
        'subtitle': 'Pending reviews',
        'icon': 'followup',
        'route': '/admin/followups',
      },
      {
        'title': 'Notifications',
        'subtitle': 'Clinic alerts',
        'icon': 'notification',
        'route': '/admin/notifications',
      },
      {
        'title': 'Reports',
        'subtitle': 'Clinic reports',
        'icon': 'reports',
        'route': '/admin/reports',
      },
      {
        'title': 'Clinic Settings',
        'subtitle': 'Services & hours',
        'icon': 'settings',
        'route': '/admin/settings',
      },
      {
        'title': 'User Management',
        'subtitle': 'Access control',
        'icon': 'users',
        'route': '/admin/users',
      },
      {
        'title': 'Calendar',
        'subtitle': 'Clinic schedule',
        'icon': 'calendar',
        'route': '/admin/calendar',
      },
      {
        'title': 'Profile',
        'subtitle': 'Admin account',
        'icon': 'profile',
        'route': '/admin/profile',
      },
      {
        'title': 'Quick Actions',
        'subtitle': 'Shortcuts',
        'icon': 'quick',
        'route': '/admin/quick-actions',
      },
      {
        'title': 'More / Menu',
        'subtitle': 'About and support',
        'icon': 'menu',
        'route': '/admin/more',
      },
    ];
    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.asset(
                'assets/images/careflow_logo.png',
                height: 36,
                fit: BoxFit.contain,
              ),
            ),
            const SizedBox(width: 8),
            const Text('CareFlow'),
          ],
        ),
        actions: [
          IconButton(
            onPressed: () =>
                Navigator.pushNamed(context, '/admin/notifications'),
            icon: const Icon(Icons.notifications_none, size: 22),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => Navigator.pushNamed(context, '/admin/profile'),
              child: const CircleAvatar(
                child: Icon(Icons.person_outline, size: 22),
              ),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadAdminData,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            const Text(
              'Good morning,',
              style: TextStyle(fontSize: 13, color: AppColors.muted),
            ),
            const SizedBox(height: 2),
            Text(
              _adminName,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 4),
            const Text(
              'Connected care, organized for today.',
              style: TextStyle(color: AppColors.muted),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => Navigator.pushNamed(context, '/admin/patients'),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _patientsCount.toString(),
                              style: const TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                                color: AppColors.primary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            const Text(
                              'Patients',
                              style: TextStyle(
                                fontSize: 10,
                                color: AppColors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => Navigator.pushNamed(context, '/admin/appointments'),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _appointmentsCount.toString(),
                              style: const TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                                color: AppColors.primary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            const Text(
                              'Appointments',
                              style: TextStyle(
                                fontSize: 10,
                                color: AppColors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => Navigator.pushNamed(context, '/admin/queue'),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _pendingCount.toString(),
                              style: const TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                                color: AppColors.primary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            const Text(
                              'Pending',
                              style: TextStyle(
                                fontSize: 10,
                                color: AppColors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            const Text(
              'Quick Access',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                crossAxisSpacing: 9,
                mainAxisSpacing: 9,
                childAspectRatio: .86,
              ),
              itemCount: modules.length,
              itemBuilder: (context, i) => ModuleCard(
                icon: iconFor(modules[i]['icon']!),
                title: modules[i]['title']!,
                subtitle: modules[i]['subtitle']!,
                onTap: () => Navigator.pushNamed(context, modules[i]['route']!),
              ),
            ),
            const SizedBox(height: 18),
            Card(
              child: ListTile(
                onTap: () => Navigator.pushNamed(context, '/admin/queue'),
                leading: const CircleAvatar(child: Icon(Icons.auto_awesome, size: 22)),
                title: const Text(
                  "Today's highlight",
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: const Text(
                  'Monitor clinic queue, check-ins, and capacity in real time.',
                ),
                trailing: const Icon(Icons.chevron_right),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: selected,
        onDestinationSelected: nav,
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.home_outlined),
            label: 'Home',
          ),
          const NavigationDestination(
            icon: Icon(Icons.calendar_month),
            label: 'Appointments',
          ),
          const NavigationDestination(
            icon: Icon(Icons.people_outline),
            label: 'Patients',
          ),
          const NavigationDestination(
            icon: Icon(Icons.medical_services_outlined),
            label: 'Doctors',
          ),
          const NavigationDestination(icon: Icon(Icons.menu), label: 'More'),
        ],
      ),
    );
  }
}
