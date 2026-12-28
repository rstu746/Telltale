import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/health/health_aggregator.dart';
import 'package:advice_log/services/health/health_sample.dart';
import 'package:advice_log/services/patterns/day_table.dart';
import 'package:advice_log/services/patterns/pattern_engine.dart';
import 'package:advice_log/services/patterns/pattern_finder.dart';
import 'package:advice_log/services/patterns/pattern_reader.dart';
import 'package:advice_log/services/patterns/pattern_words.dart';
import 'package:advice_log/services/patterns/spotted_patterns.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';

String Function(String, {Map<String, String>? args}) _lang(String code) {
  final data = jsonDecode(
    File('assets/translations/$code.json').readAsStringSync(),
  );
  return (key, {args}) {
    Object? node = data;
    for (final part in key.split('.')) {
      node = (node as Map)[part];
    }
    var text = node as String;
    args?.forEach((k, v) => text = text.replaceAll('{$k}', v));
    return text;
  };
}

final DateTime _start = DateTime(2026, 11, 2);

DateTime _day(int d) => Days.add(_start, d);

String _key(int d) =>
    '${_day(d).year}-${'${_day(d).month}'.padLeft(2, '0')}-'
    '${'${_day(d).day}'.padLeft(2, '0')}';

DayEntry _entry(int day, List<String> complaints, String words) => (
  at: _day(day).add(const Duration(hours: 20)),
  complaints: complaints,
  words: words,
);

/// [n] nights of [minutes] sleep from day 0, with [except] in place.
List<DailyMetrics> _nights(
  int n,
  int minutes, {
  Map<int, int> except = const {},
  Map<int, int> steps = const {},
}) => [
  for (var d = 0; d < n; d++)
    DailyMetrics(
      day: _key(d),
      sleepMinutes: except[d] ?? minutes,
      steps: steps[d],
    ),
];

DayTable _table({
  List<DayEntry> entries = const [],
  List<DailyMetrics> metrics = const [],
  int days = 14,
  ExerciseRepository? exercise,
}) => DayTable.build(
  from: _start,
  to: _day(days - 1),
  entries: entries,
  metrics: metrics,
  sessions: exercise?.allSessions() ?? const [],
);

void main() {
  setUpAll(initializeDateFormatting);

  group('sleep from the phone', () {
    test('under 6 hours is a short night, measured', () {
      final t = _table(metrics: _nights(3, 480, except: {1: 330}));
      expect(t.rowOf(_day(1))!['sleep_short'], isTrue);
      expect(t.rowOf(_day(1))!.measured, contains('sleep_short'));
      expect(t.rowOf(_day(0))!['sleep_short'], isFalse);
      expect(t.features, contains('sleep_short'));
    });

    test('1.5 hours under the usual night is short for that person', () {
      // Usually 8.5 hours: 7 hours is short for them, 7.5 is not.
      final t = _table(metrics: _nights(12, 510, except: {3: 420, 5: 450}));
      expect(DayTable.shortNightMinutes(_nights(12, 510)), 421);
      expect(t.rowOf(_day(3))!['sleep_short'], isTrue);
      expect(t.rowOf(_day(5))!['sleep_short'], isFalse);
    });

    test('a short sleeper is not short every night', () {
      // Usually 6.5 hours: only under 6 counts.
      expect(DayTable.shortNightMinutes(_nights(12, 390)), 360);
      final t = _table(metrics: _nights(12, 390));
      expect(t.rows.take(12).every((r) => r['sleep_short'] == false), isTrue);
    });

    test('too few nights for a usual: only the 6 hours', () {
      expect(DayTable.shortNightMinutes(_nights(6, 540)), 360);
      // A nap alone is not a night.
      expect(
        DayTable.shortNightMinutes([
          for (var d = 0; d < 10; d++)
            DailyMetrics(day: _key(d), sleepMinutes: 40),
        ]),
        360,
      );
    });

    test('"slept fine" does not undo a short night measured', () {
      final t = _table(
        entries: [
          _entry(1, ['pain|Headache'], 'Slept fine, headache'),
        ],
        metrics: _nights(3, 480, except: {1: 300}),
      );
      expect(t.rowOf(_day(1))!['sleep_short'], isTrue);
      expect(t.rowOf(_day(1))!.measured, contains('sleep_short'));
    });

    test('a bad night written about counts too, not as measured', () {
      final t = _table(
        entries: [
          _entry(1, ['pain|Headache'], 'Slept badly, headache'),
        ],
        metrics: _nights(3, 480),
      );
      expect(t.rowOf(_day(1))!['sleep_short'], isTrue);
      expect(t.rowOf(_day(1))!.measured, isNot(contains('sleep_short')));
    });
  });

  test('more steps than usual, measured', () {
    final t = _table(
      metrics: _nights(
        12,
        480,
        steps: {for (var d = 0; d < 12; d++) d: d == 4 ? 18000 : 7000},
      ),
    );
    expect(t.rowOf(_day(4))!['steps_high'], isTrue);
    expect(t.rowOf(_day(4))!.measured, contains('steps_high'));
    expect(t.rowOf(_day(3))!['steps_high'], isFalse);
  });

  group('workouts from the phone', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('health_patterns');
      await Database.initForTesting(dir.path);
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    test('the distance is kept with the workout, old ones still read', () {
      expect(
        DailyMetrics.workoutText('RUNNING', 95, km: 16.24),
        'RUNNING:95:16.2',
      );
      expect(DailyMetrics.workoutText('RUNNING', 32), 'RUNNING:32');
      final m = DailyMetrics(
        day: '2026-11-03',
        workouts: const ['RUNNING:95:16.2', 'WALKING:30'],
      );
      expect(m.workoutList, [('RUNNING', 95), ('WALKING', 30)]);
      expect(m.workoutDetails.first.km, 16.2);
      expect(m.workoutDetails.last.km, isNull);
    });

    test('the health app\'s distance reaches the day', () {
      final days = HealthAggregator.aggregate([
        HealthSample(
          metric: HealthMetric.workout,
          value: 1,
          from: _day(2).add(const Duration(hours: 8)),
          to: _day(2).add(const Duration(hours: 9, minutes: 25)),
          label: 'RUNNING',
          distanceM: 16400,
        ),
      ]);
      expect(days.single.workouts, ['RUNNING:85:16.4']);
    });

    test('a long run, ride or walk by distance or time, measured', () {
      final exercise = ExerciseRepository(
        healthDays: () => [
          DailyMetrics(day: _key(1), workouts: const ['RUNNING:85:16.4']),
          DailyMetrics(day: _key(3), workouts: const ['RUNNING:50:10.0']),
          DailyMetrics(day: _key(5), workouts: const ['BIKING:150:62.0']),
          DailyMetrics(day: _key(7), workouts: const ['BIKING:95']),
          DailyMetrics(day: _key(9), workouts: const ['SWIMMING:60:3.2']),
        ],
      );
      final sessions = exercise.allSessions();
      expect(
        sessions.firstWhere((s) => s.id == 'health-${_key(1)}-0').distanceKm,
        16.4,
      );
      final t = _table(exercise: exercise);
      bool long(int d) => t.rowOf(_day(d))!['act_long'] == true;
      expect(long(1), isTrue, reason: 'a 16 km run');
      expect(long(3), isFalse, reason: 'a 10 km run of 50 minutes');
      expect(long(5), isTrue, reason: 'a 62 km ride');
      expect(long(7), isTrue, reason: '95 minutes');
      expect(long(9), isTrue, reason: 'a 3.2 km swim');
      expect(t.rowOf(_day(1))!.measured, containsAll(['act_long', 'act:run']));
    });
  });

  group('where a link\'s days came from', () {
    late DayTable table;
    late Spotted spotted;
    late SpottedLink link;
    final en = _lang('en');

    setUp(() {
      // Headaches after the short nights the watch measured (days 1, 4),
      // and one the entry wrote about (day 7).
      table = _table(
        entries: [
          for (var d = 0; d < 10; d++)
            switch (d) {
              1 || 4 => _entry(d, ['pain|Headache'], 'Headache today'),
              7 => _entry(d, ['pain|Headache'], 'Slept badly, headache'),
              _ => _entry(d, [], 'Fine day'),
            },
        ],
        metrics: _nights(10, 480, except: {1: 300, 4: 320}),
      );
      final words = PatternWords(
        translate: en,
        complaintName: (k) => k.split('|').last,
      );
      spotted = Spotted(
        links: const [],
        entries: 10,
        run: PatternRun(
          table: table,
          report: const PatternEngine().find(table),
          words: words,
        ),
      );
      link = PatternReader.rules(
        table,
        words,
        translate: en,
      ).firstWhere((l) => l.thingId == 'sleep_short');
    });

    test('the measured days, not the written one', () {
      expect(link.dates, [_day(1), _day(4), _day(7)]);
      expect(SpottedLinks.measuredDays(spotted, link), [_day(1), _day(4)]);
    });

    test('said in the days detail', () {
      expect(
        SpottedLinks.source(spotted, link, en, locale: 'en'),
        'From Health: Nov 3, Nov 6.',
      );
      expect(
        SpottedLinks.source(spotted, link, _lang('nl'), locale: 'nl'),
        startsWith('Uit Health: 3 nov'),
      );
    });

    test('nothing said for a link only the entries show', () {
      final words = SpottedLink(
        complaintId: link.complaintId,
        thingId: link.thingId,
        observation: link.observation,
        dates: [_day(7)],
        byModel: false,
      );
      expect(SpottedLinks.source(spotted, words, en), isNull);
    });
  });
}
