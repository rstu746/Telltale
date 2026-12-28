import 'package:advice_log/services/database.dart';
import 'package:flutter/foundation.dart';

/// The line written in onboarding, until it is an entry.
///
/// Saving entries starts with the free trial, which the App Store asks to
/// confirm after onboarding. Until then the line waits here (in the
/// encrypted settings), always as it was last typed: it is saved by itself
/// once saving is possible, and is in the Write sheet meanwhile, also after
/// a cancelled trial or a restart.
///
/// The log, the Write sheet and the page behind them can all save it, but
/// it must become one entry: whoever is going to save it takes it
/// ([claim]), and until that was tried ([release]) nobody else does.
abstract final class FirstLine {
  static const String key = 'firstLine';

  static final ValueNotifier<bool> _claimed = ValueNotifier(false);
  static bool _failed = false;

  /// Told when the line was taken, and when saving it was tried.
  static Listenable get changes => _claimed;

  static bool get claimed => _claimed.value;

  /// The line still waiting, or null: also while it is being saved.
  static String? get waiting =>
      claimed ? null : Database.getSetting<String>(key);

  /// The line to save without being asked: not again after that failed,
  /// then the user does it from the Write sheet.
  static String? get due => _failed ? null : waiting;

  /// Keeps [text] waiting, or nothing when it is empty.
  static Future<void> keep(String text) async {
    final line = text.trim();
    if (line == (Database.getSetting<String>(key) ?? '')) return;
    await Database.setSetting(key, line.isEmpty ? null : line);
  }

  static void claim() => _claimed.value = true;

  /// Saving was [tried], or not possible yet. If the line was not stored,
  /// it waits again.
  static void release({bool tried = false}) {
    _failed = tried && Database.getSetting<String>(key) != null;
    _claimed.value = false;
  }

  /// [content] was stored as an entry: if it is the line, it is done.
  static Future<void> stored(String content) async {
    if (content.trim() == Database.getSetting<String>(key)) {
      await Database.setSetting(key, null);
    }
  }
}
