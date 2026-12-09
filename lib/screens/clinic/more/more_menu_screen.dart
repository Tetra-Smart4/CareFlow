import 'package:flutter/material.dart';
import '../../../core/theme/color_tokens.dart';
import '../../../services/auth_service.dart';
import '../inventory/inventory_screen.dart';

/// Tab 5 — More screen organizing unified Medicine & Inventory Catalog,
/// Doctor & Schedule Management, and Admin & Settings.
class MoreMenuScreen extends StatelessWidget {
  const MoreMenuScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ColorTokens.background,
      appBar: AppBar(
        title: const Text('More & Clinic Tools'),
        actions: [
          IconButton(
            tooltip: 'Logout',
            icon: const Icon(Icons.logout_rounded, color: ColorTokens.error),
            onPressed: () async {
              try {
                await AuthService().signOut();
              } catch (_) {}
              if (context.mounted) {
                Navigator.pushNamedAndRemoveUntil(
                  context,
                  '/auth/login',
                  (route) => false,
                );
              }
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          const _MoreSectionHeader('MEDICINE & INVENTORY CATALOG'),
          _UnifiedCatalogCard(
            onOpenUnified: () =>
                Navigator.pushNamed(context, '/clinic/inventory'),
            onOpenTab: (tabIndex) {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => InventoryScreen(initialTabIndex: tabIndex),
                ),
              );
            },
          ),
          const SizedBox(height: 20),
          const _MoreSectionHeader('DOCTOR & SCHEDULE MANAGEMENT'),
          _MoreGroupCard(
            items: const [
              _MoreNavItem(
                icon: Icons.person_add_alt_1_rounded,
                title: 'Add Doctor',
                subtitle: 'Create & onboard a new clinic practitioner',
                route: '/clinic/doctors/add',
                accent: ColorTokens.primaryBlue,
              ),
              _MoreNavItem(
                icon: Icons.medical_services_rounded,
                title: 'Doctor Availability',
                subtitle: 'Manage on-duty status, slots & consultation fees',
                route: '/clinic/doctors',
                accent: ColorTokens.careGreen,
              ),
              _MoreNavItem(
                icon: Icons.calendar_month_rounded,
                title: "Today's Calendar & Appointments",
                subtitle: 'Today, Upcoming, Completed & Cancelled visits',
                route: '/clinic/calendar',
                accent: ColorTokens.primaryBlue,
              ),
              _MoreNavItem(
                icon: Icons.event_repeat_rounded,
                title: 'Follow-ups',
                subtitle: 'Schedule & monitor post-visit care reminders',
                route: '/clinic/followups',
                accent: ColorTokens.warning,
              ),
              _MoreNavItem(
                icon: Icons.receipt_long_rounded,
                title: 'Bills / Billing',
                subtitle: 'Consultation invoices, payments & receipts',
                route: '/clinic/billing',
                accent: ColorTokens.careGreen,
              ),
            ],
          ),
          const SizedBox(height: 20),
          const _MoreSectionHeader('ADMIN & SETTINGS'),
          _MoreGroupCard(
            items: const [
              _MoreNavItem(
                icon: Icons.analytics_rounded,
                title: 'Analytics',
                subtitle: 'Visit trends, consultation volume & bottlenecks',
                route: '/clinic/analytics',
                accent: ColorTokens.primaryBlue,
              ),
              _MoreNavItem(
                icon: Icons.description_rounded,
                title: 'Reports',
                subtitle: 'Lab reports, scans & uploaded patient records',
                route: '/clinic/reports',
                accent: ColorTokens.primaryBlue,
              ),
              _MoreNavItem(
                icon: Icons.notifications_active_rounded,
                title: 'Notifications',
                subtitle: 'Clinic alerts, queue notices & system messages',
                route: '/clinic/notifications',
                accent: ColorTokens.warning,
              ),
              _MoreNavItem(
                icon: Icons.manage_accounts_rounded,
                title: 'User Management',
                subtitle: 'Manage receptionists, nurses & staff accounts',
                route: '/clinic/users',
                accent: ColorTokens.navy,
              ),
              _MoreNavItem(
                icon: Icons.settings_rounded,
                title: 'Clinic Settings',
                subtitle: 'Services, hours, queue rules & notification alerts',
                route: '/clinic/settings',
                accent: ColorTokens.textSecondary,
              ),
              _MoreNavItem(
                icon: Icons.local_hospital_rounded,
                title: 'Clinic Information',
                subtitle: 'Facility profile, license, address & specialties',
                route: '/clinic/info',
                accent: ColorTokens.careGreen,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MoreSectionHeader extends StatelessWidget {
  final String title;
  const _MoreSectionHeader(this.title);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.8,
          color: ColorTokens.textSecondary,
        ),
      ),
    );
  }
}

class _UnifiedCatalogCard extends StatelessWidget {
  final VoidCallback onOpenUnified;
  final ValueChanged<int> onOpenTab;

  const _UnifiedCatalogCard({
    required this.onOpenUnified,
    required this.onOpenTab,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: ColorTokens.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onOpenUnified,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: ColorTokens.primaryBlue.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.inventory_2_rounded,
                      color: ColorTokens.primaryBlue,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Catalog & Inventory',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: ColorTokens.darkNavy,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Unified stock, medicine catalog, expiry alerts & suppliers',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: ColorTokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: ColorTokens.textMuted,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _CatalogChip(
                    label: 'Clinic Inventory',
                    icon: Icons.medication_outlined,
                    onTap: () => onOpenTab(0),
                  ),
                  _CatalogChip(
                    label: 'Medicine Catalog',
                    icon: Icons.menu_book_rounded,
                    onTap: () => onOpenTab(1),
                  ),
                  _CatalogChip(
                    label: 'Regular Alerts',
                    icon: Icons.warning_amber_rounded,
                    onTap: () => onOpenTab(2),
                  ),
                  _CatalogChip(
                    label: 'Supplier Info',
                    icon: Icons.local_shipping_outlined,
                    onTap: () => onOpenTab(3),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CatalogChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  const _CatalogChip({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      avatar: Icon(icon, size: 15, color: ColorTokens.primaryBlue),
      label: Text(
        label,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: ColorTokens.darkNavy,
        ),
      ),
      backgroundColor: ColorTokens.background,
      side: const BorderSide(color: ColorTokens.border),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      onPressed: onTap,
    );
  }
}

class _MoreGroupCard extends StatelessWidget {
  final List<_MoreNavItem> items;

  const _MoreGroupCard({required this.items});

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: ColorTokens.border),
      ),
      child: Column(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const Divider(height: 1, indent: 58),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 4,
              ),
              leading: Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: items[i].accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(items[i].icon, color: items[i].accent, size: 20),
              ),
              title: Text(
                items[i].title,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: ColorTokens.darkNavy,
                ),
              ),
              subtitle: Text(
                items[i].subtitle,
                style: const TextStyle(
                  fontSize: 12,
                  color: ColorTokens.textSecondary,
                ),
              ),
              trailing: const Icon(
                Icons.chevron_right_rounded,
                color: ColorTokens.textMuted,
              ),
              onTap: () => Navigator.pushNamed(context, items[i].route),
            ),
          ],
        ],
      ),
    );
  }
}

class _MoreNavItem {
  final IconData icon;
  final String title;
  final String subtitle;
  final String route;
  final Color accent;

  const _MoreNavItem({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.route,
    required this.accent,
  });
}
