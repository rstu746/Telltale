import 'package:advice_log/models/ai_tone.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/reminder_service.dart';

class SettingsRepository {
  static const String _profileKey = 'profile';

  UserProfile getProfile() {
    final raw = Database.getSetting<Map>(_profileKey);
    return raw == null ? const UserProfile() : UserProfile.fromJson(raw);
  }

  Future<void> saveProfile(UserProfile profile) async {
    await Database.setSetting(_profileKey, profile.toJson());
  }

  Future<UserProfile> updateTone(AiTone tone) async {
    final profile = getProfile().copyWith(tone: tone);
    await saveProfile(profile);
    return profile;
  }

  // ------------------------------------------------------------------ AI

  static const String _onDeviceModelKey = 'onDeviceModelId';

  /// The downloaded on-device model, if any.
  String? get onDeviceModelId => Database.getSetting<String>(_onDeviceModelKey);

  Future<void> setOnDeviceModelId(String? id) =>
      Database.setSetting(_onDeviceModelKey, id);

  static const String _understandingKey = 'understandingModelInstalled';

  /// The small model that recognises what an entry is about.
  bool get understandingInstalled =>
      Database.getSetting<bool>(_understandingKey) ?? false;

  Future<void> setUnderstandingInstalled(bool value) =>
      Database.setSetting(_understandingKey, value);

  Future<void> resetAll() async {
    await _cancelReminders();
    await Database.clearAllData(includeSettings: true);
    Database.deletePutAsideJournals();
  }

  Future<void> clearHealthData() async {
    await _cancelReminders();
    await Database.clearAllData();
    Database.deletePutAsideJournals();
  }

  /// Follow-ups and medicine reminders go with the data they are for.
  Future<void> _cancelReminders() async {
    if (!getIt.isRegistered<ReminderService>()) return;
    final reminders = getIt<ReminderService>();
    try {
      for (final c in Database.getAllChats(includeHidden: true)) {
        await reminders.cancelFollowUp(c.id);
      }
      await reminders.scheduleMedicines(const []);
    } catch (_) {
      // Notifications unavailable: nothing is scheduled then either.
    }
  }
}
