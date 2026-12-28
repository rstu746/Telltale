import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/translator.dart';

/// How a reading compares with the one before it of the same kind.
enum ReadingChange { lower, same, higher }

/// One reading as one line of a reply or receipt, with the context the
/// words gave it and the reading of the same kind before it.
class ReadingLine {
  const ReadingLine(this.reading, {this.previous});

  final Reading reading;

  /// The last reading of the same kind before this one (in an earlier
  /// entry, or earlier in the same message); null for the first.
  final Reading? previous;

  /// Lower, the same or higher than [previous], rounded the way both are
  /// shown. For blood pressure both numbers have to agree ("138/86" after
  /// "142/90" is lower); when they go different ways, or there is nothing
  /// before it, null.
  ReadingChange? get change {
    final before = previous;
    if (before == null) return null;
    final kind = reading.kind;
    int compare(double a, double b) =>
        Readings.rounded(kind, a).compareTo(Readings.rounded(kind, b));
    final upper = compare(reading.value, before.value);
    final lower = reading.lower != null && before.lower != null
        ? compare(reading.lower!, before.lower!)
        : 0;
    if (upper == 0 && lower == 0) return ReadingChange.same;
    if (upper <= 0 && lower <= 0) return ReadingChange.lower;
    if (upper >= 0 && lower >= 0) return ReadingChange.higher;
    return null;
  }

  /// The translation keys of the context, in a fixed order: the part of
  /// the day, fasting or after eating, then sitting, standing or lying.
  List<String> get contextKeys => [
    if (reading.time case final t?) 'readings2.time_${t.name}',
    if (reading.fasting) 'readings2.fasting',
    if (reading.afterMeal) 'readings2.after_meal',
    if (reading.position case final p?) 'readings2.position_${p.name}',
    if (reading.arm case final a?) 'readings2.arm_$a',
  ];
}

/// Builds the reading lines of a reply, a receipt or an entry: every
/// reading its own line, with when and how it was measured as the user
/// wrote it, and whether it is lower or higher than the last one. It
/// describes; it never says whether a number is good or bad.
class ReadingLines {
  ReadingLines({Translate? translate}) : _t = translate ?? defaultTranslate;

  final Translate _t;

  /// The lines for [readings] (in the order written), each compared with
  /// the reading of its kind before it: the latest of [earlier] (the
  /// user's readings in other entries) or one earlier in [readings].
  static List<ReadingLine> of(
    Iterable<Reading> readings, {
    Iterable<Reading> earlier = const [],
  }) {
    final last = <ReadingKind, Reading>{};
    final sorted = [...earlier]
      ..sort((a, b) => (a.at ?? DateTime(0)).compareTo(b.at ?? DateTime(0)));
    for (final r in sorted) {
      last[r.kind] = r;
    }
    final out = <ReadingLine>[];
    for (final r in readings) {
      out.add(ReadingLine(r, previous: last[r.kind]));
      last[r.kind] = r;
    }
    return out;
  }

  /// "blood pressure 138/86 (morning, sitting). Lower than your last."
  String line(ReadingLine l, {String languageCode = 'en'}) {
    final r = l.reading;
    final item = _t(
      'readings.noted_${r.kind.name}',
      args: {'value': Readings.number(r, languageCode: languageCode)},
    );
    final context = [for (final k in l.contextKeys) _t(k)];
    final change = l.change;
    return [
      context.isEmpty ? item : '$item (${context.join(', ')})',
      if (change != null) _t('readings2.change_${change.name}'),
    ].join(change == null ? '' : '. ');
  }

  /// "Noted: glucose 7.8 mmol/L (morning, fasting)" for one reading; for
  /// more, "Noted:" with every reading on its own line. Null without any.
  String? note(List<ReadingLine> lines, {String languageCode = 'en'}) {
    if (lines.isEmpty) return null;
    if (lines.length == 1) {
      return _t(
        'readings2.noted_one',
        args: {'line': line(lines.single, languageCode: languageCode)},
      );
    }
    return [
      _t('readings2.noted_many'),
      for (final l in lines) '• ${line(l, languageCode: languageCode)}',
    ].join('\n');
  }
}
