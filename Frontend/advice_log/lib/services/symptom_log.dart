import 'package:advice_log/services/local_format.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_severity.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:advice_log/services/health/health_context.dart';
import 'package:advice_log/services/symptom_patterns.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:advice_log/services/translator.dart';
import 'package:intl/intl.dart';

/// One entry that mentioned one or more symptoms.
class SymptomMention {
  const SymptomMention({
    required this.entry,
    required this.keys,
    required this.words,
    this.alarm = false,
    this.severities = const {},
  });

  final Chat entry;

  /// The complaints in it ([ComplaintCounts.entryKeys]), each once.
  final List<String> keys;

  /// What the user wrote, message by message.
  final String words;

  /// Urgent help was advised.
  final bool alarm;

  DateTime get at => entry.createdAt;

  /// The rating the user gave per complaint key, 0–10, typed or tapped
  /// ([ComplaintSeverity]).
  final Map<String, int> severities;

  /// The rating of complaint [key] (the highest of any with null).
  int? severityOf([String? key]) => key != null
      ? severities[key]
      : severities.values.fold<int?>(
          null,
          (a, b) => a == null || b > a ? b : a,
        );

  /// The highest rating in the entry, 0–10.
  int? get severity => severityOf();

  /// The user's messages as one readable text.
  String get text => words
      .split(ComplaintTimeline.messageBreak)
      .map((m) => m.trim())
      .where((m) => m.isNotEmpty)
      .join(' · ');
}

/// Every symptom the user mentioned in a period: the list to look through,
/// counts per complaint, what the app can see itself (more or less
/// often, runs of days), and a compact digest for the
/// on-device model to look for patterns in.
///
/// Only counts and the user's own words; never a cause or a diagnosis.
class SymptomLog {
  SymptomLog(
    Iterable<Chat> chats, {
    required this.from,
    required this.to,
    required String Function(Chat) textOf,
    bool Function(Chat)? alarmed,
    Translate? translate,
    this.checkIns = const [],
    this.metrics = const [],
    this.doses = const [],
    this._locale,
    DateTime? journalStart,
  }) : _t = translate ?? defaultTranslate {
    final start = DateTime(from.year, from.month, from.day);
    final end = DateTime(to.year, to.month, to.day + 1);
    _firstEntry = journalStart;
    for (final c in chats) {
      if (journalStart == null &&
          (_firstEntry == null || c.createdAt.isBefore(_firstEntry!))) {
        _firstEntry = c.createdAt;
      }
      if (!c.createdAt.isBefore(start) &&
          c.createdAt.isBefore(end) &&
          ComplaintCounts.isJournalEntry(c)) {
        journalDays.add(_day(c.createdAt));
      }
    }
    final inPeriod = [
      for (final c in chats)
        if (c.isClassified &&
            !c.createdAt.isBefore(start) &&
            c.createdAt.isBefore(end))
          c,
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final words = {for (final c in inPeriod) c.id: textOf(c)};
    final alarms = {
      for (final c in inPeriod)
        if (alarmed?.call(c) ?? false) c.id,
    };
    String label(Topic t) => t.label(_t);
    complaints = [
      for (final c in ComplaintCounts.of(
        inPeriod,
        label: label,
        textOf: (c) => words[c.id] ?? '',
        alarmed: (c) => alarms.contains(c.id),
        translate: _t,
      ))
        if (c.domain != HealthDomain.fitness) c,
    ];
    final known = {for (final c in complaints) c.key};
    mentions = [];
    for (final c in inPeriod) {
      final keys = <String>[];
      final rated = <({String key, Topic topic})>[];
      for (final k in ComplaintCounts.entryKeys(
        c,
        label: label,
        text: words[c.id],
        alarmed: alarms.contains(c.id),
      )) {
        if (known.contains(k.key) && !keys.contains(k.key)) {
          keys.add(k.key);
          rated.add((key: k.key, topic: k.topic));
        }
      }
      if (keys.isEmpty) continue;
      mentions.add(
        SymptomMention(
          entry: c,
          keys: keys,
          words: words[c.id] ?? '',
          alarm: alarms.contains(c.id),
          severities: ComplaintSeverity.ofEntry(
            c,
            words[c.id] ?? '',
            rated,
            givenOnly: true,
          ),
        ),
      );
    }
  }

  final DateTime from;
  final DateTime to;
  final List<CheckIn> checkIns;
  final List<DailyMetrics> metrics;

  /// Medicine doses marked taken in the period: when-needed ones are
  /// counted against symptom days ("paracetamol on 5 of 6 headache days").
  final List<({DateTime at, String name, bool asNeeded})> doses;
  final Translate _t;
  final String? _locale;

  /// The first entry ever: "more often lately" means nothing when the
  /// journal only started halfway through the period.
  DateTime? _firstEntry;

  /// Medicine doses in the period, for the patterns.
  static List<({DateTime at, String name, bool asNeeded})> dosesFor(
    DateTime from,
    DateTime to,
  ) {
    if (!getIt.isRegistered<MedicineRepository>()) return const [];
    final repo = getIt<MedicineRepository>();
    final byId = {for (final m in repo.all()) m.id: m};
    return [
      for (final d in repo.dosesIn(from, to))
        if (byId[d.medicineId] case final m?)
          (at: d.at, name: m.name, asNeeded: m.kind == MedicineKind.asNeeded),
    ];
  }

  /// The days in the period the user wrote anything in the journal.
  final Set<DateTime> journalDays = {};

  /// Every complaint in the period, most often first.
  late final List<ComplaintCount> complaints;

  /// Every entry with a symptom, newest first.
  late final List<SymptomMention> mentions;

  int get days => Days.between(from, to) + 1;

  /// The name of complaint [key] on every screen.
  String nameOf(String key) {
    for (final c in complaints) {
      if (c.key == key) return c.label;
    }
    return key;
  }

  /// The mentions of [key] (all with null) whose words or names hold
  /// [query].
  List<SymptomMention> filter({String? key, String query = ''}) {
    final q = TextUtils.normalize(query.trim());
    return [
      for (final m in mentions)
        if ((key == null || m.keys.contains(key)) &&
            (q.isEmpty ||
                TextUtils.normalize(m.words).contains(q) ||
                m.keys.any((k) => TextUtils.normalize(nameOf(k)).contains(q))))
          m,
    ];
  }

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// What the app sees in the mentions of [key] (all with null), in words:
  /// more or less often, severity, runs of days,
  List<String> findings({String? key}) {
    final list = filter(key: key);
    if (list.isEmpty) return const [];
    final name = key == null ? _t('symptoms.any') : nameOf(key);
    final out = <String>[];
    final days = {for (final m in list) _day(m.at)}.toList()..sort();
    final periodDays = this.days;

    out.add(
      _t(
        'symptoms.find_days',
        args: {
          'name': name,
          'n': '${days.length}',
          'logged': '${journalDays.length}',
          'of': '$periodDays',
        },
      ),
    );

    // The longest run of days in a row, defined once in [Days.longestRun].
    final (days: best, start: bestStart) = Days.longestRun(days);
    if (best >= 3) {
      out.add(
        _t(
          'symptoms.find_run',
          args: {
            'name': TextUtils.inSentence(name),
            'n': '$best',
            'date': DateFormat.MMMd(_locale).format(bestStart!),
          },
        ),
      );
    }

    // No "most often on a Tuesday" or "mostly in the evening": a weekday
    // or time of day without a statistical check is chance as often as
    // not. The pattern finder, with its gates, is where such claims live.

    // More or less often in the second half of the period.
    final mid = Days.add(from, periodDays ~/ 2);
    final early = days.where((d) => d.isBefore(mid)).length;
    final late = days.length - early;
    final loggedWholePeriod =
        _firstEntry != null &&
        !_firstEntry!.isAfter(
          DateTime(from.year, from.month, from.day + periodDays ~/ 4),
        );
    if (periodDays >= 14 && days.length >= 4 && loggedWholePeriod) {
      if (late >= 2 * early + 2) {
        out.add(
          _t(
            'symptoms.find_more',
            args: {'name': name, 'early': '$early', 'late': '$late'},
          ),
        );
      } else if (early >= 2 * late + 2) {
        out.add(
          _t(
            'symptoms.find_less',
            args: {'name': name, 'early': '$early', 'late': '$late'},
          ),
        );
      }
    }

    // Rated worse or milder later on.
    double? avg(Iterable<SymptomMention> ms) {
      final s = [
        for (final m in ms)
          if (m.severityOf(key) case final v?) v,
      ];
      return s.length < 2 ? null : s.reduce((a, b) => a + b) / s.length;
    }

    final a = avg(list.where((m) => m.at.isBefore(mid)));
    final b = avg(list.where((m) => !m.at.isBefore(mid)));
    if (a != null && b != null && (b - a).abs() >= 1) {
      out.add(
        _t(
          b > a ? 'symptoms.find_worse' : 'symptoms.find_milder',
          args: {
            'name': TextUtils.inSentence(name),
            'a': LocalFormat.decimal(a, locale: _locale),
            'b': LocalFormat.decimal(b, locale: _locale),
          },
        ),
      );
    }

    // What came before or along with it is for the pattern finder, which
    // checks a link over months before saying anything.
    // "symptoms on 12 of 30 days" starts a sentence.
    return [
      for (final o in out) o.isEmpty ? o : o[0].toUpperCase() + o.substring(1),
    ];
  }

  /// What the app counted for the doctor report, for the complaints that
  /// came up on at least [minDays] days (at most [maxComplaints]), each line
  /// once: how often, runs, trends. Counts only, never a cause or
  /// a diagnosis, and no links between things: those stay off the report.
  List<String> reportLines({int minDays = 3, int maxComplaints = 4}) {
    final out = <String>[];
    var n = 0;
    for (final c in complaints) {
      if (c.key.startsWith('alarm|')) continue;
      final days = {
        for (final m in mentions)
          if (m.keys.contains(c.key)) _day(m.at),
      };
      if (days.length < minDays) continue;
      for (final f in findings(key: c.key)) {
        if (!out.contains(f)) out.add(f);
      }
      if (++n == maxComplaints) break;
    }
    return out;
  }

  /// Entries given to the model at most (its context is small).
  static const int maxDigestMentions = 60;

  /// Compact English data for the model to look for patterns in: counts,
  /// then one line per entry with the day, weekday and hour, the
  /// complaints, severity, what was mentioned around them and the user's
  /// own words; then mood check-ins and device data per day.
  ///
  /// With [maxChars], fewer and shorter entries and fewer days of the daily
  /// series are listed until it fits (the latest are kept): a small model
  /// on the phone has room for about 2,000 tokens in all.
  /// ", severity 6/10" for one rated complaint, ", severity Ankle injury
  /// 6/10, Achilles pain 2/10" for more.
  static String _severities(SymptomMention m, String Function(String) nameOf) {
    final s = m.severities;
    if (s.isEmpty) return '';
    if (s.length == 1 && m.keys.length == 1) {
      return ', severity ${s.values.first}/10';
    }
    return ', severity '
        '${s.entries.map((e) => '${nameOf(e.key)} ${e.value}/10').join(', ')}';
  }

  String digest({String? key, int? maxChars}) {
    for (final (entries, days, words) in _digestSizes) {
      final d = _digest(key, entries, days, words);
      if (maxChars == null || d.length <= maxChars) return d;
    }
    final (entries, days, words) = _digestSizes.last;
    return _digest(key, entries, days, words);
  }

  /// Entries listed, days of each daily series, characters per entry.
  static const _digestSizes = [
    (maxDigestMentions, 40, 140),
    (40, 28, 110),
    (28, 21, 90),
    (18, 14, 70),
    (12, 10, 60),
    (8, 7, 50),
  ];

  String _digest(String? key, int maxEntries, int seriesDays, int maxWords) {
    final day = DateFormat('yyyy-MM-dd');
    final list = filter(key: key).reversed.toList(); // oldest first
    final b = StringBuffer()
      ..writeln(
        'Period: ${day.format(from)} to ${day.format(to)} ($days days). '
        '${list.length} entries with symptoms'
        '${key == null ? '' : ' of "${nameOf(key)}"'} on '
        '${{for (final m in list) _day(m.at)}.length} different days.',
      );
    b.writeln(
      'Entries per complaint: '
      '${complaints.map((c) => '${c.label} ${c.count}').join(', ')}.',
    );
    final shown = list.length > maxEntries
        ? list.sublist(list.length - maxEntries)
        : list;
    if (shown.length < list.length) {
      b.writeln('(Only the latest $maxEntries entries are listed.)');
    }
    b.writeln('Entries, oldest first:');
    for (final m in shown) {
      final around = [
        for (final t in SymptomPatterns.mentions.entries)
          if (t.value.hasMatch(TextUtils.normalize(m.words))) t.key,
      ];
      b.writeln(
        '- ${day.format(m.at)} ${DateFormat.E('en').format(m.at)} '
        '${DateFormat.Hm('en').format(m.at)}: '
        '${m.keys.map(nameOf).join(' + ')}'
        '${_severities(m, nameOf)}'
        '${m.alarm ? ', urgent-help message shown' : ''}'
        '${around.isEmpty ? '' : ', mentions ${around.join('/')}'}'
        ': "${_short(m.text, maxWords)}"',
      );
    }
    final dayKeys = {for (final m in list) CheckIn.dayKey(m.at)};
    if (checkIns.isNotEmpty) {
      b.writeln(
        'Mood check-ins (0-10, 10 best) per day: '
        '${_last(checkIns.where((c) => c.mood != null).toList(), seriesDays).map((c) => '${c.day} ${c.mood}${dayKeys.contains(c.day) ? '*' : ''}').join(', ')} '
        '(* = a symptom day).',
      );
    }
    final needed = [
      for (final d in doses)
        if (d.asNeeded) d,
    ];
    if (needed.isNotEmpty) {
      final perDay = <String, Map<String, int>>{};
      for (final d in needed) {
        final m = perDay[CheckIn.dayKey(d.at)] ??= {};
        m[d.name] = (m[d.name] ?? 0) + 1;
      }
      b.writeln(
        'Medicines taken when needed, per day: '
        '${(perDay.keys.toList()..sort()).reversed.take(seriesDays).toList().reversed.map((k) => '$k ${perDay[k]!.entries.map((e) => '${e.key} x${e.value}').join(' + ')}${dayKeys.contains(k) ? '*' : ''}').join(', ')} '
        '(* = a symptom day).',
      );
    }
    final withSleep = [
      for (final d in metrics)
        if (d.sleepMinutes != null) d,
    ];
    if (withSleep.isNotEmpty) {
      b.writeln(
        'Sleep from the watch per night: '
        '${_last(withSleep, seriesDays).map((d) => '${d.day} ${HealthContext.hours(d.sleepMinutes!)}${dayKeys.contains(d.day) ? '*' : ''}').join(', ')} '
        '(* = a symptom day).',
      );
    }
    final withSteps = [
      for (final d in metrics)
        if (d.steps != null) d,
    ];
    if (withSteps.isNotEmpty) {
      b.writeln(
        'Steps per day: '
        '${_last(withSteps, seriesDays).map((d) => '${d.day} ${d.steps}${dayKeys.contains(d.day) ? '*' : ''}').join(', ')}.',
      );
    }
    // Averages worked out here, so the model need not add them up (a
    // small model gets sums and "together" wrong).
    final compared = [
      ?_compare(
        'Sleep',
        withSleep,
        (d) => d.sleepMinutes!,
        dayKeys,
        (v) => HealthContext.hours(v.round()),
      ),
      ?_compare(
        'Steps',
        withSteps,
        (d) => d.steps!,
        dayKeys,
        (v) => '${v.round()}',
      ),
    ];
    final local = findings(key: key);
    if (local.length > 1 || compared.isNotEmpty) {
      b.writeln('Counted by the app:');
      for (final f in local.skip(1)) {
        b.writeln('- $f');
      }
      for (final c in compared) {
        b.writeln('- $c');
      }
    }
    return b.toString();
  }

  /// "Sleep on symptom days averaged 5 h 16 min (4 days), on other days
  /// 7 h 35 min (26 days)." Null without 3 symptom days and 5 others.
  static String? _compare(
    String what,
    List<DailyMetrics> days,
    num Function(DailyMetrics) value,
    Set<String> symptomDays,
    String Function(double) format,
  ) {
    final on = [
      for (final d in days)
        if (symptomDays.contains(d.day)) value(d),
    ];
    final off = [
      for (final d in days)
        if (!symptomDays.contains(d.day)) value(d),
    ];
    if (on.length < 3 || off.length < 5) return null;
    double avg(List<num> v) => v.fold<num>(0, (a, b) => a + b) / v.length;
    return '$what on symptom days averaged ${format(avg(on))} '
        '(${on.length} days), on other days ${format(avg(off))} '
        '(${off.length} days).';
  }

  static List<T> _last<T>(List<T> list, int n) =>
      list.length <= n ? list : list.sublist(list.length - n);

  static String _short(String text, int max) {
    final t = text.replaceAll('\n', ' ').replaceAll('"', "'").trim();
    return t.length <= max ? t : '${t.substring(0, max - 1)}…';
  }
}
