import 'package:advice_log/services/local_format.dart';

/// Tidies what the on-device model wrote from a digest before it is shown:
/// dates as people write them ("21 Nov", "21 nov") instead of the digest's
/// "2026-11-21" or "11-21", numbers in the user's language ("2,7/5" and
/// "3.480 stappen" in Dutch), and the fixed label for the last line in the
/// user's language. The model copies the digest's dates and labels; this
/// keeps that from showing.
class AiOutput {
  /// The last line of a pattern answer starts with this.
  static String nextTimeLabel(String languageCode) => languageCode == 'nl'
      ? 'Let er de volgende keer op:'
      : 'Worth noting next time:';

  /// How the model is asked to write a date, as an example.
  static String dateExample(String languageCode) => languageCode == 'nl'
      ? '"21 nov" or "14 november"'
      : '"21 Nov" or "14 November"';

  static final RegExp _iso = RegExp(r'\b(\d{4})-(\d{2})-(\d{2})\b');

  /// The days in [digest] (written as 2026-11-21), to read the shorter
  /// "11-21" the model sometimes makes of them.
  static Set<DateTime> datesIn(String digest) => {
    for (final m in _iso.allMatches(digest))
      ?_date(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!)),
  };

  static DateTime? _date(int y, int m, int d) {
    if (m < 1 || m > 12 || d < 1 || d > 31) return null;
    final date = DateTime(y, m, d);
    return date.month == m ? date : null;
  }

  /// [text] with its dates and numbers written for [languageCode].
  /// [known]: the days the digest was about ([datesIn]); a bare "11-21"
  /// only becomes a date when it is one of them.
  static String localize(
    String text, {
    required String languageCode,
    Set<DateTime> known = const {},
  }) {
    String short(DateTime d) => LocalFormat.shortDate(d, locale: languageCode);
    var out = text.replaceAllMapped(_iso, (m) {
      final d = _date(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
      return d == null ? m[0]! : short(d);
    });
    if (known.isNotEmpty) {
      // "11-21" (month first, from the digest) or "21-11" (day first).
      out = out.replaceAllMapped(
        RegExp(r'(?<![\d/.,:-])(\d{1,2})-(\d{1,2})(?![\d/:-]|[.,]\d)'),
        (m) {
          final a = int.parse(m[1]!), b = int.parse(m[2]!);
          for (final d in known) {
            if (d.month == a && d.day == b) return short(d);
          }
          for (final d in known) {
            if (d.day == a && d.month == b) return short(d);
          }
          return m[0]!;
        },
      );
    }
    if (languageCode == 'nl') {
      // A decimal point before a score, time or distance: "2.7/5" → "2,7/5".
      out = out.replaceAllMapped(
        RegExp(r'(?<![\d.,])(\d+)\.(\d{1,2})(?=\s*(/\s*\d|km|kg|u\b|uur\b))'),
        (m) => '${m[1]},${m[2]}',
      );
      out = _fixDutchWords(out);
    }
    // Thousands next to steps or calories: "3480 stappen" → "3.480
    // stappen", "9029 steps" → "9,029 steps". Years are left alone.
    out = out.replaceAllMapped(
      RegExp(
        r'(?<![\d.,])(\d{4,6})(?![\d.,])(?=\s*(stappen|steps|kcal|calorie))',
        caseSensitive: false,
      ),
      (m) => LocalFormat.whole(int.parse(m[1]!), locale: languageCode),
    );
    return out;
  }

  /// Words the model makes up in Dutch, in plain Dutch.
  static String _fixDutchWords(String text) => text
      .replaceAllMapped(
        RegExp(r'\b([Dd])e (laagste|hoogste) stapgrens\b'),
        (m) =>
            '${m[1] == 'D' ? 'H' : 'h'}et ${m[2] == 'laagste' ? 'kleinste' : 'grootste'} aantal stappen',
      )
      .replaceAll(RegExp(r'\bstapgrens(en)?\b'), 'aantal stappen');

  static final RegExp _englishNextTime = RegExp(
    r'^(worth noting next time|next time,? note|let er de volgende keer op|'
    r'de volgende keer (noteren|letten op))\s*:?\s*',
    caseSensitive: false,
  );

  /// Lines from the model, with the "next time" line labelled in the
  /// user's language and joined with the line after it when the model
  /// put the label on a line of its own.
  static List<String> withNextTimeLabel(
    List<String> lines,
    String languageCode,
  ) {
    final out = <String>[];
    for (var i = 0; i < lines.length; i++) {
      final m = _englishNextTime.firstMatch(lines[i]);
      if (m == null) {
        out.add(lines[i]);
        continue;
      }
      var rest = lines[i].substring(m.end).trim();
      if (rest.isEmpty && i + 1 < lines.length) rest = lines[++i].trim();
      if (rest.isEmpty) continue;
      out.add('${nextTimeLabel(languageCode)} $rest');
    }
    return out;
  }
}
