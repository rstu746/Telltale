import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/entry_corrections.dart';
import 'package:advice_log/services/patterns/day_table.dart';
import 'package:advice_log/services/patterns/pattern_engine.dart';
import 'package:advice_log/services/patterns/pattern_words.dart';
import 'package:advice_log/services/patterns/thing_reader.dart';
import 'package:advice_log/services/patterns/things.dart';
import 'package:advice_log/services/symptom_log.dart';
import 'package:advice_log/services/translator.dart';
import 'package:clock/clock.dart';

/// The links the user asked the app to keep counting, whatever they show.
class Hunches {
  static const String key = 'patternHunches';

  /// At most this many: each one is counted on every visit.
  static const int max = 5;

  static List<Hunch> all() {
    final text = Database.getSetting<String>(key);
    if (text == null) return const [];
    Object? raw;
    try {
      raw = jsonDecode(text);
    } on FormatException {
      return const [];
    }
    if (raw is! List) return const [];
    return [
      for (final j in raw)
        if (Hunch.fromJson(j) case final h?) h,
    ];
  }

  static Future<void> add(Hunch h) async {
    final now = all();
    if (now.contains(h) || now.length >= max) return;
    await _save([...now, h]);
  }

  static Future<void> remove(Hunch h) async {
    await _save([
      for (final x in all())
        if (x != h) x,
    ]);
  }

  static Future<void> _save(List<Hunch> list) =>
      Database.setSetting(key, jsonEncode([for (final h in list) h.toJson()]));
}

/// Looks for patterns over a long stretch of the journal: a year by default,
/// whatever period the page shows, because what repeats slowly only shows
/// over months.
class PatternFinder {
  const PatternFinder({this.engine = const PatternEngine()});

  static const int windowDays = 365;

  final PatternEngine engine;

  /// The table of days from everything the user logged between [from] and
  /// [to]. [log] gives the complaint keys, the same as the chips, so it must
  /// cover the same days.
  static DayTable table({
    required DateTime from,
    required DateTime to,
    required Iterable<Chat> chats,
    required SymptomLog log,
    required String Function(Chat) textOf,
    List<CheckIn> checkIns = const [],
    List<({DateTime at, String name})> doses = const [],
    List<ExerciseSession> sessions = const [],
    List<DailyMetrics> metrics = const [],
    List<Tracker> trackers = const [],
    List<TrackerValue> trackerValues = const [],
    Map<String, List<Thing>> modelThings = const {},
    Map<String, Set<String>> removedThings = const {},
  }) {
    final keysOf = {for (final m in log.mentions) m.entry.id: m.keys};
    final start = DateTime(from.year, from.month, from.day);
    final end = DateTime(to.year, to.month, to.day + 1);
    // Things the user took off an entry, unless another entry that day
    // names them too.
    final notThings = <DayThings>[];
    if (removedThings.isNotEmpty) {
      final journal = [
        for (final c in chats)
          if (ComplaintCounts.isJournalEntry(c)) c,
      ];
      for (final c in journal) {
        final removed = removedThings[c.id];
        if (removed == null || removed.isEmpty) continue;
        final day = DateTime(
          c.createdAt.year,
          c.createdAt.month,
          c.createdAt.day,
        );
        final others = {
          for (final o in journal)
            if (o.id != c.id &&
                o.createdAt.year == day.year &&
                o.createdAt.month == day.month &&
                o.createdAt.day == day.day) ...[
              for (final t in BuiltInThings.inText(textOf(o)))
                if (!(removedThings[o.id]?.contains(t.key) ?? false)) t.key,
              for (final t in modelThings[o.id] ?? const <Thing>[]) t.key,
            ],
        };
        final keys = [
          for (final k in removed)
            if (!others.contains(k)) k,
        ];
        if (keys.isEmpty) continue;
        notThings.add((
          at: c.createdAt,
          things: [
            for (final k in keys)
              Thing(
                k,
                BuiltInThings.categoryOf(k) ?? ThingCategory.values.first,
              ),
          ],
        ));
      }
    }
    final entries = <DayEntry>[
      for (final c in chats)
        if (ComplaintCounts.isJournalEntry(c) &&
            !c.createdAt.isBefore(start) &&
            c.createdAt.isBefore(end))
          (
            at: c.createdAt,
            complaints: keysOf[c.id] ?? const [],
            words: textOf(c),
          ),
    ];
    return DayTable.build(
      from: from,
      to: to,
      entries: entries,
      checkIns: checkIns,
      sessions: [
        for (final s in sessions)
          if (!s.at.isBefore(start) && s.at.isBefore(end)) s,
      ],
      metrics: metrics,
      trackers: trackers,
      trackerValues: [
        for (final v in trackerValues)
          if (!v.date.isBefore(start) && v.date.isBefore(end)) v,
      ],
      modelThings: [
        for (final c in chats)
          if (modelThings[c.id] case final things?
              when ComplaintCounts.isJournalEntry(c) &&
                  !c.createdAt.isBefore(start) &&
                  c.createdAt.isBefore(end))
            (at: c.createdAt, things: things),
      ],
      notThings: notThings,
    );
  }

  PatternReport find(DayTable table, {List<Hunch>? hunches}) =>
      engine.find(table, hunches: hunches ?? Hunches.all());

  /// [find] away from the screen: a year of a busy journal is thousands of
  /// comparisons, which would make scrolling stutter. Tests count right
  /// away, as their clock is not real.
  static Future<PatternReport> findAway(DayTable table, List<Hunch> hunches) {
    if (_inTest) {
      return Future.value(const PatternEngine().find(table, hunches: hunches));
    }
    return Isolate.run(
      () => const PatternEngine().find(table, hunches: hunches),
    );
  }

  static final bool _inTest = Platform.environment.containsKey('FLUTTER_TEST');

  /// Everything logged over the last [windowDays] days, counted.
  static Future<PatternRun> run({
    required ChatRepository chats,
    required CheckInRepository checkIns,
    HealthRepository? health,
    Translate? translate,
    String? locale,
    List<Hunch>? hunches,
  }) async {
    final now = clock.now();
    final from = DateTime(now.year, now.month, now.day - (windowDays - 1));
    final all = await chats.getAllChats();
    final log = SymptomLog(
      all,
      from: from,
      to: now,
      textOf: chats.userWords,
      alarmed: chats.isAlarm,
      translate: translate,
      locale: locale,
    );
    final t = table(
      from: from,
      to: now,
      chats: all,
      log: log,
      textOf: chats.userWords,
      checkIns: [
        for (final c in checkIns.getAll())
          if (!c.timestamp.isBefore(from)) c,
      ],
      sessions: getIt.isRegistered<ExerciseRepository>()
          ? getIt<ExerciseRepository>().allSessions()
          : const [],
      metrics: _metrics(health, from, now),
      // Not the ones the app fills in: writing an entry is no cause, and
      // exercise is in the sessions already.
      trackers: getIt.isRegistered<TrackerRepository>()
          ? [
              for (final t in getIt<TrackerRepository>().all())
                if (t.auto == null) t,
            ]
          : const [],
      trackerValues: getIt.isRegistered<TrackerRepository>()
          ? getIt<TrackerRepository>().values()
          : const [],
      // What the model read in each entry, and what was tapped for it.
      modelThings: EntryThings.forPatterns(),
      // What the user took off an entry on the receipt.
      removedThings: EntryCorrections.allRemovedThings(),
    );
    return PatternRun(
      table: t,
      report: await findAway(t, hunches ?? Hunches.all()),
      words: PatternWords(
        translate: translate,
        complaintName: log.nameOf,
        locale: locale,
      ),
    );
  }

  /// Device data from the health app, when connected.
  static List<DailyMetrics> _metrics(
    HealthRepository? health,
    DateTime from,
    DateTime to,
  ) {
    if (health == null || !health.isConnected) return const [];
    return health.days(from: from, to: to);
  }
}

/// One run of the finder: the days it read, what it found, and its words.
class PatternRun {
  const PatternRun({
    required this.table,
    required this.report,
    required this.words,
  });

  final DayTable table;
  final PatternReport report;
  final PatternWords words;

  /// The same days counted again with other hunches.
  Future<PatternRun> withHunches(List<Hunch> hunches) async => PatternRun(
    table: table,
    report: await PatternFinder.findAway(table, hunches),
    words: words,
  );

  /// What passed every check, about [complaint] (all with null).
  List<PatternFinding> patterns({String? complaint}) =>
      _about(report.patterns, complaint);

  List<PatternFinding> earlySigns({String? complaint}) =>
      _about(report.earlySigns, complaint);

  /// What the app spotted by itself, firm patterns first, then the
  /// possible (early) ones; not the user's own hunches.
  List<PatternFinding> spotted({String? complaint}) => [
    ...patterns(complaint: complaint),
    ...earlySigns(complaint: complaint),
  ];

  static List<PatternFinding> _about(
    List<PatternFinding> list,
    String? complaint,
  ) => complaint == null
      ? list
      : [
          for (final f in list)
            if (f.count.exposure.ref == complaint &&
                    f.count.exposure.kind == FeatureKind.complaint ||
                f.count.outcome.ref == complaint &&
                    f.count.outcome.kind == FeatureKind.complaint)
              f,
        ];
}
