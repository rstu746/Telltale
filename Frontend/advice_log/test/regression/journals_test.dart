import 'dart:io';
import 'dart:math';

import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/complaint_names.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/journal_exercise.dart';
import 'package:advice_log/services/packs/migraine.dart';
import 'package:advice_log/services/packs/packs.dart';
import 'package:advice_log/services/patterns/pattern_finder.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/symptom_log.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'harness.dart';

/// Eight weeks of four made-up journals, written line by line through the
/// real journal: what is counted, what the packs and the report say, and
/// what the pattern finder finds. Each journal is built from a fixed seed,
/// so the days are the same on every run.
void main() {
  late Directory dir;

  setUpAll(() async {
    await initializeDateFormatting('en');
    await initializeDateFormatting('nl');
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('journals');
    await Database.initForTesting(dir.path);
    registerRepositories();
  });

  tearDown(() async {
    ComplaintNames.forget();
    await unregisterRepositories();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  const weeks = 8;
  const days = weeks * 7;
  final first = today.subtract(const Duration(days: days - 1));
  DateTime dayAt(int d, [int hour = 20]) =>
      first.add(Duration(days: d, hours: hour));

  /// Writes [lines] (day, hour, words) as separate entries.
  Future<Played> write(String lang, List<(int, int, String)> lines) async {
    useLanguage(lang);
    final repo = repository(lang);
    for (final (d, hour, text) in lines) {
      await withClock(
        Clock.fixed(dayAt(d, hour)),
        () => repo.sendMessage(content: text, languageCode: lang),
      );
    }
    return Played('journal', lang, const [], const [], repo);
  }

  SymptomLog logOf(Played p) => SymptomLog(
    Database.getAllChats(),
    from: first,
    to: today.add(const Duration(hours: 23)),
    textOf: p.repo.userWords,
    alarmed: p.repo.isAlarm,
    translate: translator(p.lang),
    locale: p.lang,
  );

  Future<PatternRun> patterns(Played p) => withClock(
    Clock.fixed(today.add(const Duration(hours: 22))),
    () => PatternFinder.run(
      chats: p.repo,
      checkIns: CheckInRepository(),
      translate: translator(p.lang),
      locale: p.lang,
      hunches: const [],
    ),
  );

  String found(PatternRun run) => [
    for (final f in [...run.report.patterns, ...run.report.earlySigns])
      '${f.count.exposure.id} -> ${f.count.outcome.id}',
  ].join(', ');

  test('busy days and crashes: the crash a day or two later is found, '
      'and every crash day is counted once', () async {
    final r = Random(7);
    final busy = <int>{};
    final crash = <int>{};
    for (var d = 0; d < days; d++) {
      if (r.nextDouble() < 0.25) busy.add(d);
    }
    for (final b in busy) {
      if (r.nextDouble() < 0.9 && b + 1 < days) crash.add(b + 1 + r.nextInt(2));
    }
    crash.removeWhere((d) => d >= days || busy.contains(d));
    final lines = [
      for (var d = 0; d < days; d++)
        if (busy.contains(d))
          (d, 20, 'Busy day at the office, back to back meetings.')
        else if (crash.contains(d))
          (d, 20, 'Crash day. Exhausted, stayed in bed most of the day.')
        else
          (d, 20, 'Quiet day at home, pottered about.'),
    ];
    final p = await write('en', lines);
    final counts = {for (final c in logOf(p).complaints) c.key: c.count};
    expect(counts, {'fatigue': crash.length});

    final run = await patterns(p);
    expect(run.report.enoughData, isTrue);
    expect(
      run.report.patterns.where(
        (f) =>
            f.count.exposure.id == 'busy' && f.count.outcome.id == 'cx:fatigue',
      ),
      isNotEmpty,
      reason: found(run),
    );
  });

  test('a migraine cycle: migraine and triptan days on page 1 of the '
      'report, the same as the pack counts them', () async {
    await Packs.set(PackId.migraine, true);
    await Packs.set(PackId.period, true);
    final r = Random(11);
    final starts = [3, 31];
    final migraine = <int>{};
    for (final s in starts) {
      migraine.addAll([s, s + 1]);
    }
    for (var d = 0; d < days; d++) {
      if (r.nextDouble() < 0.06) migraine.add(d);
    }
    final lines = <(int, int, String)>[
      for (var d = 0; d < days; d++) ...[
        if (starts.contains(d)) (d, 8, 'Period started today.'),
        if (starts.contains(d - 1)) (d, 8, 'Day 2 of my period.'),
        if (migraine.contains(d))
          (d, 20, 'Migraine 7/10, throbbing, took a sumatriptan.')
        else if (d.isEven)
          (d, 20, 'Fine day, no headache.'),
      ],
    ];
    final p = await write('en', lines);
    final log = logOf(p);
    final counts = {for (final c in log.complaints) c.key: c.count};
    expect(counts['headache'], migraine.length);
    expect(counts.length, 1, reason: '$counts');

    final stats = HeadacheStats.of(
      entries: Database.getAllChats(),
      textOf: p.repo.userWords,
      from: first,
      to: today.add(const Duration(hours: 23)),
    );
    expect(stats.migraineDays.length, migraine.length);

    final report = await p.report();
    final page1 = report.text.substring(
      0,
      report.text.indexOf(report.pageTwoHeading),
    );
    expect(page1, contains('migraine on ${migraine.length} days'));
    expect(page1, contains('acute medicine on ${migraine.length} days'));
    expect(page1, contains('Cycle: 2 periods'));

    // Asked in the journal: the same number.
    final answer = await withClock(
      Clock.fixed(today.add(const Duration(hours: 21))),
      () => p.repo.sendMessage(
        content: 'how many triptan days in the last 8 weeks?',
        languageCode: 'en',
      ),
    );
    expect(
      answer.chat.messages.last.content,
      startsWith('Triptans: ${migraine.length} days'),
    );
  });

  test('a blood pressure journal: every reading counted, and no pattern '
      'from noise', () async {
    await Packs.set(PackId.bloodPressure, true);
    final r = Random(3);
    final headache = <int>{};
    final lines = <(int, int, String)>[];
    var high = 0;
    for (var d = 0; d < days; d++) {
      for (final hour in [7, 21]) {
        final upper = 128 + r.nextInt(30);
        final lower = 78 + r.nextInt(18);
        if (upper >= 140 || lower >= 90) high++;
        lines.add((d, hour, 'bd $upper/$lower'));
      }
      if (r.nextDouble() < 0.12) {
        headache.add(d);
        lines.add((d, 13, 'Hoofdpijn vanmiddag, 4/10.'));
      }
    }
    final p = await write('nl', lines);
    final log = logOf(p);
    expect(
      {for (final c in log.complaints) c.key: c.count},
      {'headache': headache.length},
    );
    final readings = p.repo.readingsIn(Database.getAllChats());
    expect(
      readings.where((x) => x.kind == ReadingKind.bloodPressure).length,
      days * 2,
    );
    expect(high, greaterThan(0));

    final report = await p.report();
    expect(
      report.text,
      contains('Bloeddruk: ${days * 2} zelf gemeten waarden op $days dagen'),
    );

    final run = await patterns(p);
    expect(run.report.enoughData, isTrue);
    expect(run.report.patterns, isEmpty, reason: found(run));
    expect(run.report.earlySigns, isEmpty, reason: found(run));
  });

  test('a runner\'s knee: sore the day after the long run, and the long '
      'run is what the finder names', () async {
    final r = Random(5);
    final knee = <int>{};
    final lines = <(int, int, String)>[];
    for (var d = 0; d < days; d++) {
      final weekday = dayAt(d).weekday;
      final ran = switch (weekday) {
        DateTime.saturday => 'Long run 18k in 1h50, felt strong.',
        DateTime.tuesday ||
        DateTime.thursday => 'Easy run 6k in 35 minutes, felt good.',
        _ => null,
      };
      if (ran != null) lines.add((d, 10, ran));
      final afterLong = dayAt(d - 1).weekday == DateTime.saturday;
      if (afterLong && r.nextDouble() < 0.85 ||
          !afterLong && r.nextDouble() < 0.04) {
        knee.add(d);
        lines.add((d, 20, 'Right knee sore on the outside, 4/10.'));
      } else if (ran == null) {
        lines.add((d, 20, 'Rest day, all good.'));
      }
    }
    final p = await write('en', lines);
    final counts = {for (final c in logOf(p).complaints) c.key: c.count};
    expect(counts, {'body:knee': knee.length});

    // As in the app: the runs written in the journal are sessions.
    await getIt.unregister<ExerciseRepository>();
    getIt.registerSingleton(
      ExerciseRepository(
        journalSessions: () => JournalExercise.sessionsFrom(
          Database.getAllChats(),
          textOf: p.repo.userWords,
          alarmed: p.repo.isAlarm,
        ),
      ),
    );

    final run = await patterns(p);
    // The long run, not running as such, comes before the sore knee.
    expect(
      run.report.patterns.where(
        (f) =>
            f.count.exposure.id == 'act_long' &&
            f.count.outcome.id == 'cx:body:knee',
      ),
      isNotEmpty,
      reason: found(run),
    );
  });
}
