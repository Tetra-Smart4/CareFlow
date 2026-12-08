import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:careflow/core/theme/app_colors.dart';
import 'package:careflow/widgets/common/module_card.dart';
import 'package:careflow/widgets/medicine/medicine_search_bar_card.dart';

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

class DoctorDashboard extends StatefulWidget {
  const DoctorDashboard({super.key});
  @override
  State<DoctorDashboard> createState() => _DoctorDashboardState();
}

class _DoctorDashboardState extends State<DoctorDashboard> {
  int selected = 0;
  String _doctorName = 'Doctor';
  String _specialization = '';
  String _qualification = '';
  String _doctorCode = '';
  String _affiliatedClinics = '';
  int _todayAppointmentsCount = 0;
  int _completedCount = 0;
  int _followupsCount = 0;

  @override
  void initState() {
    super.initState();
    _loadDoctorData();
  }

  Future<void> _loadDoctorData() async {
    try {
      final client = Supabase.instance.client;
      final user = client.auth.currentUser;
      if (user != null) {
        try {
          final profile = await client
              .from('profiles')
              .select('full_name, qualification')
              .eq('id', user.id)
              .maybeSingle();
          if (profile != null && profile['full_name'] != null) {
            final name = profile['full_name'].toString().trim();
            if (name.isNotEmpty) {
              _doctorName = name.toLowerCase().startsWith('dr.') ? name : 'Dr. $name';
            }
            _qualification = (profile['qualification'] ?? '').toString().trim();
          } else {
            final meta = user.userMetadata ?? {};
            final metaName = meta['full_name'] ?? meta['name'];
            if (metaName is String && metaName.trim().isNotEmpty) {
              _doctorName = metaName.toLowerCase().startsWith('dr.') ? metaName : 'Dr. $metaName';
            }
          }
        } catch (_) {}

        try {
          final docRow = await client
              .from('doctors')
              .select('doctor_id, specialization, qualification')
              .eq('id', user.id)
              .maybeSingle();
          if (docRow != null) {
            _doctorCode = (docRow['doctor_id'] ?? '').toString().trim();
            _specialization = (docRow['specialization'] ?? '').toString().trim();
            final q = (docRow['qualification'] ?? '').toString().trim();
            if (q.isNotEmpty) _qualification = q;
          }
        } catch (_) {}

        try {
          final assocRows = await client
              .from('clinic_doctors')
              .select('clinic_id')
              .eq('doctor_id', user.id)
              .eq('active', true);
          final clinicIds = (assocRows as List)
              .map((e) => e['clinic_id']?.toString() ?? '')
              .where((id) => id.isNotEmpty)
              .toSet()
              .toList();
          if (clinicIds.isNotEmpty) {
            final clinics = await client
                .from('clinics')
                .select('name, city')
                .inFilter('id', clinicIds);
            final names = (clinics as List)
                .map((c) {
                  final n = (c['name'] ?? '').toString().trim();
                  final city = (c['city'] ?? '').toString().trim();
                  return city.isNotEmpty ? '$n ($city)' : n;
                })
                .where((s) => s.isNotEmpty)
                .toList();
            _affiliatedClinics = names.join(' • ');
          }
        } catch (_) {}

        final todayStr = DateTime.now().toIso8601String().split('T')[0];

        try {
          final todayAppts = await client
              .from('careflow_appointments')
              .select('id')
              .eq('doctor_id', user.id)
              .eq('appointment_date', todayStr);
          _todayAppointmentsCount = (todayAppts as List).length;
        } catch (_) {}

        try {
          final completedAppts = await client
              .from('careflow_appointments')
              .select('id')
              .eq('doctor_id', user.id)
              .eq('status', 'completed');
          _completedCount = (completedAppts as List).length;
        } catch (_) {}

        try {
          final followups = await client
              .from('careflow_followups')
              .select('id')
              .eq('doctor_id', user.id);
          _followupsCount = (followups as List).length;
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
      '/doctor/dashboard',
      '/doctor/appointments',
      '/doctor/patients',
      '/doctor/notifications',
      '/doctor/profile',
    ];
    Navigator.pushReplacementNamed(context, routes[i]);
  }

  @override
  Widget build(BuildContext context) {
    final modules = <Map<String, String>>[
      {
        'title': "Today's Appointments",
        'subtitle': 'Manage your day',
        'icon': 'appointments',
        'route': '/doctor/appointments',
      },
      {
        'title': 'Patient Queue',
        'subtitle': 'Next patients',
        'icon': 'queue',
        'route': '/doctor/queue',
      },
      {
        'title': 'Patients',
        'subtitle': 'Search records',
        'icon': 'patients',
        'route': '/doctor/patients',
      },
      {
        'title': 'New Consultation',
        'subtitle': 'Record visit',
        'icon': 'consultation',
        'route': '/doctor/consultation',
      },
      {
        'title': 'Medical History',
        'subtitle': 'Past visits',
        'icon': 'history',
        'route': '/doctor/medical-history',
      },
      {
        'title': 'Prescriptions',
        'subtitle': 'Prescription history',
        'icon': 'prescription',
        'route': '/doctor/prescriptions',
      },
      {
        'title': 'Medication Adherence',
        'subtitle': 'Patient adherence',
        'icon': 'adherence',
        'route': '/doctor/medication-adherence',
      },
      {
        'title': 'Follow-ups',
        'subtitle': 'Schedule reviews',
        'icon': 'followup',
        'route': '/doctor/followups',
      },
      {
        'title': 'Calendar',
        'subtitle': 'Availability',
        'icon': 'calendar',
        'route': '/doctor/calendar',
      },
      {
        'title': 'Notifications',
        'subtitle': 'Alerts',
        'icon': 'notification',
        'route': '/doctor/notifications',
      },
      {
        'title': 'Profile & Settings',
        'subtitle': 'Account settings',
        'icon': 'settings',
        'route': '/doctor/profile',
      },
      {
        'title': 'Quick Actions',
        'subtitle': 'Common actions',
        'icon': 'quick',
        'route': '/doctor/quick-actions',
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
                Navigator.pushNamed(context, '/doctor/notifications'),
            icon: const Icon(Icons.notifications_none, size: 22),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => Navigator.pushNamed(context, '/doctor/profile'),
              child: const CircleAvatar(
                child: Icon(Icons.person_outline, size: 22),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920),
            child: RefreshIndicator(
              onRefresh: _loadDoctorData,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            const Text(
              'Good morning,',
              style: TextStyle(fontSize: 13, color: AppColors.muted),
            ),
            const SizedBox(height: 2),
            Text(
              _doctorName,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 4),
            if (_specialization.isNotEmpty || _qualification.isNotEmpty || _affiliatedClinics.isNotEmpty) ...[
              Text(
                [
                  if (_specialization.isNotEmpty) _specialization,
                  if (_qualification.isNotEmpty) _qualification,
                  if (_doctorCode.isNotEmpty) _doctorCode,
                ].join(' • '),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.primary,
                ),
              ),
              if (_affiliatedClinics.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  'Clinic: $_affiliatedClinics',
                  style: const TextStyle(fontSize: 12.5, color: AppColors.muted),
                ),
              ],
            ] else
              const Text(
                'Connected care, organized for today.',
                style: TextStyle(color: AppColors.muted),
              ),
            const SizedBox(height: 16),
            const MedicineSearchBarCard(role: MedicineCardRole.doctor),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => Navigator.pushNamed(context, '/doctor/appointments'),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _todayAppointmentsCount.toString(),
                              style: const TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                                color: AppColors.primary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            const Text(
                              "Today's Appointments",
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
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
                    onTap: () => Navigator.pushNamed(context, '/doctor/consultation'),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _completedCount.toString(),
                              style: const TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                                color: AppColors.primary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            const Text(
                              'Completed',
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
                    onTap: () => Navigator.pushNamed(context, '/doctor/followups'),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _followupsCount.toString(),
                              style: const TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                                color: AppColors.primary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            const Text(
                              'Follow-ups',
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
            LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.maxWidth;
                final cols = w < 340 ? 2 : (w >= 680 ? 4 : 3);
                final aspect = w < 340 ? 1.1 : (w >= 680 ? 1.08 : 0.86);
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    crossAxisSpacing: 9,
                    mainAxisSpacing: 9,
                    childAspectRatio: aspect,
                  ),
                  itemCount: modules.length,
                  itemBuilder: (context, i) => ModuleCard(
                    icon: iconFor(modules[i]['icon']!),
                    title: modules[i]['title']!,
                    subtitle: modules[i]['subtitle']!,
                    onTap: () => Navigator.pushNamed(context, modules[i]['route']!),
                  ),
                );
              },
            ),
            const SizedBox(height: 18),
            Card(
              child: ListTile(
                onTap: () => Navigator.pushNamed(context, '/doctor/queue'),
                leading: const CircleAvatar(child: Icon(Icons.auto_awesome, size: 22)),
                title: const Text(
                  "Today's highlight",
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: const Text(
                  'Start the next consultation and keep the queue moving.',
                ),
                trailing: const Icon(Icons.chevron_right),
              ),
            ),
          ],
        ),
            ),
          ),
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
            icon: Icon(Icons.notifications_none),
            label: 'Notifications',
          ),
          const NavigationDestination(
            icon: Icon(Icons.person_outline),
            label: 'Profile',
          ),
        ],
      ),
    );
  }
}
