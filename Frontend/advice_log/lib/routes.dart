import 'package:flutter/material.dart';

class Routes {
  static final AppRoute onboarding = AppRoute('Onboarding', '/onboarding');

  /// Main shell with the bottom navigation tabs.
  static final AppRoute home = AppRoute('Home', '/home');
  static final AppRoute chat = AppRoute('Chat', '/chat');
  static final AppRoute report = AppRoute('Report', '/report');

  /// The tabs, in order. Write sits in the middle of the tab bar as a
  /// round button: it opens the Write sheet and is not a tab of its own.
  static final AppRoute overview = AppRoute(
    'nav.home',
    '/home/overview',
    iconData: Icons.home_outlined,
    selectedIconData: Icons.home_rounded,
  );
  static final AppRoute history = AppRoute(
    'nav.history',
    '/home/history',
    iconData: Icons.calendar_month_outlined,
    selectedIconData: Icons.calendar_month,
  );
  static final AppRoute write = AppRoute(
    'nav.write',
    '/home/write',
    iconData: Icons.edit_outlined,
    selectedIconData: Icons.edit,
  );
  static final AppRoute doctor = AppRoute(
    'nav.doctor',
    '/home/doctor',
    iconData: Icons.medical_information_outlined,
    selectedIconData: Icons.medical_information,
  );
  static final AppRoute move = AppRoute(
    'nav.move',
    '/home/move',
    iconData: Icons.directions_walk,
    selectedIconData: Icons.directions_run,
  );

  static final List<AppRoute> tabs = [overview, history, doctor, move];
}

/// Lets services (notification taps) navigate.
final appNavigatorKey = GlobalKey<NavigatorState>();

class AppRoute {
  String name;
  String path;
  IconData? iconData;
  IconData? selectedIconData;

  AppRoute(this.name, this.path, {this.iconData, this.selectedIconData});
}
