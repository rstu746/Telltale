import 'package:advice_log/services/days.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/daily_metrics.dart';

/// Averages over recent days, used as a person's own "usual".
class HealthBaseline {
  final double? steps;
  final double? sleepMinutes;
  final double? restingHeartRate;
  final double? hrvMs;
  final double? activeMinutes;

  /// Active calories a day (kcal).
  final double? activeEnergyKcal;

  const HealthBaseline({
    this.steps,
    this.sleepMinutes,
    this.restingHeartRate,
    this.hrvMs,
    this.activeMinutes,
    this.activeEnergyKcal,
  });

  static HealthBaseline from(Iterable<DailyMetrics> days) {
    double? mean(Iterable<num?> xs) {
      final v = xs.whereType<num>().toList();
      return v.isEmpty ? null : v.fold<num>(0, (a, b) => a + b) / v.length;
    }

    return HealthBaseline(
      steps: mean(days.map((d) => d.steps)),
      sleepMinutes: mean(days.map((d) => d.sleepMinutes)),
      restingHeartRate: mean(days.map((d) => d.restingHeartRate)),
      hrvMs: mean(days.map((d) => d.hrvMs)),
      activeMinutes: mean(days.map((d) => d.activeMinutes)),
      activeEnergyKcal: mean(days.map((d) => d.activeEnergyKcal)),
    );
  }
}

/// Turns recent device data into a few plain lines for the on-device
/// assistant, compared with the person's own 30-day average.
class HealthContext {
  static String? describe({
    required List<DailyMetrics> days,
    required DateTime now,
    required String platformName,
  }) {
    if (days.isEmpty) return null;
    final byDay = {for (final d in days) d.day: d};
    final today = byDay[CheckIn.dayKey(now)];
    final yesterday = byDay[CheckIn.dayKey(Days.add(now, -1))];
    final baseline = HealthBaseline.from(
      days.where((d) => d.day != CheckIn.dayKey(now)),
    );

    final lines = <String>[];
    String usual(double? v, String Function(double) format) =>
        v == null ? '' : ' (usual ${format(v)})';

    final sleep = today?.sleepMinutes;
    if (sleep != null) {
      lines.add(
        'Sleep last night: ${hours(sleep)}'
        '${usual(baseline.sleepMinutes, (v) => hours(v.round()))}',
      );
    }
    final steps = yesterday?.steps;
    if (steps != null) {
      lines.add(
        'Steps yesterday: $steps'
        '${usual(baseline.steps, (v) => '${v.round()}')}',
      );
    }
    final stepsToday = today?.steps;
    if (stepsToday != null) lines.add('Steps today so far: $stepsToday');
    final rhr = today?.restingHeartRate ?? yesterday?.restingHeartRate;
    if (rhr != null) {
      lines.add(
        'Resting heart rate: ${rhr.round()} bpm'
        '${usual(baseline.restingHeartRate, (v) => '${v.round()} bpm')}',
      );
    }
    final hrv = today?.hrvMs ?? yesterday?.hrvMs;
    if (hrv != null) {
      lines.add(
        'Heart rate variability: ${hrv.round()} ms'
        '${usual(baseline.hrvMs, (v) => '${v.round()} ms')}',
      );
    }
    final workouts = [...?yesterday?.workoutList, ...?today?.workoutList];
    if (workouts.isNotEmpty) {
      lines.add(
        'Recent workouts: '
        '${workouts.map((w) => '${_title(w.$1)} ${w.$2} min').join(', ')}',
      );
    }
    final latest = days.reversed;
    final weight = latest.map((d) => d.weightKg).nonNulls.firstOrNull;
    if (weight != null) lines.add('Latest weight: $weight kg');
    final bp = latest.where((d) => d.systolic != null).firstOrNull;
    if (bp != null) {
      lines.add(
        'Latest blood pressure: ${bp.systolic!.round()}/'
        '${bp.diastolic?.round() ?? '?'} mmHg',
      );
    }
    if (lines.isEmpty) return null;
    return 'Device data from $platformName (for example Garmin, Apple Watch '
        'or a phone):\n- ${lines.join('\n- ')}';
  }

  static String hours(int minutes) =>
      '${minutes ~/ 60} h ${(minutes % 60).toString().padLeft(2, '0')} min';

  static String _title(String type) {
    // "WALKING_STEPS": a walk found in the steps, not started as a workout.
    if (type.endsWith('_STEPS')) {
      return '${_title(type.substring(0, type.length - 6))} (from steps)';
    }
    final words = type.toLowerCase().replaceAll('_', ' ');
    return words.isEmpty ? type : words[0].toUpperCase() + words.substring(1);
  }
}
