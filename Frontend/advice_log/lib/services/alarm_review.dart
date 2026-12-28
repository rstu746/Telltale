import 'package:advice_log/services/database.dart';
import 'package:clock/clock.dart';

/// What the user said about an entry's alarm.
enum AlarmStatus {
  /// "You mentioned chest pain. Do you have it now?" is waiting.
  asked,

  /// "Yes, I have it now": urgent.
  yes,

  /// "No, it has gone": logged without an alarm.
  no,

  /// "This wasn't an emergency" on the banner.
  dismissed,
}

/// The user's word on an entry's alarm, with the date: whether they still
/// have a chest pain they said was earlier, or that the alarm wasn't an
/// emergency. An alarm they cleared is left out of the report, the list
/// for the doctor and the counts; the entry keeps a dated note (never
/// shown in the report). A remark about suicide or self-harm can't be
/// cleared.
class AlarmReview {
  const AlarmReview._();

  static const String key = 'alarmReview';

  static Map<String, Map<String, Object?>> _all() {
    try {
      return {
        for (final e in (Database.getSetting<Map>(key) ?? const {}).entries)
          '${e.key}': {
            for (final f in (e.value as Map).entries) '${f.key}': f.value,
          },
      };
    } catch (_) {
      // No database (tests of the replies alone).
      return {};
    }
  }

  static ({AlarmStatus status, int upTo, DateTime at})? of(String chatId) {
    final r = _all()[chatId];
    if (r == null) return null;
    final status = AlarmStatus.values
        .where((s) => s.name == r['status'])
        .firstOrNull;
    final at = DateTime.tryParse('${r['at']}');
    if (status == null || at == null) return null;
    return (status: status, upTo: int.tryParse('${r['upTo']}') ?? 0, at: at);
  }

  static Future<void> _set(String chatId, AlarmStatus status, int upTo) async {
    final all = _all();
    all[chatId] = {
      'status': status.name,
      'upTo': upTo,
      'at': clock.now().toIso8601String(),
    };
    await Database.setSetting(key, all);
  }

  /// The record of [chatId] as stored, to put back with [restore].
  static Map<String, Object?>? rawOf(String chatId) => _all()[chatId];

  /// Puts back what [rawOf] gave; with null, nothing was said about it.
  static Future<void> restore(String chatId, Map<String, Object?>? raw) async {
    final all = _all();
    if (raw == null) {
      if (all.remove(chatId) == null) return;
    } else {
      all[chatId] = raw;
    }
    await Database.setSetting(key, all);
  }

  /// How many of the entry's own messages had their alarm cleared (0:
  /// none). Anything written after them counts again.
  static int clearedUpTo(String chatId) {
    final r = of(chatId);
    return r != null &&
            (r.status == AlarmStatus.no || r.status == AlarmStatus.dismissed)
        ? r.upTo
        : 0;
  }

  /// "Do you have it now?" is waiting for an answer.
  static bool pending(String chatId) => of(chatId)?.status == AlarmStatus.asked;

  /// Asked "do you have it now?" about the first [userMessages] messages.
  static Future<void> ask(String chatId, int userMessages) =>
      _set(chatId, AlarmStatus.asked, userMessages);

  /// The answer to "do you have it now?".
  static Future<void> answerNow(
    String chatId, {
    required bool yes,
    required int userMessages,
  }) => _set(chatId, yes ? AlarmStatus.yes : AlarmStatus.no, userMessages);

  /// "This wasn't an emergency" for the first [userMessages] messages.
  static Future<void> dismiss(String chatId, int userMessages) =>
      _set(chatId, AlarmStatus.dismissed, userMessages);
}
