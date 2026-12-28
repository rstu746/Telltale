import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_names.dart';
import 'package:advice_log/services/complaint_severity.dart';
import 'package:advice_log/services/insights_calculator.dart';
import 'package:advice_log/services/levels.dart';
import 'package:advice_log/services/local_classifier.dart';
import 'package:advice_log/services/medicine_mentions.dart';
import 'package:advice_log/services/question_router.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:advice_log/services/translator.dart';
import 'package:intl/intl.dart';

/// Answers to questions about the user's own journal ("how many triptan
/// days this month?" → "Triptans: 3 days this month (30 Nov, 4 Dec, 5
/// Dec)."), from the same entries every screen counts
/// ([InsightsCalculator.journalEntries]), with units and dates. Nothing
/// is guessed: what isn't in the journal is said to be not there.
class DataAnswers {
  DataAnswers({
    required this.chats,
    required this.textOf,
    required Translate translate,
    this.locale,
    this.readings = const [],
    this.checkIns = const [],
    this.doses = const [],
    this.medicineNames = const [],
  }) : _t = translate;

  /// Every entry; questions and someone else's entries are left out here.
  final List<Chat> chats;
  final String Function(Chat) textOf;
  final Translate _t;
  final String? locale;

  /// The readings in [chats] (ChatRepository.readingsIn), oldest first.
  final List<Reading> readings;
  final List<CheckIn> checkIns;

  /// Doses ticked off in the medicine list.
  final List<({DateTime at, String name, bool asNeeded})> doses;

  /// The names in the user's medicine list.
  final List<String> medicineNames;

  String t(String key, [Map<String, String>? args]) =>
      _t('questions.$key', args: args);

  late final DateFormat _date = DateFormat('d MMM', locale);

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  bool _within(DateTime at, DataQuery q) =>
      !at.isBefore(q.from) && !at.isAfter(q.to);

  String _period(DataQuery q) {
    if (q.periodKey == 'since') {
      final parts = q.periodArgs['date']!.split('/');
      final from = DateTime(q.from.year, int.parse(parts[1]), q.from.day);
      return t('period.since', {'date': _date.format(from)});
    }
    return t('period.${q.periodKey}', q.periodArgs);
  }

  String _dates(Iterable<DateTime> days) {
    final sorted = days.toList()..sort();
    final shown = sorted.length > 12
        ? sorted.sublist(sorted.length - 12)
        : sorted;
    final list = shown.map(_date.format).join(', ');
    return sorted.length > shown.length ? '…, $list' : list;
  }

  /// The entries every screen counts, without questions and entries about
  /// someone else.
  late final List<Chat> _entries = [
    for (final c in InsightsCalculator.journalEntries(chats))
      if (!ComplaintCounts.isAboutSomeoneElse(c)) c,
  ];

  /// The answer to [q].
  String answer(DataQuery q) => q.ask == DataAsk.trend
      ? _trend(q)
      : switch (q.subject) {
          DataSubject.reading => _reading(q),
          DataSubject.level => _level(q),
          DataSubject.medicine => _medicine(q),
          DataSubject.entries => _entriesAnswer(q),
          DataSubject.complaint => _complaint(q),
        };

  // -------------------------------------------------------------- trends

  /// "Has my knee got better or worse this week?": the numbers for this
  /// period and the equal period before it, side by side. No "better" or
  /// "worse": the user reads the numbers.
  String _trend(DataQuery q) {
    final n = _day(q.to).difference(_day(q.from)).inDays + 1;
    final before = q.copyWith(
      from: q.from.subtract(Duration(days: n)),
      to: q.from.subtract(const Duration(microseconds: 1)),
      periodKey: 'before',
      periodArgs: {'n': '$n'},
    );
    switch (q.subject) {
      case DataSubject.reading || DataSubject.level:
        return '${answer(q.copyWith(ask: DataAsk.average))} '
            '${answer(before.copyWith(ask: DataAsk.average))}';
      case DataSubject.medicine:
        return '${answer(q.copyWith(ask: DataAsk.count))} '
            '${answer(before.copyWith(ask: DataAsk.count))}';
      case DataSubject.complaint || DataSubject.entries:
        return _complaintTrend(q, before, n);
    }
  }

  String _complaintTrend(DataQuery q, DataQuery before, int n) {
    final subject = q.subjectText;
    var about = _about(subject);
    final names =
        subject.isNotEmpty &&
        (QuestionRouter.namesComplaint(subject) ||
            LocalClassifier.bodyPartsIn(subject).isNotEmpty);
    // Nothing named: every complaint ("how does it compare to last
    // month?").
    final all = about.isEmpty && !names;
    if (all) {
      about = [
        for (final c in _entries)
          for (final k in ComplaintCounts.entryKeys(
            c,
            label: (t) => t.tag,
            text: textOf(c),
          ))
            if (ComplaintCounts.isComplaint(k.topic))
              (chat: c, topic: k.topic, key: k.key),
      ];
    }
    final name = all ? t('trend_all') : _nameOf(about, subject);
    String part(DataQuery p) {
      final inPeriod = [
        for (final a in about)
          if (_within(a.chat.createdAt, p)) a,
      ];
      if (inPeriod.isEmpty) return t('trend_none');
      final count = daysAndEntries(
        _t,
        days: {for (final a in inPeriod) _day(a.chat.createdAt)}.length,
        entries: {for (final a in inPeriod) a.chat.id}.length,
      );
      // Different complaints have no severity together.
      if (all && {for (final a in about) a.key}.length > 1) return count;
      // Each entry's rating of these complaints, on the 0-10 scale.
      final ratings = <int>[];
      for (final c in {for (final a in inPeriod) a.chat}) {
        final keys = {
          for (final a in inPeriod)
            if (a.chat == c) a.key,
        };
        final rated = ComplaintSeverity.of(
          c,
          textOf(c),
          label: (t) => t.tag,
          givenOnly: true,
        );
        final values = [
          for (final e in rated.entries)
            if (keys.contains(e.key)) e.value,
        ];
        if (values.isNotEmpty) {
          ratings.add(values.reduce((a, b) => a > b ? a : b));
        }
      }
      if (ratings.isEmpty) return t('trend_unrated', {'count': count});
      final worst = ratings.reduce((a, b) => a > b ? a : b);
      final average = ratings.reduce((a, b) => a + b) / ratings.length;
      return t('trend_rated', {
        'count': count,
        'worst': '$worst/${Levels.max}',
        'average':
            '${NumberFormat('0.#', locale).format(average)}/${Levels.max}',
      });
    }

    return t('trend', {
      'name': name,
      'period': _period(q),
      'now': part(q),
      'n': '$n',
      'before': part(before),
    });
  }

  // ------------------------------------------------------------ readings

  String _readingName(ReadingKind k) => t('reading.${k.name}');

  String _value(Reading r) =>
      '${Readings.number(r, languageCode: locale?.split('_').first ?? 'en')}'
      ' ${t('unit.${r.kind.name}')}';

  String _reading(DataQuery q) {
    final kind = q.reading!;
    final all = [
      for (final r in readings)
        if (r.kind == kind && r.at != null) r,
    ]..sort((a, b) => a.at!.compareTo(b.at!));
    final name = _readingName(kind);
    final inPeriod = [
      for (final r in all)
        if (_within(r.at!, q)) r,
    ];
    if (q.ask == DataAsk.last) {
      if (inPeriod.isEmpty) return t('reading_none', {'name': name});
      final r = inPeriod.last;
      return t('reading_last', {
        'name': name,
        'value': _value(r),
        'date': _date.format(r.at!),
      });
    }
    final period = _period(q);
    if (inPeriod.isEmpty) {
      return t('reading_none_period', {'name': name, 'period': period});
    }
    if (q.ask == DataAsk.highest) {
      final top = inPeriod.reduce(
        (a, b) =>
            b.value > a.value ||
                b.value == a.value && (b.lower ?? 0) > (a.lower ?? 0)
            ? b
            : a,
      );
      return t('reading_highest', {
        'name': name,
        'period': period,
        'value': _value(top),
        'date': _date.format(top.at!),
        'count': pluralOf(_t, 'questions.count_readings', inPeriod.length),
      });
    }
    if (q.ask == DataAsk.count) {
      return t('reading_count', {
        'name': name,
        'count': pluralOf(_t, 'questions.count_readings', inPeriod.length),
        'period': period,
        'dates': _dates({for (final r in inPeriod) _day(r.at!)}),
      });
    }
    double avg(Iterable<double> v) => v.reduce((a, b) => a + b) / v.length;
    final upper = avg(inPeriod.map((r) => r.value));
    final lowers = [for (final r in inPeriod) ?r.lower];
    final average = Reading(
      kind,
      kind == ReadingKind.bloodPressure || kind == ReadingKind.pulse
          ? upper.roundToDouble()
          : (upper * 10).round() / 10,
      lower: lowers.isEmpty ? null : avg(lowers).roundToDouble(),
    );
    return t('reading_average', {
      'name': name,
      'period': period,
      'value': _value(average),
      'count': pluralOf(_t, 'questions.count_readings', inPeriod.length),
    });
  }

  // -------------------------------------------------------------- levels

  String _level(DataQuery q) {
    final which = q.level!;
    int? of(CheckIn c) => switch (which) {
      'energy' => c.energy,
      'mood' => c.mood,
      _ => c.sleep,
    };
    final name = t('level.$which');
    final given = [
      for (final c in checkIns)
        if (of(c) != null && _within(c.timestamp, q)) c,
    ]..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    if (q.ask == DataAsk.last) {
      if (given.isEmpty) return t('level_none', {'name': name});
      final c = given.last;
      return t('level_last', {
        'name': name,
        'value': '${of(c)}/${Levels.max}',
        'date': _date.format(c.timestamp),
      });
    }
    final period = _period(q);
    if (given.isEmpty) {
      return t('level_none_period', {'name': name, 'period': period});
    }
    final average = Levels.average(given.map(of))!;
    return t('level_average', {
      'name': name,
      'period': period,
      'value': '${NumberFormat('0.#', locale).format(average)}/${Levels.max}',
      'days': pluralOf(_t, 'levels.count_days', given.length),
    });
  }

  // ----------------------------------------------------------- medicines

  /// What the question names: classes ("triptans") and medicines
  /// ("ibuprofen", or a name from the medicine list).
  ({String name, bool Function(String) matches})? _medicineAsked(DataQuery q) {
    if (q.medicineClasses.isNotEmpty) {
      final key = q.medicineClasses.first;
      final pattern = QuestionRouter.medicineClasses[key]!;
      return (name: t('medicine.$key'), matches: pattern.hasMatch);
    }
    final named = [
      ...MedicineMentions.inText(q.text),
      for (final m in medicineNames)
        if (m.trim().length > 2 &&
            RegExp(
              '\\b${RegExp.escape(m.trim().split(' ').first.toLowerCase())}',
            ).hasMatch(q.text.toLowerCase()))
          m.trim(),
    ];
    if (named.isEmpty) return null;
    final name = named.first;
    final word = name.split(' ').first.toLowerCase();
    return (
      name: name,
      matches: (s) =>
          RegExp('\\b${RegExp.escape(word)}', caseSensitive: false).hasMatch(s),
    );
  }

  /// The days a medicine was taken: ticked off in the medicine list, or
  /// written in an entry ("took a sumatriptan").
  Set<DateTime> _medicineDays(
    bool Function(String) matches,
    DateTime from,
    DateTime to,
  ) => {
    for (final d in doses)
      if (matches(d.name) && !d.at.isBefore(from) && !d.at.isAfter(to))
        _day(d.at),
    for (final c in _entries)
      if (!c.createdAt.isBefore(from) &&
          !c.createdAt.isAfter(to) &&
          _takes(textOf(c), matches))
        _day(c.createdAt),
  };

  static bool _takes(String text, bool Function(String) matches) {
    final named = MedicineMentions.inText(text);
    if (named.any(matches)) return true;
    // A name the list of known medicines doesn't have ("Imigran"): the
    // words themselves, unless "no"/"geen" comes right before.
    for (final m in RegExp(r'[A-Za-zÀ-ÿ]+').allMatches(text)) {
      final word = m.group(0)!;
      if (!matches(word)) continue;
      final before = text.substring(0, m.start).toLowerCase();
      if (RegExp(
        r"\b(no|not|don't|without|geen|niet|zonder)\s+(\w+\s+){0,2}$",
      ).hasMatch(before)) {
        continue;
      }
      return true;
    }
    return false;
  }

  String _medicine(DataQuery q) {
    final asked = _medicineAsked(q);
    if (asked == null) return t('unknown');
    if (q.ask == DataAsk.last) {
      final days = _medicineDays(asked.matches, DateTime(2000), q.to);
      if (days.isEmpty) return t('none_ever', {'name': asked.name});
      final last = days.reduce((a, b) => a.isAfter(b) ? a : b);
      return t('last', {'name': asked.name, 'date': _date.format(last)});
    }
    final days = _medicineDays(asked.matches, q.from, q.to);
    return _countAnswer(asked.name, days, q);
  }

  String _countAnswer(String name, Set<DateTime> days, DataQuery q) {
    final period = _period(q);
    if (days.isEmpty) return t('none', {'name': name, 'period': period});
    return t('count', {
      'name': name,
      'days': pluralOf(_t, 'levels.count_days', days.length),
      'period': period,
      'dates': _dates(days),
    });
  }

  // ---------------------------------------------------------- complaints

  /// The complaints in the journal the question is about.
  List<({Chat chat, Topic topic, String key})> _about(String subject) {
    final about = [
      for (final c in _entries)
        for (final k in ComplaintCounts.entryKeys(
          c,
          label: (t) => t.tag,
          text: textOf(c),
        ))
          if (ComplaintCounts.isComplaint(k.topic) &&
              ComplaintCounts.isAbout(subject, k.topic))
            (chat: c, topic: k.topic, key: k.key),
    ];
    // "Headache" also matches the tingling logged under the same category;
    // when the question names a complaint by its own name, only that one
    // (with what shares its key, a migraine for a headache) counts.
    final words = TextUtils.normalize(subject);
    bool named(Topic t) => '${t.tag} ${ComplaintNames.of(t, (k) => _t(k))}'
        .split(RegExp(r'\s+'))
        .map(TextUtils.normalize)
        .any(
          (w) =>
              w.length > 3 && RegExp('\\b${RegExp.escape(w)}').hasMatch(words),
        );
    final keys = {
      for (final a in about)
        if (named(a.topic)) a.key,
    };
    return keys.isEmpty
        ? about
        : [
            for (final a in about)
              if (keys.contains(a.key)) a,
          ];
  }

  /// The name the journal uses for what [about] holds, most often first.
  String _nameOf(
    List<({Chat chat, Topic topic, String key})> about,
    String subject,
  ) {
    final counts = <String, int>{};
    for (final a in about) {
      final label = a.topic.tag.trim().isEmpty
          ? ''
          : ComplaintNames.of(a.topic, (k) => _t(k)).trim();
      if (label.isEmpty) continue;
      counts[label] = (counts[label] ?? 0) + 1;
    }
    return counts.isEmpty
        ? _sentenceCase(_strip(subject))
        : (counts.entries.toList()..sort((a, b) => b.value - a.value))
              .first
              .key;
  }

  String _complaint(DataQuery q) {
    final subject = q.subjectText;
    final about = _about(subject);
    final names =
        subject.isNotEmpty &&
        (QuestionRouter.namesComplaint(subject) ||
            LocalClassifier.bodyPartsIn(subject).isNotEmpty);
    if (about.isEmpty && !names) return t('unknown');
    final name = _nameOf(about, subject);
    if (q.ask == DataAsk.last) {
      if (about.isEmpty) return t('none_ever', {'name': name});
      final last = about
          .map((a) => a.chat.createdAt)
          .reduce((a, b) => a.isAfter(b) ? a : b);
      return t('last', {'name': name, 'date': _date.format(last)});
    }
    final days = {
      for (final a in about)
        if (_within(a.chat.createdAt, q)) _day(a.chat.createdAt),
    };
    return _countAnswer(name, days, q);
  }

  static String _strip(String s) => s
      .replaceAll(
        RegExp(r'\b(i|ik|my|mijn|times|keer|days|dagen|had|have|got)\b'),
        ' ',
      )
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String _sentenceCase(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  // ------------------------------------------------------------- entries

  String _entriesAnswer(DataQuery q) {
    final inPeriod = [
      for (final c in _entries)
        if (_within(c.createdAt, q)) c,
    ];
    final period = _period(q);
    if (q.ask == DataAsk.last) {
      if (inPeriod.isEmpty) return t('entries_none', {'period': period});
      final last = inPeriod
          .map((c) => c.createdAt)
          .reduce((a, b) => a.isAfter(b) ? a : b);
      return t('entries_last', {'date': _date.format(last)});
    }
    if (inPeriod.isEmpty) return t('entries_none', {'period': period});
    return t('entries', {
      'count': daysAndEntries(
        _t,
        days: {for (final c in inPeriod) _day(c.createdAt)}.length,
        entries: inPeriod.length,
      ),
      'period': period,
    });
  }
}
