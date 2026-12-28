import 'package:hive/hive.dart';

part 'daily_metrics.g.dart';

/// One day of data imported from Apple Health / Health Connect (and through
/// them Garmin, Apple Watch, Fitbit, Oura, Withings, ...). Only daily
/// summaries are stored, never raw samples.
@HiveType(typeId: 3)
class DailyMetrics extends HiveObject {
  /// `yyyy-MM-dd` (see [CheckIn.dayKey]).
  @HiveField(0)
  final String day;

  @HiveField(1)
  final int? steps;

  @HiveField(2)
  final double? activeEnergyKcal;

  /// Exercise / workout minutes.
  @HiveField(3)
  final int? activeMinutes;

  /// Sleep that ended on this day (the night before, plus naps).
  @HiveField(4)
  final int? sleepMinutes;

  @HiveField(5)
  final double? restingHeartRate;

  /// Heart rate variability in ms (SDNN on iOS, RMSSD on Android: only
  /// compare a person with their own baseline).
  @HiveField(6)
  final double? hrvMs;

  @HiveField(7)
  final double? weightKg;

  @HiveField(8)
  final double? systolic;

  @HiveField(9)
  final double? diastolic;

  /// Blood oxygen saturation in percent.
  @HiveField(10)
  final double? bloodOxygen;

  @HiveField(11)
  final double? respiratoryRate;

  /// Workouts as `TYPE:minutes`, e.g. `RUNNING:32`, or
  /// `TYPE:minutes:km` when the health app knows how far
  /// (`RUNNING:95:16.2`).
  @HiveField(12)
  final List<String> workouts;

  /// Apps or devices the data came from, e.g. "Garmin Connect".
  @HiveField(13)
  final List<String> sources;

  DailyMetrics({
    required this.day,
    this.steps,
    this.activeEnergyKcal,
    this.activeMinutes,
    this.sleepMinutes,
    this.restingHeartRate,
    this.hrvMs,
    this.weightKg,
    this.systolic,
    this.diastolic,
    this.bloodOxygen,
    this.respiratoryRate,
    this.workouts = const [],
    this.sources = const [],
  });

  DateTime get date => DateTime.parse(day);

  bool get isEmpty =>
      steps == null &&
      activeEnergyKcal == null &&
      activeMinutes == null &&
      sleepMinutes == null &&
      restingHeartRate == null &&
      hrvMs == null &&
      weightKg == null &&
      systolic == null &&
      bloodOxygen == null &&
      respiratoryRate == null &&
      workouts.isEmpty;

  /// Workouts as (type, minutes).
  List<(String, int)> get workoutList => [
    for (final w in workoutDetails) (w.type, w.minutes),
  ];

  /// Workouts with how far they went, when known.
  List<({String type, int minutes, double? km})> get workoutDetails => [
    for (final w in workouts) ?parseWorkout(w),
  ];

  /// "RUNNING:95:16.2" for a run of 95 minutes and 16.2 km.
  static String workoutText(String type, int minutes, {double? km}) =>
      km == null || km <= 0
      ? '$type:$minutes'
      : '$type:$minutes:${km.toStringAsFixed(1)}';

  static ({String type, int minutes, double? km})? parseWorkout(String w) {
    if (!w.contains(':')) return null;
    final parts = w.split(':');
    // TYPE:minutes:km, written since distances are kept.
    if (parts.length >= 3) {
      final km = double.tryParse(parts.last);
      final minutes = int.tryParse(parts[parts.length - 2]);
      if (km != null && minutes != null) {
        return (
          type: parts.sublist(0, parts.length - 2).join(':'),
          minutes: minutes,
          km: km,
        );
      }
    }
    final i = w.lastIndexOf(':');
    return (
      type: w.substring(0, i),
      minutes: int.tryParse(w.substring(i + 1)) ?? 0,
      km: null,
    );
  }
}
