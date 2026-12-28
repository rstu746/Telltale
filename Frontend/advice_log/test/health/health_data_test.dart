import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/health/health_aggregator.dart';
import 'package:advice_log/services/health/health_context.dart';
import 'package:advice_log/services/health/health_patterns.dart';
import 'package:advice_log/services/health/health_sample.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'fake_health_source.dart';

HealthSample s(
  HealthMetric metric,
  double value,
  DateTime from, [
  DateTime? to,
  String source = 'Garmin Connect',
  String? label,
]) => HealthSample(
  metric: metric,
  value: value,
  from: from,
  to: to ?? from,
  source: source,
  label: label,
);

void main() {
  group('HealthAggregator', () {
    test('sums daily totals and keeps days separate', () {
      final days = HealthAggregator.aggregate([
        s(HealthMetric.steps, 8000, DateTime(2026, 11, 20)),
        s(HealthMetric.steps, 2500, DateTime(2026, 11, 21)),
        s(HealthMetric.activeEnergy, 412.4, DateTime(2026, 11, 21)),
      ]);
      expect(days.map((d) => d.day), ['2026-11-20', '2026-11-21']);
      expect(days[1].steps, 2500);
      expect(days[1].activeEnergyKcal, 412);
      expect(days[1].sources, ['Garmin Connect']);
    });

    test('merges overlapping sleep from two devices', () {
      final days = HealthAggregator.aggregate([
        // Garmin: 23:00-07:00, Apple Watch: 23:30-06:30 (inside it)
        s(
          HealthMetric.sleepAsleep,
          0,
          DateTime(2026, 11, 20, 23),
          DateTime(2026, 11, 21, 7),
        ),
        s(
          HealthMetric.sleepAsleep,
          0,
          DateTime(2026, 11, 20, 23, 30),
          DateTime(2026, 11, 21, 6, 30),
          'Apple Watch',
        ),
        // Afternoon nap counts too.
        s(
          HealthMetric.sleepAsleep,
          0,
          DateTime(2026, 11, 21, 14),
          DateTime(2026, 11, 21, 14, 30),
        ),
      ]);
      expect(days.single.day, '2026-11-21'); // the day it ended
      expect(days.single.sleepMinutes, 8 * 60 + 30);
    });

    test('uses in-bed time only when there are no sleep stages', () {
      final inBedOnly = HealthAggregator.aggregate([
        s(
          HealthMetric.sleepInBed,
          0,
          DateTime(2026, 11, 20, 22),
          DateTime(2026, 11, 21, 6),
        ),
      ]);
      expect(inBedOnly.single.sleepMinutes, 480);

      final both = HealthAggregator.aggregate([
        s(
          HealthMetric.sleepInBed,
          0,
          DateTime(2026, 11, 20, 22),
          DateTime(2026, 11, 21, 6),
        ),
        s(
          HealthMetric.sleepAsleep,
          0,
          DateTime(2026, 11, 20, 23),
          DateTime(2026, 11, 21, 5),
        ),
      ]);
      expect(both.single.sleepMinutes, 360);
    });

    test('averages vitals, keeps latest weight, converts oxygen', () {
      final day = HealthAggregator.aggregate([
        s(HealthMetric.restingHeartRate, 58, DateTime(2026, 11, 21, 7)),
        s(HealthMetric.restingHeartRate, 62, DateTime(2026, 11, 21, 20)),
        s(HealthMetric.weight, 72.44, DateTime(2026, 11, 21, 7)),
        s(HealthMetric.weight, 72.06, DateTime(2026, 11, 21, 21)),
        s(HealthMetric.bloodOxygen, 0.97, DateTime(2026, 11, 21, 3)),
        s(HealthMetric.systolic, 122, DateTime(2026, 11, 21, 8)),
        s(HealthMetric.diastolic, 81, DateTime(2026, 11, 21, 8)),
      ]).single;
      expect(day.restingHeartRate, 60);
      expect(day.weightKg, 72.1);
      expect(day.bloodOxygen, 97);
      expect((day.systolic, day.diastolic), (122, 81));
    });

    test('records workouts and active minutes', () {
      final day = HealthAggregator.aggregate([
        s(
          HealthMetric.workout,
          1,
          DateTime(2026, 11, 21, 7),
          DateTime(2026, 11, 21, 7, 42),
          'Garmin Connect',
          'RUNNING',
        ),
        s(HealthMetric.exerciseMinutes, 30, DateTime(2026, 11, 21, 12)),
      ]).single;
      expect(day.workouts, ['RUNNING:42']);
      expect(day.workoutList.single, ('RUNNING', 42));
      expect(day.activeMinutes, 42);
    });

    test('a resting rate from all-day heart rate when none is shared', () {
      // Garmin: heart rate every 2 minutes, no resting value. Low in the
      // night, higher by day; the lowest half hour is the resting rate.
      final night = DateTime(2026, 12, 14, 3);
      final day = HealthAggregator.aggregate([
        for (var m = 0; m < 60; m += 2)
          s(
            HealthMetric.heartRate,
            m < 30 ? 52 : 58,
            night.add(Duration(minutes: m)),
          ),
        for (var m = 0; m < 120; m += 2)
          s(
            HealthMetric.heartRate,
            75,
            DateTime(2026, 12, 14, 10).add(Duration(minutes: m)),
          ),
      ]).single;
      expect(day.restingHeartRate, 52);

      // A shared resting value wins; a few readings are not a half hour.
      final shared = HealthAggregator.aggregate([
        s(HealthMetric.restingHeartRate, 49, night),
        for (var m = 0; m < 60; m += 2)
          s(HealthMetric.heartRate, 60, night.add(Duration(minutes: m))),
      ]).single;
      expect(shared.restingHeartRate, 49);
      expect(
        HealthAggregator.lowestHalfHour([
          for (var m = 0; m < 6; m += 2)
            s(HealthMetric.heartRate, 50, night.add(Duration(minutes: m))),
        ]),
        isNull,
      );
    });

    test('walks nobody started a workout for are found in the steps', () {
      final at = DateTime(2026, 12, 15, 12);
      HealthSample steps(
        int minute,
        int length,
        double count, [
        String src = 'Garmin Connect',
      ]) => s(
        HealthMetric.stepCount,
        count,
        at.add(Duration(minutes: minute)),
        at.add(Duration(minutes: minute + length)),
        src,
      );
      final day = HealthAggregator.aggregate([
        // 30 minutes at about 110 steps a minute, from the watch and the
        // phone in a pocket: one walk of 30 minutes, not two.
        steps(0, 15, 1650),
        steps(15, 15, 1650),
        for (var m = 0; m < 30; m += 5) steps(m, 5, 540, 'iPhone'),
        // Pottering about: 40 steps a minute is not a walk.
        steps(120, 15, 600),
        // A brisk 6 minutes is too short.
        steps(200, 6, 660),
        // A run recorded on the watch is not counted again from its steps.
        s(
          HealthMetric.workout,
          1,
          at.add(const Duration(minutes: 300)),
          at.add(const Duration(minutes: 330)),
          'Garmin Connect',
          'RUNNING',
        ),
        steps(300, 30, 4800),
        s(HealthMetric.steps, 12000, at),
      ]).single;
      expect(day.workouts, ['WALKING_STEPS:30', 'RUNNING:30']);
      expect(day.workoutList.map((w) => w.$1).toSet(), {
        'RUNNING',
        'WALKING_STEPS',
      });
      expect(day.steps, 12000);
    });
  });

  group('HealthPatterns', () {
    test('finds less sleep on headache days', () {
      final metrics = [
        for (var i = 1; i <= 12; i++)
          DailyMetrics(
            day: '2026-11-${i.toString().padLeft(2, '0')}',
            sleepMinutes: i <= 3 ? 330 : 450,
            steps: 8000,
          ),
      ];
      final chats = [
        for (var i = 1; i <= 3; i++)
          Chat(
            id: 'c$i',
            title: 'Headache',
            createdAt: DateTime(2026, 11, i, 9),
            domainId: 'headache',
          ),
      ];
      final patterns = HealthPatterns.find(chats: chats, metrics: metrics);
      expect(patterns, hasLength(1));
      expect(patterns.single.domain, HealthDomain.headache);
      expect(patterns.single.metric, PatternMetric.sleep);
      expect(patterns.single.difference, -120);
    });

    test('needs enough days before saying anything', () {
      final patterns = HealthPatterns.find(
        chats: [
          Chat(
            id: 'c',
            title: 'x',
            createdAt: DateTime(2026, 11, 1),
            domainId: 'headache',
          ),
        ],
        metrics: [
          DailyMetrics(day: '2026-11-01', sleepMinutes: 200),
          DailyMetrics(day: '2026-11-02', sleepMinutes: 480),
        ],
      );
      expect(patterns, isEmpty);
    });
  });

  test('HealthContext compares with the usual', () {
    final now = DateTime(2026, 11, 24, 10);
    final text = HealthContext.describe(
      days: [
        for (var d = 10; d <= 22; d++)
          DailyMetrics(
            day: '2026-11-$d',
            sleepMinutes: 450,
            steps: 9000,
            restingHeartRate: 58,
          ),
        DailyMetrics(
          day: '2026-11-23',
          steps: 2100,
          sleepMinutes: 450,
          restingHeartRate: 58,
          workouts: const ['RUNNING:30'],
        ),
        DailyMetrics(
          day: '2026-11-24',
          sleepMinutes: 290,
          restingHeartRate: 66,
        ),
      ],
      now: now,
      platformName: 'Apple Health',
    )!;
    expect(text, contains('Device data from Apple Health'));
    expect(text, contains('Sleep last night: 4 h 50 min (usual 7 h 30 min)'));
    expect(text, contains('Steps yesterday: 2100'));
    expect(text, contains('Resting heart rate: 66 bpm (usual 58 bpm)'));
    expect(text, contains('Recent workouts: Running 30 min'));
  });

  group('HealthRepository', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('healthlog_health');
      await Database.initForTesting(dir.path);
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    test(
      'connect imports 30 days, later syncs read only recent days',
      () async {
        var now = DateTime(2026, 11, 24, 10);
        final source = FakeSource([
          s(HealthMetric.steps, 5000, DateTime(2026, 11, 20)),
          s(HealthMetric.steps, 7000, DateTime(2026, 11, 24)),
        ]);
        final repo = HealthRepository(source, clock: () => now);

        expect(await repo.connect(), HealthConnectResult.connected);
        expect(repo.isConnected, isTrue);
        expect(source.reads.single.$1, DateTime(2026, 10, 26));
        expect(repo.days().map((d) => d.steps), [5000, 7000]);

        // Within 30 minutes: no new read unless forced.
        now = now.add(const Duration(minutes: 10));
        expect(await repo.sync(), 0);
        expect(source.reads, hasLength(1));

        now = now.add(const Duration(hours: 2));
        await repo.sync();
        // The last week again (watches upload late), plus the night before.
        expect(source.reads.last.$1, DateTime(2026, 11, 16));
        expect(repo.promptContext(), isNotNull);
      },
    );

    test(
      'overview compares today with the usual and clears on reset',
      () async {
        final now = DateTime(2026, 11, 24, 10);
        final repo = HealthRepository(
          FakeSource([
            for (var d = 18; d <= 23; d++)
              s(HealthMetric.steps, 6000, DateTime(2026, 11, d)),
            s(HealthMetric.steps, 1200, DateTime(2026, 11, 24, 9)),
            s(HealthMetric.restingHeartRate, 61, DateTime(2026, 11, 23, 8)),
          ]),
          clock: () => now,
        );
        expect((await repo.overview())!.connected, isFalse);

        await repo.connect();
        final overview = (await repo.overview())!;
        expect(overview.hasData, isTrue);
        expect(overview.today!.steps, 1200);
        expect(overview.yesterday!.restingHeartRate, 61);
        expect(overview.baseline.steps, 6000);
        expect(overview.platformName, 'Apple Health');

        await repo.resetSync();
        expect(repo.lastSync, isNull);
        expect(repo.isConnected, isTrue);
      },
    );

    test(
      'a sync that could read nothing keeps its place and says why',
      () async {
        var now = DateTime(2026, 11, 30, 10);
        final source = FakeSource([
          s(HealthMetric.steps, 5000, DateTime(2026, 11, 30, 9)),
          s(
            HealthMetric.workout,
            1,
            DateTime(2026, 11, 30, 8),
            DateTime(2026, 11, 30, 8, 20),
            'Apple Watch',
            'CYCLING',
          ),
        ]);
        final repo = HealthRepository(source, clock: () => now);
        await repo.connect();
        expect(repo.report!.newest, {
          'steps': '2026-11-30',
          'workouts': '2026-11-30',
        });
        expect(repo.report!.failures, isEmpty);
        // Steps and a workout but no sleep or heart rate: Settings names
        // them, since the iPhone answers a read it may not do with nothing.
        expect(repo.report!.missing, ['sleep', 'heart']);

        // Days later every data type fails: the same days are read again
        // next time, and Settings can show what went wrong.
        source.samples.clear();
        source.failures = ['WORKOUT: TimeoutException'];
        now = DateTime(2026, 12, 4, 18);
        await repo.sync(force: true);
        expect(repo.lastSync, DateTime(2026, 11, 30, 10));
        expect(repo.report!.failures, ['WORKOUT: TimeoutException']);
        await repo.sync(force: true);
        expect(source.reads.last.$1, DateTime(2026, 11, 22));
      },
    );

    test(
      'the health app answering with nothing does not skip those days',
      () async {
        // Workouts once stopped on a day like this and never came back.
        var now = DateTime(2026, 11, 30, 19);
        final source = FakeSource([
          s(HealthMetric.steps, 5000, DateTime(2026, 11, 30, 9)),
        ]);
        final repo = HealthRepository(source, clock: () => now);
        await repo.connect();

        // For days the health app answers with nothing and no error.
        final kept = List.of(source.samples);
        source.samples.clear();
        for (var d = 1; d <= 5; d++) {
          now = DateTime(2026, 12, d, 9);
          await repo.sync();
        }
        expect(repo.lastSync, DateTime(2026, 11, 30, 19));

        // Then it answers again: every day since is imported.
        source.samples
          ..addAll(kept)
          ..addAll([
            for (var d = 1; d <= 6; d++)
              s(HealthMetric.steps, 4000.0 + d, DateTime(2026, 12, d, 9)),
            s(
              HealthMetric.workout,
              1,
              DateTime(2026, 12, 2, 7),
              DateTime(2026, 12, 2, 7, 25),
              'Apple Watch',
              'WALKING',
            ),
          ]);
        now = DateTime(2026, 12, 6, 18);
        await repo.sync();
        expect(repo.days().map((d) => d.day), [
          '2026-11-30',
          '2026-12-01',
          '2026-12-02',
          '2026-12-03',
          '2026-12-04',
          '2026-12-05',
          '2026-12-06',
        ]);
        expect(repo.days().firstWhere((d) => d.day == '2026-12-02').workouts, [
          'WALKING:25',
        ]);
        expect(repo.lastSync, now);
      },
    );

    test('a workout that reaches the health app days late is found', () async {
      var now = DateTime(2026, 12, 1, 9);
      final source = FakeSource([
        for (var d = 1; d <= 6; d++)
          s(HealthMetric.steps, 3000, DateTime(2026, 12, d, 8)),
      ]);
      final repo = HealthRepository(source, clock: () => now);
      await repo.connect();
      for (var d = 2; d <= 5; d++) {
        now = DateTime(2026, 12, d, 9);
        await repo.sync();
      }
      // The watch syncs a run from 1 December only on the 6th.
      source.samples.add(
        s(
          HealthMetric.workout,
          1,
          DateTime(2026, 12, 1, 18),
          DateTime(2026, 12, 1, 18, 40),
          'Garmin Connect',
          'RUNNING',
        ),
      );
      now = DateTime(2026, 12, 6, 9);
      await repo.sync();
      expect(repo.days().first.workouts, ['RUNNING:40']);
      expect(repo.days().first.steps, 3000);
    });

    test(
      'connected before heart rate was read: asked once, month read again',
      () async {
        final now = DateTime(2026, 12, 16, 9);
        final source = FakeSource([
          s(HealthMetric.steps, 5000, DateTime(2026, 12, 16, 8)),
        ]);
        final repo = HealthRepository(source, clock: () => now);
        // As an older version left it: connected, synced yesterday, never
        // asked for heart rate.
        await Database.setSetting('healthConnected', true);
        await Database.setSetting(
          'healthLastSync',
          DateTime(2026, 12, 15, 9).toIso8601String(),
        );
        await repo.sync(force: true);
        expect(source.asked, 1);
        expect(source.reads.last.$1, DateTime(2026, 11, 17));
        await repo.sync(force: true);
        expect(source.asked, 1);
        expect(source.reads.last.$1, isNot(DateTime(2026, 11, 17)));
      },
    );

    test('platforms without a health store have no overview', () async {
      final repo = HealthRepository(FakeSource([], available: false));
      expect(await repo.overview(), isNull);
      expect(repo.promptDismissed, isFalse);
      await repo.dismissPrompt();
      expect(repo.promptDismissed, isTrue);
    });

    test('reports unavailable and denied access', () async {
      expect(
        await HealthRepository(FakeSource([], available: false)).connect(),
        HealthConnectResult.unavailable,
      );
      final denied = HealthRepository(FakeSource([], granted: false));
      expect(await denied.connect(), HealthConnectResult.denied);
      expect(denied.isConnected, isFalse);
    });

    test('disconnect deletes imported data', () async {
      final repo = HealthRepository(
        FakeSource([s(HealthMetric.steps, 5000, DateTime.now())]),
      );
      await repo.connect();
      expect(repo.days(), isNotEmpty);
      await repo.disconnect();
      expect(repo.isConnected, isFalse);
      expect(repo.days(), isEmpty);
      expect(repo.promptContext(), isNull);
    });
  });
}
