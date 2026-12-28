/// What a [HealthSample] measures. Independent of the health plugin so the
/// aggregation logic can be tested without a phone.
enum HealthMetric {
  /// Daily total (already de-duplicated across devices by the platform).
  steps,

  /// Daily total in kcal (de-duplicated by the platform).
  activeEnergy,

  /// Exercise minutes (Apple's exercise ring).
  exerciseMinutes,

  /// A workout; [HealthSample.label] is the activity type.
  workout,

  /// Time asleep, any stage (core/light, deep, REM, unspecified).
  sleepAsleep,

  /// Time in bed or a sleep session; only used when no stages exist.
  sleepInBed,

  restingHeartRate,

  /// All-day heart rate, bpm. Garmin shares this with Apple Health but not
  /// always a resting value: the day's resting rate is worked out from it.
  heartRate,

  /// Steps over a stretch of time (not a daily total), to find walks
  /// nobody started a workout for.
  stepCount,

  hrv,
  weight,
  systolic,
  diastolic,

  /// Percent (0-100) or fraction (0-1).
  bloodOxygen,
  respiratoryRate,
}

class HealthSample {
  final HealthMetric metric;
  final double value;
  final DateTime from;
  final DateTime to;

  /// App or device the sample came from, e.g. "Garmin Connect".
  final String source;

  /// Extra detail, e.g. the workout type.
  final String? label;

  /// How far a workout went, in metres, when the health app has it.
  final double? distanceM;

  const HealthSample({
    required this.metric,
    required this.value,
    required this.from,
    required this.to,
    this.source = '',
    this.label,
    this.distanceM,
  });
}
