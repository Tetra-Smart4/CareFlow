import 'package:flutter/material.dart';

/// Shared root navigator key used for deep-linking from notifications
/// and auth events without pulling route/screen imports into services.
final GlobalKey<NavigatorState> careFlowNavigatorKey =
    GlobalKey<NavigatorState>();
