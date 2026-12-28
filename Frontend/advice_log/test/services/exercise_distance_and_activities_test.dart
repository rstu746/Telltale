import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/training_insights.dart';
import 'package:hive/hive.dart';
import 'package:advice_log/services/journal_exercise.dart';
import 'package:flutter_test/flutter_test.dart';

/// Distances and paces from what was written, the activities the app
/// knows, miles or km, and journal exercise on the Exercise tab.
void main() {
  group('distance done', () {
    void expectKm(String text, double? km) =>
        expect(JournalExercise.distanceKmIn(text), km, reason: text);

    test('parts of one session add up', () {
      expectKm(
        'Mint run today! Easy 5k recovery jog then 4x1k at threshold, '
        'all splits under 4:20',
        9.0,
      );
      expectKm('Track: 2 km warm-up, 6x800m, 2 km cool-down', 8.8);
      expectKm('Did 4x400m on the track', 1.6);
      expectKm('5 km inlopen en daarna 3 km tempo', 8.0);
    });

    test('one distance', () {
      expectKm('18 miles this morning, longest run so far', 29.0);
      expectKm('Gisteren 10 km gelopen in het bos', 10.0);
      expectKm('Ran 10k with 6x800m in the middle', 10.0);
    });

    test('plans, questions and comparisons are not', () {
      expectKm('Plan says 6 mile tempo tomorrow', null);
      expectKm('Should I still do 20 miles on Sunday?', null);
      expectKm('Ran 8 miles. My previous longest was 16 miles.', 12.9);
      expectKm('Bloeddruk 148/92, pols 71', null);
      expectKm('took 500 mg paracetamol at 7 m', null);
    });
  });

  group('new activities', () {
    void expectFound(String text, List<(Activity, int?)> expected) =>
        expect(JournalExercise.find(text), expected, reason: text);

    test('football, physical work, the dog round', () {
      expectFound('Sunday league match this morning, rolled my ankle', [
        (Activity.football, null),
      ]);
      expectFound('Played five-a-side for an hour', [(Activity.football, 60)]);
      expectFound('rug weer kut na 8 uur muren stapelen', [
        (Activity.work, 480),
      ]);
      expectFound('rug en schouder allebei zeer vandaag zwaar werk gehad', [
        (Activity.work, null),
      ]);
      expectFound(
        'Lopen gaat, maar ik heb de ochtendronde met de hond ingekort tot een '
        'kwartier',
        [(Activity.walk, 15)],
      );
      expectFound('Played tennis with my dad', [(Activity.sport, null)]);
    });

    test('a time of day is not a duration', () {
      expect(JournalExercise.minutesIn('gewandeld om 07.15 u'), isNull);
      expect(JournalExercise.minutesIn('2 u gewandeld'), 120);
    });

    test('health app football is football', () {
      expect(Activity.fromWorkoutType('SOCCER'), Activity.football);
      expect(Activity.fromWorkoutType('AMERICAN_FOOTBALL'), Activity.sport);
      expect(Activity.fromWorkoutType('TENNIS'), Activity.sport);
    });
  });

  group('miles or km', () {
    test('format and pace', () {
      expect(DistanceUnit.format(9, miles: false), '9.0 km');
      expect(DistanceUnit.format(28.97, miles: true), '18.0 mi');
      expect(DistanceUnit.pace(5.2, miles: false), '5:12 /km');
      expect(DistanceUnit.pace(5.2, miles: true), '8:22 /mi');
      expect(DistanceUnit.toKm(3, miles: true), closeTo(4.83, 0.01));
    });
  });

  group('journal exercise counts on the Exercise tab', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('healthlog_ex11');
      await Database.initForTesting(dir.path);
      await ExerciseRepository.setMiles(false);
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    // Thursday 3 Dec 2026; the week starts on Monday 30 Nov.
    final thursday = DateTime(2026, 12, 3, 18);
    Chat entry(String id, DateTime at) =>
        Chat(id: id, title: id, createdAt: at, domainId: 'fitness');
    final texts = {
      'tue': 'Easy 5k recovery jog then 4x1k at threshold',
      'wed': 'Walked the dog for 30 minutes',
      'thu': 'Walked the dog, 30 min again',
      'plan': 'Long run of 20 miles tomorrow',
    };
    final chats = [
      entry('tue', DateTime(2026, 12, 1, 8)),
      entry('wed', DateTime(2026, 12, 2, 8)),
      entry('thu', DateTime(2026, 12, 3, 8)),
      entry('plan', DateTime(2026, 12, 3, 9)),
    ];
    ExerciseRepository repo() => ExerciseRepository(
      journalSessions: () =>
          JournalExercise.sessionsFrom(chats, textOf: (c) => texts[c.id]!),
    );

    test('the week has the journal sessions and their distance', () {
      final week = repo().week(now: thursday);
      expect(week.sessions.map((s) => s.activity), [
        Activity.walk,
        Activity.walk,
        Activity.run,
      ]);
      expect(week.distanceKm, 9.0);
      expect(week.longestKm, 9.0);
      expect(week.minutes, 60);
    });

    test('physical work is not exercise minutes', () {
      final withWork = ExerciseRepository(
        journalSessions: () => JournalExercise.sessionsFrom(
          [...chats, entry('work', DateTime(2026, 12, 2, 18))],
          textOf: (c) => c.id == 'work'
              ? 'rug weer kut na 8 uur muren stapelen'
              : texts[c.id]!,
        ),
      );
      final week = withWork.week(now: thursday);
      expect(week.minutes, 60);
      expect(week.workMinutes, 480);
      expect(
        TrainingInsights.weeklyMinutes(
          withWork.allSessions(),
          now: thursday,
          weeks: 1,
        ).single.$2,
        60,
      );
    });

    test(
      'logging one replaces it; hiding one leaves the entry alone',
      () async {
        final r = repo();
        await r.log(
          activity: Activity.run,
          minutes: 45,
          distanceKm: 9,
          at: DateTime(2026, 12, 1, 7),
        );
        expect(r.week(now: thursday).sessions.length, 3);
        expect(
          r.week(now: thursday).sessions.where((s) => s.fromJournal).length,
          2,
        );
        final walk = r.week(now: thursday).sessions.first;
        await r.deleteSession(walk.id);
        expect(r.week(now: thursday).sessions.length, 2);
        await r.restore(walk);
        expect(r.week(now: thursday).sessions.length, 3);
      },
    );

    test('a run the watch recorded is the walk written that day', () {
      final r = ExerciseRepository(
        healthDays: () => [
          DailyMetrics(day: '2026-12-03', workouts: const ['RUNNING:110']),
        ],
        journalSessions: () =>
            JournalExercise.sessionsFrom(chats, textOf: (c) => texts[c.id]!),
      );
      final thursday = r
          .allSessions()
          .where((s) => s.at.day == 3)
          .map((s) => s.activity);
      expect(thursday, [Activity.run]);
    });

    test('a run the watch recorded keeps the distance written down', () {
      final r = ExerciseRepository(
        healthDays: () => [
          DailyMetrics(day: '2026-12-01', workouts: const ['RUNNING:48']),
        ],
        journalSessions: () =>
            JournalExercise.sessionsFrom(chats, textOf: (c) => texts[c.id]!),
      );
      final run = r
          .week(now: thursday)
          .sessions
          .singleWhere((s) => s.activity == Activity.run);
      expect(run.fromHealth, isTrue);
      expect(run.minutes, 48);
      expect(run.distanceKm, 9.0);
      expect(run.paceMinPerKm, closeTo(5.33, 0.01));
    });

    test('an impossible pace keeps the numbers apart', () {
      final r = ExerciseRepository(
        healthDays: () => [
          DailyMetrics(day: '2026-12-01', workouts: const ['RUNNING:15']),
        ],
        journalSessions: () =>
            JournalExercise.sessionsFrom(chats, textOf: (c) => texts[c.id]!),
      );
      final run = r
          .week(now: thursday)
          .sessions
          .singleWhere((s) => s.activity == Activity.run);
      expect(run.distanceKm, isNull);
    });

    test('no pace without a time', () {
      final run = repo()
          .week(now: thursday)
          .sessions
          .singleWhere((s) => s.activity == Activity.run);
      expect(run.minutes, 0);
      expect(run.paceMinPerKm, isNull);
      expect(TrainingInsights.bests([run]).map((b) => b.kind), ['distance']);
    });

    test('a walk done twice is offered again with one tap', () {
      expect(repo().routines(now: thursday), [(Activity.walk, 30)]);
    });
  });

  test('a pain next to the training before it, described', () {
    final insights = TrainingInsights(
      translate: (k, {args}) => '$k ${args ?? ''}'.trim(),
    );
    ExerciseSession run(int day, double km) => ExerciseSession(
      id: '$day',
      at: DateTime(2026, 11, day, 8),
      activity: Activity.run,
      minutes: 60,
      distanceKm: km,
    );
    final runs = [run(8, 21), run(15, 24), run(22, 26), run(29, 29)];
    final lines = insights.loadBeforeComplaints(runs, [
      ('Shin pain', DateTime(2026, 11, 30, 9)),
    ], miles: true);
    expect(lines.single, contains('training.after_longest'));
    expect(lines.single, contains('training.days_after_1'));
    expect(lines.single, contains('18.0 mi'));
    // Nothing to say about a pain long after the last run.
    expect(
      insights.loadBeforeComplaints(runs, [
        ('Knee pain', DateTime(2026, 11, 12, 9)),
      ]),
      isEmpty,
    );
  });
}
