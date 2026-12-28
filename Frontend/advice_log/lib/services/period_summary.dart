import 'package:advice_log/services/local_format.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/message.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_names.dart';
import 'package:advice_log/services/complaint_severity.dart';
import 'package:advice_log/services/levels.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:advice_log/services/health/health_context.dart';
import 'package:advice_log/services/health/health_patterns.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:advice_log/services/translator.dart';
import 'package:intl/intl.dart';

enum FollowUpOutcome { better, same, worse }

/// Everything a period summary is based on.
class PeriodFacts {
  final DateTime from;
  final DateTime to;

  /// Selected entries, oldest first.
  final List<Chat> entries;

  /// Per entry: its summary, or the user's own words, shortened.
  final Map<String, String> texts;

  /// Per entry: what the user wrote first, for looking back ("still",
  /// "again"); the same text the chat reads.
  final Map<String, String> words;

  /// Entries where urgent help was advised: they stand on their own.
  final Set<String> alarmIds;

  /// Per entry: the day-after update ("better", "same", "worse").
  final Map<String, FollowUpOutcome> followUps;

  /// Every update in the period, also several on one entry ("worse" one
  /// day, "better" the next); counted in the summary.
  final List<FollowUpOutcome> allFollowUps;
  final List<CheckIn> checkIns;
  final List<DailyMetrics> metrics;
  final List<HealthPattern> patterns;

  const PeriodFacts({
    required this.from,
    required this.to,
    required this.entries,
    this.texts = const {},
    this.words = const {},
    this.alarmIds = const {},
    this.followUps = const {},
    this.allFollowUps = const [],
    this.checkIns = const [],
    this.metrics = const [],
    this.patterns = const [],
  });

  int get days => Days.between(from, to) + 1;

  /// The notes Home writes when "gone", "better", "same" or "worse" is
  /// tapped (`reminders.update_*` in en.json and nl.json). A typed update
  /// is copied onto the earlier entry as "Update: …" too, but is not a
  /// tap, so it isn't counted again.
  static final RegExp _tapped = RegExp(
    r'^Update: (gone today|feeling better today|about the same today|'
    r'worse today|vandaag weg|vandaag beter|vandaag ongeveer hetzelfde|'
    r'vandaag slechter)\.?$',
  );

  /// Every tap on the Today card in [messages], oldest first.
  static List<FollowUpOutcome> outcomesOf(List<Message> messages) => [
    for (final m in messages)
      if (m.isByUser && _tapped.hasMatch(m.content.trim()))
        outcomeOfText(noteText(m.content.trim())),
  ];

  /// Put before the copy of a typed update the app writes into the earlier
  /// entry ("Update: knee still swollen"), so a message the user starts
  /// with "Update:" is never mistaken for it. Invisible on screen.
  static const String noteMarker = '⁠';

  /// Whether [m] is a note the app wrote for a follow-up: a tap on the
  /// Today card, or the marked copy of a typed update. Older copies had no
  /// marker; they were never the first message of an entry, so an
  /// "Update: …" that is ([first]) stays the user's own words.
  static bool isNote(Message m, {bool first = false}) {
    if (!m.isByUser) return false;
    final c = m.content;
    if (c.startsWith('${noteMarker}Update:')) return true;
    if (_tapped.hasMatch(c.trim())) return true;
    return !first && c.startsWith('Update:');
  }

  /// The user's own messages in [messages], without the follow-up notes the
  /// app wrote ([isNote]).
  static List<Message> ownMessages(List<Message> messages) {
    var first = true;
    final out = <Message>[];
    for (final m in messages) {
      if (!m.isByUser) continue;
      final note = isNote(m, first: first);
      first = false;
      if (!note) out.add(m);
    }
    return out;
  }

  /// The words of a note, without the marker and "Update:".
  static String noteText(String content) => content
      .replaceFirst(noteMarker, '')
      .replaceFirst(RegExp(r'^Update:\s*'), '');

  static final RegExp _negatedBetter = RegExp(
    r'\b(not|no|isn t|isnt|wasn t|wasnt|never|hardly|niet|geen|nauwelijks|'
    r'amper)\s+((any|much|really|a lot|that|veel|echt|erg|zo)\s+)?'
    r'(better|beter|verbetering|improv\w*|vooruitgang)\b',
  );
  static final RegExp _negatedWorse = RegExp(
    r'\b(not|no|isn t|isnt|wasn t|wasnt|never|niet|geen)\s+'
    r'((any|much|really|veel|echt)\s+)?(worse|slechter|erger)\b',
  );
  static final RegExp _worse = RegExp(
    r'\b(worse|worsening|worsened|slechter|erger|verergerd|achteruit)\b',
  );
  static final RegExp _better = RegExp(
    r'\b(better|improv\w*|easing|eased|beter|verbeterd|opgeknapt|'
    r'vooruitgang|minder pijn|gone today|vandaag weg)\b',
  );

  /// How a note reads: "not better, actually worse" is worse, "niet beter"
  /// is the same, "a bit better" is better.
  static FollowUpOutcome outcomeOfText(String text) {
    final t = text
        .toLowerCase()
        .replaceAll(RegExp("['’]"), ' ')
        .replaceAll(_negatedBetter, ' ')
        .replaceAll(_negatedWorse, ' ');
    if (_worse.hasMatch(t)) return FollowUpOutcome.worse;
    if (_better.hasMatch(t)) return FollowUpOutcome.better;
    return FollowUpOutcome.same;
  }

  /// Reads the follow-up notes in [messages]: the latest one counts.
  static FollowUpOutcome? outcomeOf(List<Message> messages) {
    for (var i = messages.length - 1; i >= 0; i--) {
      final m = messages[i];
      final first = !messages.take(i).any((x) => x.isByUser);
      if (!isNote(m, first: first)) continue;
      return outcomeOfText(noteText(m.content));
    }
    return null;
  }
}

/// Summary of a whole period for the doctor report: a factual overview the
/// app writes itself, and a compact digest the on-device model can turn
/// into a paragraph.
class PeriodSummary {
  PeriodSummary({Translate? translate, this._locale})
    : _t = translate ?? defaultTranslate;

  final Translate _t;
  final String? _locale;

  /// Entries given to the model at most (its context is small).
  static const int maxDigestEntries = 40;

  static String _label(Chat c, String Function(String) t) =>
      c.tag?.isNotEmpty == true
      ? c.tag!
      : c.isClassified
      ? t(c.domain.labelKey)
      : c.title;

  /// Written by the app, so there is always a summary, also without a model.
  String local(PeriodFacts f) => localLines(f).join(' ');

  /// [local] as separate sentences, for a summary shown as a list.
  List<String> localLines(PeriodFacts f) {
    final entries = f.entries;
    if (entries.isEmpty) return [_t('report.sum_none')];
    final date = DateFormat('d MMM', _locale);
    // The dates of the entries themselves, not the chosen window ("28 Oct
    // to 26 Nov" read as when they logged).
    final sorted = [...entries]
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final firstAt = sorted.first.createdAt;
    final lastAt = sorted.last.createdAt;
    final parts = <String>[
      pluralOf(
        _t,
        'report.sum_count',
        entries.length,
        args: {'from': date.format(firstAt), 'to': date.format(lastAt)},
      ),
    ];

    // Good days and training, not only complaints.
    final good = entries
        .where((c) => c.hasDomain(HealthDomain.wellbeing))
        .length;
    final trained = entries
        .where((c) => c.hasDomain(HealthDomain.fitness))
        .length;
    // Only what there was: "Good days: 0" reads like a finding.
    if (good > 0 && trained > 0) {
      parts.add(
        _t('report.sum_good', args: {'good': '$good', 'training': '$trained'}),
      );
    } else if (good > 0) {
      parts.add(_t('report.sum_good_only', args: {'good': '$good'}));
    } else if (trained > 0) {
      parts.add(_t('report.sum_training_only', args: {'training': '$trained'}));
    }

    // Every count with its unit, "Back pain (2 days, 3 entries)", from the
    // shared count layer, so the report agrees with Patterns.
    final spans = ComplaintCounts.spans(
      entries,
      label: (t) => t.label((k) => _t(k)),
      textOf: (c) => f.words[c.id] ?? '',
      alarmed: (c) => f.alarmIds.contains(c.id),
    );
    parts.add(
      _t(
        'report.sum_main',
        args: {
          'list':
              _groups(
                    entries,
                    (k) => _t(k),
                    words: f.words,
                    alarmIds: f.alarmIds,
                  )
                  .where((g) => g.domain != HealthDomain.fitness)
                  .take(8)
                  .map(
                    (g) =>
                        '${g.label} (${daysAndEntries(_t, days: spans[g.key]?.days ?? g.count, entries: g.count)})',
                  )
                  .join(', '),
        },
      ),
    );

    // Complaints the user linked to a long-term condition ("Back pain is
    // part of my POTS"), per condition.
    final linked = <String, Map<String, int>>{};
    final linkedDays = <String, Map<String, Set<DateTime>>>{};
    for (final c in entries) {
      final seen = <String>{};
      for (final t in c.topics) {
        final key = ComplaintCounts.keyOf(t);
        final condition = c.conditionLinks[key];
        if (condition == null || !seen.add(key)) continue;
        final counts = linked[condition] ??= {};
        final label = ComplaintNames.of(t, (k) => _t(k));
        counts[label] = (counts[label] ?? 0) + 1;
        ((linkedDays[condition] ??= {})[label] ??= {}).add(
          DateTime(c.createdAt.year, c.createdAt.month, c.createdAt.day),
        );
      }
    }
    for (final e in linked.entries) {
      final list = e.value.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      parts.add(
        _t(
          'report.sum_condition',
          args: {
            'condition': e.key,
            'list': list
                .map(
                  (l) =>
                      '${l.key} (${daysAndEntries(_t, days: linkedDays[e.key]![l.key]!.length, entries: l.value)})',
                )
                .join(', '),
          },
        ),
      );
    }

    parts.addAll(_course(f, date));

    // The worst entry by the complaint's one name, as in "Most often".
    final names = {
      for (final g in _groups(
        entries,
        (k) => _t(k),
        words: f.words,
        alarmIds: f.alarmIds,
      ))
        g.key: g.label,
    };
    // Each rating belongs to the complaint it was given for, on the
    // user's own 0-10 scale (ComplaintSeverity): "ankle 6/10" is not the
    // Achilles' rating too, nor a rating of the day it was linked to.
    final ratings = <({Chat entry, String key, int value})>[];
    for (final c in entries) {
      final text = f.words[c.id] ?? '';
      for (final e in ComplaintSeverity.of(
        c,
        text,
        label: (t) => t.label((k) => _t(k)),
        alarmed: f.alarmIds.contains(c.id),
        givenOnly: true,
      ).entries) {
        ratings.add((entry: c, key: e.key, value: e.value));
      }
    }
    final rated = {for (final r in ratings) r.entry.id}.length;
    if (ratings.isNotEmpty) {
      final worst = ratings.reduce((a, b) => b.value > a.value ? b : a);
      final title = names[worst.key] ?? _label(worst.entry, (k) => _t(k));
      // Averages per complaint only: a headache's 6 and a knee's 2 have
      // none together. One or two ratings say little.
      final averages = [
        for (final key in {for (final r in ratings) r.key})
          [
            for (final r in ratings)
              if (r.key == key) r,
          ],
      ].where((r) => r.length >= 3).toList();
      averages.sort((a, b) => b.length.compareTo(a.length));
      if (averages.isEmpty) {
        parts.add(
          _t(
            'report.sum_severity_few',
            args: {
              'rated': '$rated',
              'count': '${entries.length}',
              'max': '${worst.value}',
              'date': date.format(worst.entry.createdAt),
              'title': title,
            },
          ),
        );
      }
      for (final own in averages.take(3)) {
        final top = own.reduce((a, b) => b.value > a.value ? b : a);
        parts.add(
          _t(
            'report.sum_severity',
            args: {
              'title': names[top.key] ?? _label(top.entry, (k) => _t(k)),
              'avg': LocalFormat.decimal(
                own.fold<int>(0, (a, r) => a + r.value) / own.length,
                locale: _locale,
              ),
              'ratings': '${own.length}',
              'max': '${top.value}',
              'date': date.format(top.entry.createdAt),
            },
          ),
        );
      }
    }

    // Did entries become more or less frequent?
    final span = lastAt.difference(firstAt);
    if (span.inDays >= 6 && entries.length >= 4) {
      final middle = firstAt.add(span ~/ 2);
      final first = entries.where((c) => c.createdAt.isBefore(middle)).length;
      final second = entries.length - first;
      if ((second - first).abs() >= 2 &&
          (second - first).abs() / entries.length >= 0.3) {
        parts.add(_t(second < first ? 'report.sum_less' : 'report.sum_more'));
      }
    }

    final outcomes = f.allFollowUps.isNotEmpty
        ? f.allFollowUps
        : f.followUps.values.toList();
    if (outcomes.isNotEmpty) {
      int n(FollowUpOutcome o) => outcomes.where((v) => v == o).length;
      parts.add(
        _t(
          'report.sum_followups',
          args: {
            'better': '${n(FollowUpOutcome.better)}',
            'same': '${n(FollowUpOutcome.same)}',
            'worse': '${n(FollowUpOutcome.worse)}',
          },
        ),
      );
    }

    if (f.checkIns.isNotEmpty) {
      String avg(int? Function(CheckIn) v) {
        final a = Levels.average(f.checkIns.map(v));
        return a == null ? '–' : LocalFormat.decimal(a, locale: _locale);
      }

      parts.add(
        pluralOf(
          _t,
          'report.sum_checkins',
          f.checkIns.length,
          args: {'mood': avg((c) => c.mood), 'energy': avg((c) => c.energy)},
        ),
      );
    }

    final groups = _groups(
      entries,
      (k) => _t(k),
      words: f.words,
      alarmIds: f.alarmIds,
    );
    for (final p in f.patterns.take(2)) {
      final group = groups.where((g) => g.domain == p.domain).firstOrNull;
      parts.add(
        _pattern(
          p,
          group == null
              ? TextUtils.inSentence(_t(p.domain.labelKey))
              : group.label.toLowerCase(),
        ),
      );
    }
    return parts;
  }

  /// Which complaints went on for days, which kept coming back, and what
  /// is new: "Lasting: Back pain 21–25 Nov (5 days, 3 entries). Came back:
  /// Migraine (3 times). New in the last week: Shoulder pain (24 Nov)."
  List<String> _course(PeriodFacts f, DateFormat date) {
    final timeline = ComplaintTimeline(
      f.entries,
      textOf: (c) => f.words[c.id] ?? '',
      alarmed: (c) => f.alarmIds.contains(c.id),
    );
    // The names "Most often" uses, so a complaint has one name everywhere
    // ("Migraine", "Slecht slapen", "Ankle injury").
    final names = {
      for (final g in _groups(
        f.entries,
        (k) => _t(k),
        words: f.words,
        alarmIds: f.alarmIds,
      ))
        g.key: g.label,
    };
    String label(Topic t) =>
        names[ComplaintCounts.keyOf(t)] ?? t.label((k) => _t(k));
    final byKey = <String, List<Episode>>{};
    // A reading is a measurement, not a complaint that lasts or comes back.
    bool reading(Topic t) => RegExp(
      r'blood pressure|bloeddruk',
      caseSensitive: false,
    ).hasMatch(t.tag);
    for (final e in timeline.episodes) {
      if (e.topic.domain == HealthDomain.fitness || reading(e.topic)) continue;
      (byKey[e.key] ??= []).add(e);
    }
    // Each complaint on more than one day: its first and last day and the
    // days and entries about it, counted as the appointment list and All
    // symptoms count them (ComplaintCounts.spans), so the dates agree.
    final spans = ComplaintCounts.spans(
      f.entries,
      label: (t) => t.label((k) => _t(k)),
      textOf: (c) => f.words[c.id] ?? '',
      alarmed: (c) => f.alarmIds.contains(c.id),
    );
    final lasting = [
      for (final g in _groups(
        f.entries,
        (k) => _t(k),
        words: f.words,
        alarmIds: f.alarmIds,
      ))
        if (spans[g.key] case final s?
            when s.days >= 2 &&
                g.domain != HealthDomain.fitness &&
                !g.key.startsWith('alarm|') &&
                !reading(Topic(g.domain, g.label)))
          _t(
            'report.sum_lasting_item',
            args: {
              'label': g.label,
              'from': date.format(s.first),
              'to': date.format(s.last),
              'days': '${s.days}',
              'entries': '${s.entries}',
            },
          ),
    ];
    final again = [
      for (final list in byKey.values)
        if (list.length >= 2)
          // Times it came back after the first: what the chat said "back
          // again" to. "Migraine (once)", never a bare "1×".
          pluralOf(
            _t,
            'report.sum_again_item',
            list.length - 1,
            args: {'label': label(list.first.topic)},
          ),
    ];
    // New: first seen in the last week of a longer period.
    final weekBefore = f.to.subtract(const Duration(days: 7));
    // Only when there is something older to compare with.
    final fresh =
        f.days <= 7 || !f.entries.any((c) => c.createdAt.isBefore(weekBefore))
        ? const <String>[]
        : [
            for (final list in byKey.values)
              if (list.first.start.isAfter(weekBefore))
                _t(
                  'report.sum_new_item',
                  args: {
                    'label': label(list.first.topic),
                    'date': date.format(list.first.start),
                  },
                ),
          ];
    // "It started a week or two ago", in the first entry about it: the
    // complaint is older than the entries show.
    final started = [
      for (final list in byKey.values)
        if (ComplaintTimeline.statedFor(
              list.first.key,
              f.words[list.first.entryIds.first] ?? '',
            )
            case final stated?)
          _t(
            'report.sum_started_item',
            args: {
              'label': label(list.first.topic),
              'duration': stated.label(_t),
              'date': date.format(list.first.start),
            },
          ),
    ];
    return [
      if (started.isNotEmpty)
        _t('report.sum_started', args: {'list': started.join(', ')}),
      if (lasting.isNotEmpty)
        _t('report.sum_lasting', args: {'list': lasting.join(', ')}),
      if (again.isNotEmpty)
        _t('report.sum_again', args: {'list': again.join(', ')}),
      if (fresh.isNotEmpty)
        _t('report.sum_new', args: {'list': fresh.join(', ')}),
    ];
  }

  /// Third person, with the entries' own labels ("On days with headache
  /// entries, …"), as the report is read by a doctor.
  String _pattern(HealthPattern p, String label) {
    String format(double v) => switch (p.metric) {
      PatternMetric.sleep => _t(
        'health.hours_minutes',
        args: {
          'h': '${v.round() ~/ 60}',
          'm': (v.round() % 60).toString().padLeft(2, '0'),
        },
      ),
      PatternMetric.steps => LocalFormat.whole(v, locale: _locale),
      PatternMetric.restingHeartRate => '${v.round()} bpm',
    };
    return _t(
      'report.sum_pattern',
      args: {
        'domain': label,
        'metric': _t(switch (p.metric) {
          PatternMetric.sleep => 'health.metric_sleep',
          PatternMetric.steps => 'health.metric_steps',
          PatternMetric.restingHeartRate => 'health.metric_rhr',
        }),
        'entry': format(p.entryAverage),
        'other': format(p.otherAverage),
      },
    );
  }

  /// Complaints, most frequent first, counted as everywhere else in the
  /// app (once per episode, pain per body part, food and coffee left out),
  /// each named by its own label: "Kniepijn (2×), Nekpijn (1×)", never one
  /// label for a whole category.
  List<({String key, HealthDomain domain, String label, int count})> _groups(
    List<Chat> entries,
    String Function(String key) translate, {
    Map<String, String> words = const {},
    bool fixedNames = true,
    Set<String> alarmIds = const {},
  }) => [
    for (final c in ComplaintCounts.of(
      entries,
      label: (t) => t.label(translate),
      textOf: (c) => words[c.id] ?? '',
      alarmed: (c) => alarmIds.contains(c.id),
      // The model's English digest keeps the logged English names.
      translate: fixedNames ? translate : null,
    ))
      (key: c.key, domain: c.domain, label: c.label, count: c.count),
  ];

  /// Compact English data for the on-device model: one line per entry.
  ///
  /// With [maxChars], fewer and shorter entries are listed until it fits
  /// (the latest are kept): a small model on the phone has room for about
  /// 2,000 tokens in all.
  String digest(PeriodFacts f, {int? maxChars}) {
    for (final (entries, words) in _digestSizes) {
      final d = _digest(f, entries, words);
      if (maxChars == null || d.length <= maxChars) return d;
    }
    final (entries, words) = _digestSizes.last;
    return _digest(f, entries, words);
  }

  /// Entries listed, characters per entry.
  static const _digestSizes = [
    (maxDigestEntries, 110),
    (28, 90),
    (18, 70),
    (12, 60),
    (8, 50),
  ];

  String _digest(PeriodFacts f, int maxEntries, int maxWords) {
    final day = DateFormat('yyyy-MM-dd');
    final b = StringBuffer()
      ..writeln(
        'Period: ${day.format(f.from)} to ${day.format(f.to)} '
        '(${f.days} days). ${f.entries.length} journal entries.',
      );
    if (f.entries.isNotEmpty) {
      // Small models miscount lists; give them the counts.
      b.writeln(
        'Entries per complaint: '
        '${_groups(f.entries, (k) => k.split('.').last, words: f.words, fixedNames: false, alarmIds: f.alarmIds).map((g) => '${g.label} ${g.count}').join(', ')}.',
      );
    }
    final entries = f.entries.length > maxEntries
        ? f.entries.sublist(f.entries.length - maxEntries)
        : f.entries;
    if (entries.length < f.entries.length) {
      b.writeln('(Only the latest $maxEntries entries are listed.)');
    }
    b.writeln('Entries, oldest first:');
    for (final c in entries) {
      final text = f.texts[c.id];
      final outcome = f.followUps[c.id];
      // The 0-10 ratings the user gave: the summary goes in the report.
      final rated = ComplaintSeverity.listOf(
        c,
        f.words[c.id] ?? '',
        label: (t) => t.label((k) => k.split('.').last),
        alarmed: f.alarmIds.contains(c.id),
        givenOnly: true,
      );
      final severity = switch (rated) {
        [] => '',
        [final r] => ', severity ${r.value}/10',
        _ =>
          ', severity '
              '${rated.map((r) => '${r.topic.label((k) => k.split('.').last)} ${r.value}/10').join(', ')}',
      };
      b.writeln(
        '- ${day.format(c.createdAt)}: ${_label(c, (k) => k.split('.').last)}'
        '$severity'
        '${text == null || text.isEmpty ? '' : ': ${_short(text, maxWords)}'}'
        '${outcome == null ? '' : ' [next day: ${outcome.name}]'}',
      );
    }
    if (f.checkIns.isNotEmpty) {
      String avg(int? Function(CheckIn) v) =>
          Levels.average(f.checkIns.map(v))?.toStringAsFixed(1) ?? '?';
      b.writeln(
        'Daily check-ins: ${f.checkIns.length}, average mood '
        '${avg((c) => c.mood)}/10, energy '
        '${avg((c) => c.energy)}/10 (10 is best).',
      );
    }
    final base = HealthBaseline.from(f.metrics);
    if (base.sleepMinutes != null || base.steps != null) {
      b.writeln(
        'Device averages:'
        '${base.sleepMinutes != null ? ' sleep ${HealthContext.hours(base.sleepMinutes!.round())}' : ''}'
        '${base.steps != null ? ', ${base.steps!.round()} steps a day' : ''}'
        '${base.restingHeartRate != null ? ', resting heart rate ${base.restingHeartRate!.round()} bpm' : ''}.',
      );
    }
    for (final p in f.patterns.take(3)) {
      String value(double v) => switch (p.metric) {
        PatternMetric.sleep => '${HealthContext.hours(v.round())} of sleep',
        PatternMetric.steps => '${v.round()} steps',
        PatternMetric.restingHeartRate => '${v.round()} bpm resting heart rate',
      };
      b.writeln(
        'Pattern: on days with ${p.domain.id} entries, '
        '${value(p.entryAverage)} on average, against '
        '${value(p.otherAverage)} on other days.',
      );
    }
    return b.toString();
  }

  static String _short(String text, int max) {
    final t = text.replaceAll('\n', ' ').trim();
    return t.length <= max ? t : '${t.substring(0, max - 1)}…';
  }
}
