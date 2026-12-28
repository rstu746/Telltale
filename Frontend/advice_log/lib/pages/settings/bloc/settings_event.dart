part of 'settings_bloc.dart';

abstract class SettingsEvent {}

class LoadSettingsEvent extends SettingsEvent {}

class UpdateNameEvent extends SettingsEvent {
  final String name;

  UpdateNameEvent(this.name);
}

class ClearHealthDataEvent extends SettingsEvent {}

class ResetAppEvent extends SettingsEvent {}

/// Imports the latest device data now.
class SyncHealthEvent extends SettingsEvent {
  SyncHealthEvent({this.full = false});

  /// Ask for access again and read the last 30 days again.
  final bool full;
}

/// Stops importing device data and deletes what was imported.
class DisconnectHealthEvent extends SettingsEvent {}
