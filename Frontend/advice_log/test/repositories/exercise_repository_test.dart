import 'dart:io';

import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/services/database.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_exercise');
    await Database.initForTesting(dir.path);
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  // Thursday 26 Nov 2026; the week starts on Monday 23 Nov.
  final thursday = DateTime(2026, 11, 26, 18);

  test('workouts from the health app map to activities', () {
    expect(Activity.fromWorkoutType('RUNNING'), Activity.run);
    expect(
      Activity.fromWorkoutType('TRADITIONAL_STRENGTH_TRAINING'),
      Activity.strength,
    );
    expect(Activity.fromWorkoutType('BIKING'), Activity.cycle);
    expect(Activity.fromWorkoutType('PADEL'), Activity.sport);
    expect(Activity.fromWorkoutType('DANCE'), Activity.other);
  });

  test('a logged session gets a calorie estimate from the weight', () async {
    final repo = ExerciseRepository(
      healthDays: () => [DailyMetrics(day: '2026-11-20', weightKg: 80)],
    );
    final s = await repo.log(activity: Activity.run, minutes: 30, at: thursday);
    // Active: (9.8 - 1) MET x 80 kg x 0.5 h = 352, rounded to 10.
    expect(s.kcal, 350);
    expect(repo.loggedSessions.single.id, s.id);
    await repo.deleteSession(s.id);
    expect(repo.loggedSessions, isEmpty);
  });

  test(
    'the week counts health workouts and logged sessions toward the plan',
    () async {
      final repo = ExerciseRepository(
        healthDays: () => [
          DailyMetrics(
            day: '2026-11-23',
            activeEnergyKcal: 450,
            steps: 9000,
            workouts: const ['RUNNING:32'],
          ),
          DailyMetrics(day: '2026-11-25', activeEnergyKcal: 350, steps: 7000),
          // Last week: not counted.
          DailyMetrics(day: '2026-11-21', workouts: const ['RUNNING:40']),
        ],
      );
      await repo.saveGoal(activity: Activity.run, perWeek: 3, minutes: 30);
      await repo.saveGoal(activity: Activity.strength, perWeek: 2, minutes: 30);
      await withClock(Clock.fixed(thursday), () async {
        await repo.log(activity: Activity.run, minutes: 25);
        await repo.log(activity: Activity.strength, minutes: 40);
      });
      final week = repo.week(now: thursday);
      expect(week.start, DateTime(2026, 11, 23));
      expect(week.sessions.length, 3);
      expect(week.minutes, 32 + 25 + 40);
      // Active calories from the health app, not the estimates.
      expect(week.activeKcal, 800);
      expect(week.kcalEstimated, isFalse);
      expect(week.steps, 8000);
      final run = repo.plan.firstWhere((g) => g.activity == Activity.run);
      final strength = repo.plan.firstWhere(
        (g) => g.activity == Activity.strength,
      );
      expect(week.progress[run.id], 2);
      expect(week.progress[strength.id], 1);
    },
  );

  test('without a health app the calories are the estimates', () async {
    final repo = ExerciseRepository();
    await repo.log(activity: Activity.walk, minutes: 60, at: thursday);
    final week = repo.week(now: thursday);
    expect(week.kcalEstimated, isTrue);
    // Active: (3.5 - 1) MET x 70 kg x 1 h = 175, rounded to 10.
    expect(week.activeKcal, 180);
    expect(repo.knownWeightKg, isNull);
  });

  test(
    'a run the watch recorded and that was logged too counts once',
    () async {
      final repo = ExerciseRepository(
        healthDays: () => [
          DailyMetrics(day: '2026-11-26', workouts: const ['RUNNING:32']),
        ],
      );
      await repo.log(
        activity: Activity.run,
        minutes: 30,
        note: '5 km easy',
        at: thursday,
      );
      final all = repo.allSessions();
      expect(all.length, 1);
      expect(all.single.fromHealth, isTrue);
      // The note from here is kept.
      expect(all.single.note, '5 km easy');
    },
  );

  test('a session counts toward a goal from two thirds of its minutes', () {
    const goal = PlanGoal(
      id: 'g',
      activity: Activity.walk,
      perWeek: 5,
      minutes: 30,
    );
    ExerciseSession walk(int minutes) => ExerciseSession(
      id: '$minutes',
      at: thursday,
      activity: Activity.walk,
      minutes: minutes,
    );
    expect(ExerciseRepository.countsToward(walk(5), goal), isFalse);
    expect(ExerciseRepository.countsToward(walk(20), goal), isTrue);
  });

  test('a deleted session can be put back', () async {
    final repo = ExerciseRepository();
    final s = await repo.log(activity: Activity.yoga, minutes: 30);
    await repo.deleteSession(s.id);
    await repo.restore(s);
    expect(repo.loggedSessions.single.id, s.id);
  });

  test('exercise and things to watch go with a backup and are deleted with '
      'the health data', () async {
    final repo = ExerciseRepository();
    await repo.log(activity: Activity.swim, minutes: 30);
    await repo.saveGoal(activity: Activity.swim, perWeek: 2);
    await Database.clearAllData();
    expect(repo.loggedSessions, isEmpty);
    expect(repo.plan, isEmpty);
  });
}
