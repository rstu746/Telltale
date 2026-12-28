import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/classification.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/local_classifier.dart';
import 'package:advice_log/services/text_utils.dart';

/// A period is an item, not a complaint: "period started", "ongesteld" and
/// "day 2 of my period" set a period day. Period cramps are their own
/// complaint, never "Stomach upset". No fertility or ovulation guesses.
abstract final class Period {
  /// The English tags; [TagLabels] gives the Dutch ones.
  static const String crampsTag = 'Period cramps';
  static const String dayTag = 'Period';

  static final RegExp _word = RegExp(
    r'\b(period|periods|menstrua\w*|menses|time of the month|ongesteld\w*|'
    r'menstruatie|menstrueer\w*)\b',
  );

  /// Words before the period word that say it is not on now: "no period",
  /// "waiting for my period", "before my period", "nog niet ongesteld".
  static final RegExp _notBefore = RegExp(
    r'\b(no|not on( my)?|not|without|missed( my)?|waiting for( my)?|every|each|'
    r'elke|iedere|'
    r'before( my)?|until( my)?|expecting( my)?|after( my)?|between( my)?|'
    r'next|nog niet|niet|geen|bijna|voor( mijn)?|na( mijn)?|tot( mijn)?|'
    r'wachten op( mijn)?|volgende)\W*$',
  );

  /// Words after it that say the same: "period is late", "ongesteld over 2
  /// dagen", "period due tomorrow", "period ended".
  static final RegExp _notAfter = RegExp(
    r'^\W*(is |was |should be |will be |moet |zou )?(late|due|overdue|'
    r'coming|soon|tomorrow|next week|in \d+ days?|over \d+ dagen|over een|'
    r'binnenkort|morgen|volgende week|te laat|ended|finished|stopped|'
    r'is over|voorbij|afgelopen|gestopt|app|tracker|pain free)\b',
  );

  /// "day 2 of my period", "period day 3", "dag 2 van mijn menstruatie".
  static final RegExp _dayNumber = RegExp(
    r'\bday (\d{1,2}) of (my |the )?(period|menstruation|menses)\b|'
    r'\b(period|menstruation) day (\d{1,2})\b|'
    r'\bdag (\d{1,2}) van (mijn |de )?(menstruatie|ongesteldheid)\b|'
    r'\b(\d{1,2})e dag (van )?(mijn |de )?(menstruatie|ongesteld\w*)\b',
  );

  /// Pain from a period, not a period mentioned next to another pain.
  static final RegExp _cramps = RegExp(
    r'\b(period pains?|period cramps?|cramps? from (my|the) period|'
    r'menstrual (pain|cramps?)|menstruatiepijn|menstruatiekramp\w*|'
    r'(period|ongesteld\w*|menstruatie)\W+(\w+\W+){0,4}(pain|cramps?|crampy|'
    r'pijn|buikpijn|buikkramp\w*|kramp\w*)|(pain|cramps?|pijn|buikpijn|'
    r'buikkramp\w*|kramp\w*)\W+(\w+\W+){0,4}(period|ongesteld\w*|'
    r'menstruatie))\b',
  );

  static final RegExp _noCramps = RegExp(
    r'\b(no|not much|without|hardly any|barely any) (period )?(cramps?|pain)\b|'
    r'\bgeen (buik)?(kramp\w*|pijn)\b',
  );

  static String _norm(String text) => TextUtils.normalize(text);

  /// Whether [text] says a period is on that day.
  static bool mentionsDay(String text) {
    final t = _norm(text);
    for (final m in _word.allMatches(t)) {
      final before = t.substring(m.start < 30 ? 0 : m.start - 30, m.start);
      final after = t.substring(
        m.end,
        m.end + 30 > t.length ? t.length : m.end + 30,
      );
      if (_notBefore.hasMatch(before) || _notAfter.hasMatch(after)) continue;
      return true;
    }
    return false;
  }

  /// "day 2 of my period": 2. Null when no day number is given.
  static int? dayNumber(String text) {
    final m = _dayNumber.firstMatch(_norm(text));
    if (m == null) return null;
    for (final g in [1, 5, 6, 10]) {
      final n = int.tryParse(m.group(g) ?? '');
      if (n != null && n >= 1 && n <= 10) return n;
    }
    return null;
  }

  /// Whether [text] names period cramps or period pain.
  static bool mentionsCramps(String text) {
    final t = _norm(text);
    return _cramps.hasMatch(t) && !_noCramps.hasMatch(t) && mentionsDay(t);
  }

  static final RegExp _crampsLabel = RegExp(
    r'period cramp|menstruatiekramp',
    caseSensitive: false,
  );
  static final RegExp _dayLabel = RegExp(
    r'^(period|menstruatie)$',
    caseSensitive: false,
  );

  /// Whether [tag] is the period-cramps complaint (in either language).
  static bool isCrampsTag(String tag) => _crampsLabel.hasMatch(tag);

  /// Whether [tag] is the period item.
  static bool isDayTag(String tag) => _dayLabel.hasMatch(tag.trim());

  /// Stomach labels that period cramps get mistaken for.
  static const Set<String> _tummy = {
    'Stomach upset',
    'Stomach ache',
    'Abdominal pain',
    'Cramps',
    'Stomach cramps',
    'Maag- of darmklachten',
    'Buikpijn',
    'Buikkrampen',
    'Krampen',
  };

  static bool _isTummy(Topic t) {
    if (t.domain == HealthDomain.digestive) return _tummy.contains(t.tag);
    if (t.domain == HealthDomain.pain) {
      final parts = LocalClassifier.bodyPartsIn(t.tag);
      return parts.isEmpty ||
          parts.every(
            (p) =>
                p.contains('stomach') ||
                p.contains('belly') ||
                p.contains('abdom'),
          );
    }
    return t.domain == HealthDomain.general;
  }

  /// [c] with period cramps as their own complaint instead of a stomach
  /// one, and a period-only entry tagged as the period item. [label] gives
  /// a tag in the entry's language.
  static Classification retag(
    Classification c,
    String text,
    String Function(String) label,
  ) {
    if (mentionsCramps(text)) {
      final cramps = Topic(HealthDomain.pain, label(crampsTag));
      final mainTopic = Topic(c.domain, c.tag);
      final others = [
        for (final o in c.others)
          if (!_isTummy(o) && !isCrampsTag(o.tag)) o,
      ];
      if (_isTummy(mainTopic) || isCrampsTag(c.tag)) {
        return Classification(
          domain: HealthDomain.pain,
          tag: cramps.tag,
          severity: c.severity,
          symptoms: c.symptoms,
          title: c.title,
          others: Classification.cleanOthers(
            HealthDomain.pain,
            others,
            mainTag: cramps.tag,
          ),
        );
      }
      return Classification(
        domain: c.domain,
        tag: c.tag,
        severity: c.severity,
        symptoms: c.symptoms,
        title: c.title,
        others: Classification.cleanOthers(c.domain, [
          cramps,
          ...others,
        ], mainTag: c.tag),
      );
    }
    // Only a plain note becomes a period day: a question about the app or
    // any other tag the classifier chose stays as it is.
    final plain = c.tag == 'General note' || c.tag == label('General note');
    if (c.domain == HealthDomain.general &&
        plain &&
        !text.contains('?') &&
        mentionsDay(text)) {
      return Classification(
        domain: HealthDomain.general,
        tag: label(dayTag),
        severity: c.severity,
        symptoms: c.symptoms,
        title: c.title,
        others: c.others,
      );
    }
    return c;
  }
}

/// The period days and cycle starts in a set of entries: one place, so the
/// headache report, Today and the pattern finder agree.
class PeriodDays {
  PeriodDays._(this.days, this.starts);

  /// Days with a period, start of day.
  final Set<DateTime> days;

  /// The first day of each period, oldest first: a period day more than
  /// [newCycleGap] days after the last one.
  final List<DateTime> starts;

  static const int newCycleGap = 10;

  static PeriodDays of(
    Iterable<Chat> entries, {
    required String Function(Chat) textOf,
  }) {
    final days = <DateTime>{};
    for (final c in entries) {
      final text = textOf(c);
      final tagged = c.topics.any(
        (t) => Period.isCrampsTag(t.tag) || Period.isDayTag(t.tag),
      );
      if (!tagged && !Period.mentionsDay(text)) continue;
      final day = Days.start(c.createdAt);
      days.add(day);
      // "Day 3 of my period": the two days before were period days too.
      final n = Period.dayNumber(text);
      if (n != null) {
        for (var i = 1; i < n; i++) {
          days.add(Days.add(day, -i));
        }
      }
    }
    return PeriodDays._(days, startsOf(days));
  }

  static List<DateTime> startsOf(Set<DateTime> days) {
    final sorted = days.toList()..sort();
    return [
      for (var i = 0; i < sorted.length; i++)
        if (i == 0 || Days.between(sorted[i - 1], sorted[i]) > newCycleGap)
          sorted[i],
    ];
  }
}
