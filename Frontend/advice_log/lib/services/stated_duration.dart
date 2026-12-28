import 'package:advice_log/services/text_utils.dart';

/// The unit a stated duration was given in.
enum DurationUnit { day, week, month }

/// How long the user says a complaint has been going on: "a week or two",
/// "1 to 2 weeks", "sinds een week", "al twee weken", "for 3 days now".
/// [from] and [to] count [unit]s; they are equal when one number was said.
class StatedDuration {
  const StatedDuration(this.from, this.to, this.unit);

  final int from;
  final int to;
  final DurationUnit unit;

  /// The shortest it can be, in days.
  int get minDays => from * _daysIn(unit);

  static int _daysIn(DurationUnit u) => switch (u) {
    DurationUnit.day => 1,
    DurationUnit.week => 7,
    DurationUnit.month => 30,
  };

  /// The day it started at the latest: [at] minus [minDays].
  DateTime startBefore(DateTime at) {
    final day = DateTime(at.year, at.month, at.day);
    return day.subtract(Duration(days: minDays));
  }

  /// "1 to 2 weeks", "3 days", in the user's language, from the
  /// `questions.duration.stated_*` keys.
  String label(String Function(String key, {Map<String, String>? args}) t) {
    final u = unit.name;
    if (from == to) {
      return from == 1
          ? t('questions.duration.stated_one_$u')
          : t('questions.duration.stated_$u', args: {'n': '$from'});
    }
    return t(
      'questions.duration.stated_range_$u',
      args: {'from': '$from', 'to': '$to'},
    );
  }

  @override
  bool operator ==(Object other) =>
      other is StatedDuration &&
      other.from == from &&
      other.to == to &&
      other.unit == unit;

  @override
  int get hashCode => Object.hash(from, to, unit);

  @override
  String toString() => '$from-$to ${unit.name}';

  static const Map<String, int> _numbers = {
    'a': 1,
    'an': 1,
    'one': 1,
    'een': 1,
    'n': 1,
    'two': 2,
    'twee': 2,
    'couple of': 2,
    'paar': 2,
    'three': 3,
    'drie': 3,
    'few': 3,
    'four': 4,
    'vier': 4,
    'five': 5,
    'vijf': 5,
    'six': 6,
    'zes': 6,
  };

  static const String _n =
      r'(\d{1,2}|a|an|one|een|two|twee|three|drie|four|vier|five|vijf|six|'
      r'zes|couple of|paar|few)';
  static const String _unit =
      r'(days?|dagen|dag|weeks?|weken|week|months?|maanden|maand)';

  /// "1 to 2 weeks", "a week or two", "een week of twee", "1 à 2 weken".
  static final RegExp _range = RegExp(
    '\\b$_n\\s*(?:-|to|tot|a|à|or|of)\\s*$_n\\s+$_unit\\b|'
    '\\b$_n\\s+$_unit\\s+(?:or|of)\\s+$_n\\b',
  );

  /// "3 days", "two weeks", "een week", "a couple of weeks".
  static final RegExp _single = RegExp('\\b$_n\\s+$_unit\\b');

  /// Words that say it has been going on that long (not "in two weeks").
  static final RegExp _cue = RegExp(
    r'\b(for|since|sinds|al|started|start|began|begon|begonnen|ago|'
    r'geleden|now|nu|past|last|afgelopen|laatste|on and off|going on|'
    r'lasted|aan de gang|bezig)\b',
  );

  static final RegExp _future = RegExp(
    r'\b(in|over|binnen|within|next|volgende|komende|every|elke|iedere|'
    r'per|om de)\s*$',
  );

  /// The duration [text] states, or null.
  static StatedDuration? inText(String text) {
    final t = TextUtils.normalize(text.replaceAll("'", ' '));
    for (final sentence in t.split(RegExp(r'[.!?\n]'))) {
      if (!_cue.hasMatch(sentence)) continue;
      final range = _range.firstMatch(sentence);
      if (range != null && !_futureBefore(sentence, range.start)) {
        final g = [for (var i = 1; i <= 6; i++) range.group(i)];
        // "1 to 2 weeks" (groups 1–3) or "a week or two" (groups 4–6).
        final (a, b, u) = g[0] != null
            ? (g[0]!, g[1]!, g[2]!)
            : (g[3]!, g[5]!, g[4]!);
        final from = _count(a);
        final to = _count(b);
        if (from != null && to != null && to >= from) {
          return StatedDuration(from, to, _unitOf(u));
        }
      }
      for (final m in _single.allMatches(sentence)) {
        if (_futureBefore(sentence, m.start)) continue;
        final n = _count(m.group(1)!);
        if (n == null || n == 0) continue;
        return StatedDuration(n, n, _unitOf(m.group(2)!));
      }
    }
    return null;
  }

  static bool _futureBefore(String sentence, int at) =>
      _future.hasMatch(sentence.substring(0, at));

  static int? _count(String s) => int.tryParse(s) ?? _numbers[s];

  static DurationUnit _unitOf(String u) => u.startsWith('d')
      ? DurationUnit.day
      : u.startsWith('w')
      ? DurationUnit.week
      : DurationUnit.month;
}
