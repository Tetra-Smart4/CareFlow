import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/app.dart';
import 'core/config/supabase_config.dart';
import 'services/notification_service.dart';
import 'services/offline_sync_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(OfflineSyncService.instance.initialize());
  if (SupabaseConfig.isConfigured) {
    await Supabase.initialize(
      url: SupabaseConfig.url,
      publishableKey: SupabaseConfig.publishableKey,
    );
    Supabase.instance.client.auth.onAuthStateChange.listen((data) {
      if (data.event == AuthChangeEvent.passwordRecovery) {
        careFlowNavigatorKey.currentState?.pushNamed('/auth/reset-password');
      } else if (data.event == AuthChangeEvent.signedIn &&
          data.session?.user != null) {
        unawaited(
          NotificationService.instance.onUserAuthenticated(data.session!.user.id),
        );
        unawaited(
          OfflineSyncService.instance.checkConnectivityAndSync(
            userId: data.session!.user.id,
          ),
        );
      }
    });
  }

  await NotificationService.instance.initialize();
  final existingUser = SupabaseConfig.isConfigured
      ? Supabase.instance.client.auth.currentUser
      : null;
  if (existingUser != null) {
    unawaited(NotificationService.instance.onUserAuthenticated(existingUser.id));
    unawaited(
      OfflineSyncService.instance.refreshPendingCount(userId: existingUser.id),
    );
  }

  runApp(const CareFlowApp());

  WidgetsBinding.instance.addPostFrameCallback((_) {
    NotificationService.instance.flushPendingNavigation();
  });
}
