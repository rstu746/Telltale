import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/text_utils.dart';

/// The user's own words, taught on the receipt ("Remember this"): when
/// they write "my cramps", they mean Period cramps, not Stomach upset.
/// Applied to every later entry before it is counted, so the journal,
/// Patterns and reports read their words the way they do.
class UserWords {
  static const String settingKey = 'userWords';

  /// Phrase (normalized) to "domainId|tag|keyItReplaces".
  static Map<String, String> get all {
    final raw = Database.getSetting<Map>(settingKey);
    return raw == null
        ? const {}
        : {for (final e in raw.entries) '${e.key}': '${e.value}'};
  }

  /// Remembers that [phrase] means [meant], instead of the complaint
  /// [instead] the app made of it (if any).
  static Future<void> remember(
    String phrase,
    Topic meant, {
    Topic? instead,
  }) async {
    final key = TextUtils.normalize(phrase);
    if (key.isEmpty) return;
    await Database.setSetting(settingKey, {
      ...all,
      key:
          '${meant.domain.id}|${meant.tag}|'
          '${instead == null ? '' : ComplaintCounts.keyOf(instead)}',
    });
  }

  /// Forgets [phrase].
  static Future<void> forget(String phrase) async {
    final words = {...all}..remove(TextUtils.normalize(phrase));
    await Database.setSetting(settingKey, words);
  }

  /// [topics] with what the user taught for the phrases in [text]: the
  /// complaint they replace is swapped for theirs, in the same place;
  /// otherwise theirs is added.
  static List<Topic> apply(
    List<Topic> topics,
    String text, {
    Map<String, String>? words,
  }) {
    final taught = words ?? all;
    if (taught.isEmpty || topics.isEmpty) return topics;
    final said = TextUtils.normalize(text);
    final out = [...topics];
    for (final e in taught.entries) {
      if (e.key.isEmpty ||
          !RegExp('\\b${RegExp.escape(e.key)}\\b').hasMatch(said)) {
        continue;
      }
      final parts = e.value.split('|');
      if (parts.length < 2) continue;
      final domain = HealthDomain.values
          .where((d) => d.id == parts[0])
          .firstOrNull;
      if (domain == null) continue;
      final meant = Topic(domain, parts[1]);
      final replaces = parts.length > 2 ? parts[2] : '';
      final at = replaces.isEmpty
          ? -1
          : out.indexWhere((t) => ComplaintCounts.keyOf(t) == replaces);
      if (at >= 0) {
        out[at] = meant;
      } else {
        out.add(meant);
      }
    }
    // One name per complaint.
    final seen = <Topic>{};
    return [
      for (final t in out)
        if (seen.add(t)) t,
    ];
  }
}
