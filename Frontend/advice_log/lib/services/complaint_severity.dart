import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_finder.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:advice_log/services/levels.dart';
import 'package:advice_log/services/local_classifier.dart';
import 'package:advice_log/services/text_utils.dart';

/// How bad each complaint was, on the user's own 0–10 scale.
///
/// An entry used to have one severity, on a 1–5 scale, shared by all its
/// complaints: "ankle 6/10, Achilles fine" showed the Achilles at 3/5 too,
/// and a rating moved onto an earlier entry showed under the wrong day.
/// Now every rating belongs to the complaint it was written about:
///
/// - a number ("6/10", "6 van de 10", "about a 6", a bare "6" as a reply)
///   goes to the complaints named in the same clause; a clause that names
///   none ("about 6/10") goes to the complaint named just before it, but
///   not to a bad night in the same sentence as a complaint without a
///   number: "headache again, slept badly, about 6/10" rates the headache;
/// - vague numbers count: "een 5 ofzo", "maybe a 6", "a 7 or so", and a
///   number right after the complaint, "rug 5", "headache 7";
/// - words ("unbearable", "heel erg") count the same way, only where no
///   number was given for that complaint;
/// - energy, mood and sleep ratings ("energie 1/10") are levels, not
///   severities ([Levels]), and never rate a complaint;
/// - the entry's stored severity is used only when the user wrote no
///   rating, and only for the entry's main complaint.
///
/// Every screen shows these as "x/10" and averages them as "x/10".
///
/// A number from words ("slightly dizzy") is the app's estimate, not a
/// rating the user gave. No screen, report or export shows it: they ask for
/// `givenOnly`, typed and tapped numbers. The entry's stored severity can be
/// either, so it doesn't count as given.
class ComplaintSeverity {
  ComplaintSeverity._();

  static final LocalClassifier _classifier = LocalClassifier();

  static final RegExp _rated = RegExp(
    r'\b(10|[0-9])\s*(?:/|out of|op de|op|van de|van)\s*10\b',
  );

  /// "4/5", "3 uit 5": a rating on a five-point scale, counted double.
  static final RegExp _ratedOf5 = RegExp(
    r'\b([0-5])\s*(?:/|out of|op de|op|uit|van de|van)\s*5\b(?!\s*(?:mg|ml|km|k\b))',
  );

  /// "about a 6", "zo'n 7", "een 5 denk ik": a number on its own scale.
  static final RegExp _about = RegExp(
    r"\b(?:about|around|roughly|maybe|ongeveer|zo'? ?n|rond de)\s+(?:a |een )?"
    r'(10|[1-9])\b(?!\s*(?:[.,]\d|mile|miles|mi\b|km|k\b|uur|hours?|hrs?|min|'
    r'minutes|kilo|kg|times|keer|days|dagen|weeks|weken|am|pm|o clock|'
    r"years?|jaar|or|of|to|tot|-|this|in\b|at\b|'s|vanochtend|vanmorgen|"
    r'vanavond|tonight|morning|ochtend|pills?|tablets?|cups?|glasses|glazen))',
  );

  /// "een 5 ofzo", "a 6 or so", "7 denk ik": a number with a word that
  /// makes it a guess at a rating.
  static final RegExp _orSo = RegExp(
    r'\b(?:(?:een|a)\s+)?(10|[1-9])\s+(?:ofzo|or so|denk ik|i think|i d say|'
    r'of zo|i guess|misschien|maybe)\b',
  );

  /// "rug 5", "headache 7", "knie: 6": a number right after the complaint,
  /// with nothing after it in the clause. [_notRating] words before the
  /// number make it something else ("since 5", "om 7").
  static final RegExp _after = RegExp(
    r"\b([\p{L}']{3,})\s+(10|[1-9])\s*$",
    unicode: true,
  );

  static const Set<String> _notRating = {
    'since',
    'sinds',
    'at',
    'om',
    'for',
    'voor',
    'over',
    'around',
    'until',
    'tot',
    'day',
    'dag',
    'days',
    'dagen',
    'week',
    'weken',
    'weeks',
    'nr',
    'number',
    'nummer',
    'page',
    'room',
    'kamer',
    'bed',
    'step',
    'stap',
    'level',
    'size',
    'maat',
    'stage',
    'fase',
    'type',
    'grade',
    'graad',
    'hoofdstuk',
    'chapter',
    'times',
    'keer',
    'x',
    'took',
    'nam',
    'had',
    'ate',
    'drank',
    'dronk',
    'walked',
    'liep',
    'ran',
    'rende',
    'slept',
    'sliep',
    'geslapen',
    'mile',
    'miles',
    'km',
    'kilometer',
    'uur',
    'hours',
    'minutes',
    'minuten',
    'pills',
    'tablets',
    'cups',
    'glasses',
    'glazen',
    'koppen',
    'kopjes',
    'stuks',
    'van',
    'of',
    'op',
    'to',
    'naar',
    'and',
    'en',
    'or',
    'met',
    'with',
    'about',
    'ongeveer',
    'maybe',
    'misschien',
    'zo',
    'like',
    'year',
    'years',
    'jaar',
    'age',
    'aged',
    'leeftijd',
    'blz',
    'p',
    'pagina',
    'line',
    'regel',
    'month',
    'maand',
    'maanden',
    'months',
    'paracetamol',
    'ibuprofen',
    'mg',
    'ml',
  };

  /// A reply that is only a number ("6", "about 7", "een 6 denk ik").
  static final RegExp _bare = RegExp(
    r"^(?:(?:about|around|maybe|roughly|like|ongeveer|zo'? ?n|rond de|een|ja|"
    r"yes|yeah|um|uh|eh|nou)\s)*(?:a\s)?(10|[1-9])(?:\s(?:i think|i'? ?d say|"
    r'denk ik|or so|ofzo|maybe|misschien))?$',
  );

  static final RegExp _sentenceEnd = RegExp(r'[.!?\n]');

  static bool _isSleep(String key) =>
      const {'sleep', 'fatigue'}.contains(key.split('|').last);

  /// The user's own rating (0–10) per complaint key of [c], from [text]
  /// (the user's own messages, split by [ComplaintTimeline.messageBreak]).
  /// [complaints] are the entry's complaints, the main one first; a
  /// complaint without a rating is left out. With [givenOnly], only
  /// numbers the user typed or tapped.
  static Map<String, int> ofEntry(
    Chat c,
    String text,
    List<({String key, Topic topic})> complaints, {
    bool givenOnly = false,
  }) {
    if (complaints.isEmpty) return const {};
    final numbers = <String, int>{};
    final words = <String, int>{};
    void note(Map<String, int> to, String key, int v) {
      if ((to[key] ?? -1) < v) to[key] = v;
    }

    // Each clause of each message, in order.
    final clauses = <String>[];
    final bare = <bool>[];
    // The sentence each clause is in.
    final sentence = <int>[];
    var sentences = 0;
    for (final message in text.split(ComplaintTimeline.messageBreak)) {
      final m = message.trim();
      if (m.isEmpty) continue;
      final n = TextUtils.normalize(m);
      sentences++;
      if (_bare.hasMatch(n)) {
        clauses.add(m);
        sentence.add(sentences);
        bare.add(true);
        continue;
      }
      var end = 0;
      for (final (a, b) in ComplaintFinder.clauses(m)) {
        if (_sentenceEnd.hasMatch(m.substring(end, a))) sentences++;
        end = b;
        clauses.add(m.substring(a, b));
        sentence.add(sentences);
        bare.add(false);
      }
    }

    // The complaints named in clause [i], or else in the last clause
    // before it that named one (none before: the main complaint).
    List<String> about(int i) {
      for (var j = i; j >= 0; j--) {
        final named = [
          for (final k in complaints)
            if (ComplaintCounts.isAbout(clauses[j], k.topic)) k.key,
        ];
        if (named.isEmpty) continue;
        // "Headache again, slept badly, about 6/10": the number is for the
        // headache, unless that has one already.
        if (j < i && named.every(_isSleep)) {
          for (var h = j - 1; h >= 0 && sentence[h] == sentence[i]; h--) {
            final hurts = [
              for (final k in complaints)
                if (!_isSleep(k.key) &&
                    ComplaintCounts.isAbout(clauses[h], k.topic))
                  k.key,
            ];
            if (hurts.isEmpty) continue;
            if (hurts.any(numbers.containsKey)) break;
            return hurts.toSet().toList();
          }
        }
        return named.toSet().toList();
      }
      return [complaints.first.key];
    }

    for (var i = 0; i < clauses.length; i++) {
      final n = TextUtils.normalize(
        Levels.strip(TextUtils.normalize(clauses[i])),
      );
      int? value;
      if (bare[i]) {
        value = int.tryParse(_bare.firstMatch(n)?.group(1) ?? '');
      } else {
        for (final m in _rated.allMatches(n)) {
          final v = int.parse(m.group(1)!);
          if (value == null || v > value) value = v;
        }
        for (final m in _ratedOf5.allMatches(n)) {
          final v = int.parse(m.group(1)!) * 2;
          if (value == null || v > value) value = v;
        }
        value ??= int.tryParse(_about.firstMatch(n)?.group(1) ?? '');
        value ??= int.tryParse(_orSo.firstMatch(n)?.group(1) ?? '');
        if (value == null) {
          final m = _after.firstMatch(n);
          if (m != null &&
              !_notRating.contains(m.group(1)) &&
              complaints.any(
                (k) => ComplaintCounts.isAbout(clauses[i], k.topic),
              )) {
            value = int.parse(m.group(2)!);
          }
        }
      }
      if (value != null) {
        for (final k in about(i)) {
          note(numbers, k, value);
        }
        continue;
      }
      if (givenOnly) continue;
      final worded = _classifier.estimateSeverity(
        n.replaceAll(RegExp(r'\d'), ' '),
      );
      if (worded != null) {
        for (final k in about(i)) {
          note(words, k, worded);
        }
      }
    }
    final out = <String, int>{...numbers};
    for (final e in words.entries) {
      out.putIfAbsent(e.key, () => e.value);
    }
    // Nothing written: the stored severity was judged for the entry's
    // main complaint, so it goes there only.
    if (!givenOnly && out.isEmpty && c.severity != null) {
      out[complaints.first.key] = c.severity!.clamp(0, 10);
    }
    // A rating the user set on the receipt wins over the words.
    for (final k in complaints) {
      final set = c.ratings[ComplaintCounts.keyOf(k.topic)];
      if (set != null) out[k.key] = set.clamp(0, 10);
    }
    return out;
  }

  /// [ofEntry] for an entry, with its complaints as Insights counts them.
  static Map<String, int> of(
    Chat c,
    String text, {
    required String Function(Topic) label,
    bool alarmed = false,
    bool givenOnly = false,
  }) => ofEntry(c, text, givenOnly: givenOnly, [
    for (final k in ComplaintCounts.entryKeys(
      c,
      label: label,
      text: text,
      alarmed: alarmed,
    ))
      (key: k.key, topic: k.topic),
  ]);

  /// [of] with each complaint's topic, in the entry's order: "Ankle
  /// injury 6/10, Achilles pain 2/10".
  static List<({String key, Topic topic, int value})> listOf(
    Chat c,
    String text, {
    required String Function(Topic) label,
    bool alarmed = false,
    bool givenOnly = false,
  }) {
    final keys = [
      for (final k in ComplaintCounts.entryKeys(
        c,
        label: label,
        text: text,
        alarmed: alarmed,
      ))
        (key: k.key, topic: k.topic),
    ];
    final values = ofEntry(c, text, keys, givenOnly: givenOnly);
    final seen = <String>{};
    return [
      for (final k in keys)
        if (values[k.key] case final v? when seen.add(k.key))
          (key: k.key, topic: k.topic, value: v),
    ];
  }

  /// The rating the user gave [c]'s main complaint, typed or tapped, for a
  /// place with room for one number; null without one. [text] as in
  /// [ofEntry].
  static int? givenFor(Chat c, String text) {
    final keys = [
      for (final t in c.topics) (key: ComplaintCounts.keyOf(t), topic: t),
    ];
    final main =
        keys.where((k) => ComplaintCounts.isComplaint(k.topic)).firstOrNull ??
        keys.firstOrNull;
    if (main == null) return null;
    return ofEntry(c, text, keys, givenOnly: true)[main.key];
  }
}
