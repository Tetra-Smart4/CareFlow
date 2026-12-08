import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/config/supabase_config.dart';
import 'core/constants/role_constants.dart';
import 'core/routing/auth_guard.dart';
import 'core/routing/role_guard.dart';
import 'core/theme/app_theme.dart';
import 'screens/admin/platform/platform_admin_dashboard.dart';
import 'screens/auth/platform_admin_login_screen.dart';
import 'screens/auth/reset_password_screen.dart';
import 'services/auth_service.dart';

final GlobalKey<NavigatorState> careFlowAdminNavigatorKey =
    GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (SupabaseConfig.isConfigured) {
    await Supabase.initialize(
      url: SupabaseConfig.url,
      publishableKey: SupabaseConfig.publishableKey,
    );
    Supabase.instance.client.auth.onAuthStateChange.listen((data) {
      if (data.event == AuthChangeEvent.passwordRecovery) {
        careFlowAdminNavigatorKey.currentState
            ?.pushNamed('/auth/reset-password');
      }
    });
  }
  runApp(const CareFlowAdminApp());
}

class CareFlowAdminApp extends StatelessWidget {
  const CareFlowAdminApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: careFlowAdminNavigatorKey,
      title: 'CareFlow Platform Control',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      initialRoute: '/',
      routes: {
        '/': (_) => const _AdminBootstrapGate(),
        '/admin/login': (_) => const PlatformAdminLoginScreen(),
        '/admin/platform': (_) => const _AdminGuardedDashboard(),
        '/admin/platform-dashboard': (_) => const _AdminGuardedDashboard(),
        '/auth/reset-password': (_) => const ResetPasswordScreen(),
      },
      onUnknownRoute: (_) => MaterialPageRoute(
        builder: (_) => const PlatformAdminLoginScreen(),
      ),
    );
  }
}

class _AdminBootstrapGate extends StatefulWidget {
  const _AdminBootstrapGate();

  @override
  State<_AdminBootstrapGate> createState() => _AdminBootstrapGateState();
}

class _AdminBootstrapGateState extends State<_AdminBootstrapGate> {
  @override
  void initState() {
    super.initState();
    _resolveSession();
  }

  Future<void> _resolveSession() async {
    final target = await AuthService().getInitialRoute(forAdminApp: true);
    if (!mounted) return;
    Navigator.pushNamedAndRemoveUntil(context, target, (_) => false);
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(child: CircularProgressIndicator()),
    );
  }
}

class _AdminGuardedDashboard extends StatefulWidget {
  const _AdminGuardedDashboard();

  @override
  State<_AdminGuardedDashboard> createState() => _AdminGuardedDashboardState();
}

class _AdminGuardedDashboardState extends State<_AdminGuardedDashboard> {
  static const AuthGuard _authGuard = AuthGuard();
  static const RoleGuard _roleGuard = RoleGuard();

  bool _checking = true;
  bool _authorized = false;
  bool _redirected = false;

  @override
  void initState() {
    super.initState();
    _verifyPlatformAdmin();
  }

  Future<void> _verifyPlatformAdmin() async {
    SupabaseClient? client;
    try {
      client = Supabase.instance.client;
    } catch (_) {
      if (mounted) {
        setState(() {
          _authorized = false;
          _checking = false;
        });
      }
      _redirectToLogin();
      return;
    }

    if (!_authGuard.canEnter(authenticated: client.auth.currentUser != null)) {
      _redirectToLogin();
      return;
    }

    final role = await _roleGuard.fetchCurrentRole();
    if (!mounted) return;

    if (role == null ||
        !_roleGuard.canEnter(
          currentRole: role,
          requiredRole: RoleConstants.platformAdmin,
        )) {
      await client.auth.signOut();
      _redirectToLogin();
      return;
    }

    setState(() {
      _authorized = true;
      _checking = false;
    });
  }

  void _redirectToLogin() {
    if (!mounted || _redirected) return;
    _redirected = true;
    setState(() {
      _authorized = false;
      _checking = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        Navigator.pushNamedAndRemoveUntil(context, '/admin/login', (_) => false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (!_authorized) {
      return const Scaffold(
        body: Center(child: Text('Platform Admin access required. Redirecting...')),
      );
    }
    return const PlatformAdminDashboard(logoutRoute: '/admin/login');
  }
}
