import 'package:advice_log/services/text_utils.dart';

/// Energy, mood and sleep as the user rates them: levels from 0 to 10,
/// where 10 is best. They are not severities: "energie 1/10" is a very bad
/// day, stored as energy 1, never a complaint rated 1 out of 10.
///
/// Every screen shows a level as "x/10".
class Levels {
  Levels._();

  static const int max = 10;

  /// At or below this a level counts as low: what 1 and 2 were on the old
  /// five-step check-in (stored as 2 and 4 since).
  static const int lowAtMost = 4;

  /// A check-in from before levels went to 0–10: 1–5, now doubled (1 → 2,
  /// 5 → 10), so a stored "5, very good" is still the top.
  static int fromFiveStep(int v) => (v * 2).clamp(0, max);

  /// The face (1–5) the five-step picker shows for a level.
  static int step(int level) => ((level + 1) ~/ 2).clamp(1, 5);

  /// The average of the levels given, or null when none was.
  static double? average(Iterable<int?> values) {
    final given = [for (final v in values) ?v];
    return given.isEmpty ? null : given.reduce((a, b) => a + b) / given.length;
  }

  /// Whether [level] counts as low; null when it was not given.
  static bool? isLow(int? level) => level == null ? null : level <= lowAtMost;

  static const String _number = r'(10|[0-9])';
  static const String _of10 = r'\s*(?:/|out of|op de|op|uit|van de|van)\s*10';

  /// "energy 3/10", "energie: 1/10", "mood was a 6 out of 10", "slaap 4/10",
  /// "stemming een 5". [_word] is the level; the number must be on a scale
  /// of 10 ("/10"), or follow the word directly without a unit after it,
  /// so "slept 6 hours" and "energie voor 2 dagen" are not levels.
  static final RegExp _rated = RegExp(
    r'\b(energy|energie|energieniveau|mood|stemming|humeur|'
    r'sleep|slaap|slept|geslapen|nachtrust)\b'
    r'(?:\s*(?::|=|-|level|niveau|was|is|at|op|about|around|ongeveer|maybe|'
    r"like|zo'? ?n|een|a|an)){0,3}\s*"
    '$_number'
    r'(?:(\s*(?:/|out of|op de|op|uit|van de|van)\s*10\b)'
    r'|(?!\s*(?:[.,:]\d|x\b|h\b|u\b|uur|hours?|hrs?|min|minutes|keer|times|'
    r'dagen|days|weeks|weken|am|pm|kg|km|k\b|mg|ml|%|procent|percent|'
    r'/\s*[1-9]\b|-\s*\d|tot\b|to\b|of\b|or\b)))',
  );

  /// The levels in [text], or null for each one not named.
  static ({int? energy, int? mood, int? sleep}) read(String text) {
    final n = TextUtils.normalize(text);
    int? energy, mood, sleep;
    for (final m in _rated.allMatches(n)) {
      final word = m.group(1)!;
      final v = int.parse(m.group(2)!).clamp(0, max);
      final of10 = m.group(3) != null;
      if (word.startsWith('energ')) {
        energy = v;
      } else if (const {'mood', 'stemming', 'humeur'}.contains(word)) {
        mood = v;
      } else if (of10) {
        // Sleep only with "/10": "slept 7" is hours.
        sleep = v;
      }
    }
    return (energy: energy, mood: mood, sleep: sleep);
  }

  /// [text] without its level ratings, so "energie 1/10" is not read as a
  /// complaint rated 1 out of 10. Already normalised text stays normalised.
  static String strip(String text) =>
      text.replaceAllMapped(_strippable, (m) => ' ' * m.group(0)!.length);

  static final RegExp _strippable = RegExp(
    r'\b(energy|energie|energy level|energieniveau|mood|stemming|humeur|'
    r'sleep|slaap|slept|geslapen|nachtrust)\b'
    r'(?:\s*(?::|=|-|was|is|at|op|about|around|ongeveer|maybe|like|'
    r"zo'? ?n|een|a|an|of)){0,3}\s*"
    '$_number$_of10'
    r'\b',
    caseSensitive: false,
  );
}
