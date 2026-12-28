part of 'settings_bloc.dart';

abstract class SettingsState {}

class SettingsLoadingState extends SettingsState {}

class SettingsLoadedState extends SettingsState {
  final UserProfile profile;
  final Map<String, int> stats;

  /// Face ID / passcode when opening the app.
  final bool appLock;

  final bool dailyReminder;

  /// "20:00"
  final String dailyReminderTime;
  final bool followUps;

  /// Apple Health / Health Connect; null when the platform has none.
  final HealthOverview? health;
  final bool healthSyncing;

  SettingsLoadedState({
    required this.profile,
    required this.stats,
    this.appLock = false,
    this.dailyReminder = false,
    this.dailyReminderTime = '20:00',
    this.followUps = false,
    this.health,
    this.healthSyncing = false,
  });
}

/// Everything was wiped; the UI should return to onboarding.
class SettingsResetState extends SettingsState {}
