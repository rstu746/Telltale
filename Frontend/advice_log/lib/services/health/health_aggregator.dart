import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/services/health/health_sample.dart';

/// Turns raw [HealthSample]s into one [DailyMetrics] per day.
///
/// - Steps and active energy arrive as platform daily totals and are summed.
/// - Sleep is assigned to the day it ended; overlapping samples from several
///   devices (e.g. a Garmin and an Apple Watch) are merged, not added.
/// - Vitals are averaged per day; weight uses the day's last reading.
class HealthAggregator {
  static String _day(DateTime d) => CheckIn.dayKey(d);

  static List<DailyMetrics> aggregate(Iterable<HealthSample> samples) {
    final byDay = <String, List<HealthSample>>{};
    for (final s in samples) {
      final isSleep =
          s.metric == HealthMetric.sleepAsleep ||
          s.metric == HealthMetric.sleepInBed;
      (byDay[_day(isSleep ? s.to : s.from)] ??= []).add(s);
    }

    final days = byDay.keys.toList()..sort();
    return [
      for (final day in days) _aggregateDay(day, byDay[day]!),
    ].where((m) => !m.isEmpty).toList();
  }

  static DailyMetrics _aggregateDay(String day, List<HealthSample> samples) {
    List<HealthSample> of(HealthMetric m) =>
        samples.where((s) => s.metric == m).toList();
    double? sum(HealthMetric m) {
      final xs = of(m);
      return xs.isEmpty ? null : xs.fold<double>(0, (a, s) => a + s.value);
    }

    double? avg(HealthMetric m) {
      final xs = of(m).where((s) => s.value > 0).toList();
      return xs.isEmpty
          ? null
          : xs.fold<double>(0, (a, s) => a + s.value) / xs.length;
    }

    double? last(HealthMetric m) {
      final xs = of(m)..sort((a, b) => a.to.compareTo(b.to));
      return xs.isEmpty ? null : xs.last.value;
    }

    // Workouts: one entry per workout, minutes from its duration. Walks
    // nobody started a workout for (a Garmin only shares the activities
    // started on it) are found in the steps.
    final recorded = of(HealthMetric.workout);
    final workouts = [
      ...recorded,
      ...walksFromSteps(of(HealthMetric.stepCount), recorded),
    ]..sort((a, b) => a.from.compareTo(b.from));
    final workoutMinutes = workouts.fold<int>(
      0,
      (a, w) => a + w.to.difference(w.from).inMinutes,
    );
    final exercise = sum(HealthMetric.exerciseMinutes)?.round();
    final activeMinutes = [
      ?exercise,
      if (workouts.isNotEmpty) workoutMinutes,
    ].fold<int?>(null, (a, b) => a == null || b > a ? b : a);

    // Sleep: prefer real sleep stages; fall back to in-bed / sessions.
    var sleep = _mergedMinutes(of(HealthMetric.sleepAsleep));
    if (sleep == 0) sleep = _mergedMinutes(of(HealthMetric.sleepInBed));

    var oxygen = avg(HealthMetric.bloodOxygen);
    if (oxygen != null && oxygen <= 1.0) oxygen *= 100; // fraction -> %

    final steps = sum(HealthMetric.steps);
    return DailyMetrics(
      day: day,
      steps: steps?.round(),
      activeEnergyKcal: _round(sum(HealthMetric.activeEnergy)),
      activeMinutes: activeMinutes,
      sleepMinutes: sleep == 0 ? null : sleep,
      restingHeartRate: _round(
        avg(HealthMetric.restingHeartRate) ??
            lowestHalfHour(of(HealthMetric.heartRate)),
      ),
      hrvMs: _round(avg(HealthMetric.hrv)),
      weightKg: _round(last(HealthMetric.weight), digits: 1),
      systolic: _round(avg(HealthMetric.systolic)),
      diastolic: _round(avg(HealthMetric.diastolic)),
      bloodOxygen: _round(oxygen),
      respiratoryRate: _round(avg(HealthMetric.respiratoryRate), digits: 1),
      workouts: [
        for (final w in workouts)
          DailyMetrics.workoutText(
            w.label ?? 'OTHER',
            w.to.difference(w.from).inMinutes,
            km: w.distanceM == null ? null : w.distanceM! / 1000,
          ),
      ],
      sources: {
        for (final s in samples)
          if (s.source.trim().isNotEmpty) s.source.trim(),
      }.toList()..sort(),
    );
  }

  /// The lowest 30-minute average heart rate: how Garmin defines the
  /// resting rate, for days the health app has heart rate but no resting
  /// value. Null without half an hour of readings.
  static double? lowestHalfHour(List<HealthSample> samples) {
    final xs = samples.where((s) => s.value > 25 && s.value < 220).toList()
      ..sort((a, b) => a.from.compareTo(b.from));
    double? lowest;
    var j = 0;
    var sum = 0.0;
    for (var i = 0; i < xs.length; i++) {
      final end = xs[i].from.add(const Duration(minutes: 30));
      while (j < xs.length && xs[j].from.isBefore(end)) {
        sum += xs[j].value;
        j++;
      }
      final n = j - i;
      final span = xs[j - 1].from.difference(xs[i].from);
      if (n >= 5 && span >= const Duration(minutes: 20)) {
        final mean = sum / n;
        if (lowest == null || mean < lowest) lowest = mean;
      }
      sum -= xs[i].value;
    }
    return lowest;
  }

  /// A walk is at least [minWalk] at [walkCadence] steps a minute or more.
  static const minWalk = Duration(minutes: 10);
  static const double walkCadence = 80;

  /// From [runCadence] steps a minute it was a run.
  static const double runCadence = 140;

  /// Walks (and the odd run) in the steps that no recorded workout covers,
  /// as workout samples ("WALKING_STEPS"). Steps from two devices (a phone
  /// and a watch) overlap and are merged, not added.
  static List<HealthSample> walksFromSteps(
    List<HealthSample> steps,
    List<HealthSample> workouts,
  ) {
    final brisk = <(DateTime, DateTime, double)>[];
    for (final s in steps) {
      final minutes = s.to.difference(s.from).inSeconds / 60;
      if (minutes < 0.5) continue;
      final cadence = s.value / minutes;
      if (cadence >= walkCadence && cadence <= 250) {
        brisk.add((s.from, s.to, cadence));
      }
    }
    brisk.sort((a, b) => a.$1.compareTo(b.$1));

    final out = <HealthSample>[];
    void keep(DateTime from, DateTime to, double weighted) {
      final length = to.difference(from);
      if (length < minWalk) return;
      if (workouts.any((w) => w.from.isBefore(to) && w.to.isAfter(from))) {
        return;
      }
      final cadence = weighted / length.inSeconds;
      out.add(
        HealthSample(
          metric: HealthMetric.workout,
          value: 1,
          from: from,
          to: to,
          source: 'steps',
          label: cadence >= runCadence ? 'RUNNING_STEPS' : 'WALKING_STEPS',
        ),
      );
    }

    if (brisk.isEmpty) return out;
    var (from, to, _) = brisk.first;
    // Cadence weighted by time, so overlapping devices do not add up.
    var weighted = brisk.first.$3 * brisk.first.$2.difference(from).inSeconds;
    for (final (f, t, c) in brisk.skip(1)) {
      if (f.isAfter(to.add(const Duration(minutes: 2)))) {
        keep(from, to, weighted);
        (from, to, weighted) = (f, t, c * t.difference(f).inSeconds);
      } else if (t.isAfter(to)) {
        final start = f.isAfter(to) ? f : to;
        weighted += c * t.difference(start).inSeconds;
        to = t;
      }
    }
    keep(from, to, weighted);
    return out;
  }

  /// Total minutes covered by [samples], counting overlaps once.
  static int _mergedMinutes(List<HealthSample> samples) {
    if (samples.isEmpty) return 0;
    final intervals = samples.map((s) => (s.from, s.to)).toList()
      ..sort((a, b) => a.$1.compareTo(b.$1));
    var total = Duration.zero;
    var (start, end) = intervals.first;
    for (final (from, to) in intervals.skip(1)) {
      if (from.isAfter(end)) {
        total += end.difference(start);
        (start, end) = (from, to);
      } else if (to.isAfter(end)) {
        end = to;
      }
    }
    total += end.difference(start);
    return total.inMinutes;
  }

  static double? _round(double? v, {int digits = 0}) {
    if (v == null) return null;
    final f = digits == 0 ? 1 : (digits == 1 ? 10 : 100);
    return (v * f).roundToDouble() / f;
  }
}
