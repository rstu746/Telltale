import 'package:advice_log/models/chat.dart';
import 'package:advice_log/services/database.dart';

/// After a remark about suicide or self-harm, the app checks in gently once:
/// in the next reply and on the Today screen, with the crisis lines and the
/// GP, instead of "Yesterday: poor sleep, how is it today?". It is asked
/// once, for a few days; never as a reminder that shows health details.
class CrisisFollowUp {
  const CrisisFollowUp._();

  static const String _key = 'crisisChecked';

  /// How long after the remark the app still checks in.
  static const Duration window = Duration(days: 3);

  /// Entries the app already checked in about.
  static Set<String> get checked {
    try {
      return {
        for (final id in Database.getSetting<List>(_key) ?? const []) '$id',
      };
    } catch (_) {
      // No database (tests of the reply alone).
      return {};
    }
  }

  static Future<void> markChecked(Iterable<String> chatIds) async {
    final ids = [...checked, ...chatIds.where((id) => !checked.contains(id))];
    // Old ids are only kept for a while.
    await Database.setSetting(
      _key,
      ids.length > 50 ? ids.sublist(ids.length - 50) : ids,
    );
  }

  /// There is a new remark in [chatId]: to be checked on again.
  static Future<void> markDue(String chatId) async {
    final ids = checked;
    if (!ids.remove(chatId)) return;
    await Database.setSetting(_key, [...ids]);
  }

  /// Whether [chat], an entry with such a remark, is still to be checked on
  /// at [now].
  static bool due(Chat chat, DateTime now, {Set<String>? done}) =>
      !(done ?? checked).contains(chat.id) &&
      now.difference(chat.lastActivity) < window;
}
