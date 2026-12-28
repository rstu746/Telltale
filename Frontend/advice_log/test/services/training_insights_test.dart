import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/services/journal_exercise.dart';
import 'package:advice_log/services/training_insights.dart';
import 'package:flutter_test/flutter_test.dart';

String Function(String, {Map<String, String>? args}) _english() {
  final data = jsonDecode(
    File('assets/translations/en.json').readAsStringSync(),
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

ExerciseSession _run(int day, double km, int minutes, {int? feel, int? sore}) =>
    ExerciseSession(
      id: 'r$day',
      at: DateTime(2026, 11, day, 8),
      activity: Activity.run,
      minutes: minutes,
      distanceKm: km,
      feel: feel,
      soreness: sore,
    );

void main() {
  test('personal bests: longest, fastest, heaviest', () {
    final sessions = [
      _run(1, 5, 30),
      _run(3, 10, 55),
      _run(5, 5, 26),
      ExerciseSession(
        id: 's',
        at: DateTime(2026, 11, 6),
        activity: Activity.strength,
        minutes: 45,
        weightKg: 60,
        reps: 5,
      ),
    ];
    final bests = {
      for (final b in TrainingInsights.bests(sessions))
        '${b.kind}|${b.activity.id}': TrainingInsights.format(b),
    };
    expect(bests['distance|run'], '10.0 km');
    expect(bests['pace|run'], '5:12 /km');
    expect(bests['weight|strength'], '60 kg');
  });

  test('a new best is noticed, an ordinary run is not', () {
    final earlier = [_run(1, 5, 30), _run(3, 10, 55)];
    expect(
      TrainingInsights.newBests(_run(5, 12, 70), earlier).single.kind,
      'distance',
    );
    expect(TrainingInsights.newBests(_run(6, 4, 25), earlier), isEmpty);
  });

  test('how sessions felt after good and short nights', () {
    final sessions = [
      for (final d in [1, 3, 5]) _run(d, 5, 30, feel: 5),
      for (final d in [2, 4, 6]) _run(d, 5, 30, feel: 2),
    ];
    final health = [
      for (final d in [1, 3, 5])
        DailyMetrics(day: '2026-11-0$d', sleepMinutes: 480),
      for (final d in [2, 4, 6])
        DailyMetrics(day: '2026-11-0$d', sleepMinutes: 330),
    ];
    final lines = TrainingInsights(
      translate: _english(),
    ).readiness(sessions, healthDays: health, checkIns: const <CheckIn>[]);
    expect(
      lines.single,
      'After 7 hours of sleep or more, sessions felt 5.0 on average, '
      'against 2.0 after shorter nights (6 sessions).',
    );
  });

  test('distances from the journal', () {
    expect(JournalExercise.distanceKmIn('18 miles this morning'), 29.0);
    expect(JournalExercise.distanceKmIn('Easy 5k recovery jog'), 5.0);
    expect(JournalExercise.distanceKmIn('Na de 10 km mijn scheen'), 10.0);
    expect(JournalExercise.distanceKmIn('slept badly'), isNull);
  });
}
