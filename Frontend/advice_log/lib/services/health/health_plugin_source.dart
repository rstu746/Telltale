import 'package:advice_log/services/health/health_sample.dart';
import 'package:advice_log/services/health/health_source.dart';
import 'package:flutter/foundation.dart';
import 'package:health/health.dart';

/// [HealthSource] backed by Apple Health (HealthKit) on iOS and Health
/// Connect on Android, through the `health` package. Garmin Connect, Apple
/// Watch, Fitbit, Oura, Withings and most other apps sync into these.
class HealthPluginSource implements HealthSource {
  HealthPluginSource({Health? health}) : _health = health ?? Health();

  final Health _health;
  bool _configured = false;

  @override
  List<String> failures = [];

  /// One data type that never answers must not hold up the others.
  static const _timeout = Duration(seconds: 30);

  static bool get _isIOS =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  String get platformName => _isIOS ? 'Apple Health' : 'Health Connect';

  /// Daily totals the platform de-duplicates across devices.
  static const _dailyTotals = {
    HealthDataType.STEPS: HealthMetric.steps,
    HealthDataType.ACTIVE_ENERGY_BURNED: HealthMetric.activeEnergy,
  };

  static Map<HealthDataType, HealthMetric> get _samples => {
    HealthDataType.WORKOUT: HealthMetric.workout,
    HealthDataType.SLEEP_ASLEEP: HealthMetric.sleepAsleep,
    HealthDataType.SLEEP_LIGHT: HealthMetric.sleepAsleep,
    HealthDataType.SLEEP_DEEP: HealthMetric.sleepAsleep,
    HealthDataType.SLEEP_REM: HealthMetric.sleepAsleep,
    HealthDataType.RESTING_HEART_RATE: HealthMetric.restingHeartRate,
    HealthDataType.WEIGHT: HealthMetric.weight,
    HealthDataType.BLOOD_PRESSURE_SYSTOLIC: HealthMetric.systolic,
    HealthDataType.BLOOD_PRESSURE_DIASTOLIC: HealthMetric.diastolic,
    HealthDataType.BLOOD_OXYGEN: HealthMetric.bloodOxygen,
    HealthDataType.RESPIRATORY_RATE: HealthMetric.respiratoryRate,
    if (_isIOS) ...{
      HealthDataType.EXERCISE_TIME: HealthMetric.exerciseMinutes,
      HealthDataType.SLEEP_IN_BED: HealthMetric.sleepInBed,
      HealthDataType.HEART_RATE_VARIABILITY_SDNN: HealthMetric.hrv,
    },
    if (_isAndroid) ...{
      HealthDataType.SLEEP_SESSION: HealthMetric.sleepInBed,
      HealthDataType.HEART_RATE_VARIABILITY_RMSSD: HealthMetric.hrv,
    },
  };

  /// Many small samples a day: read a week at a time, so one slow answer
  /// does not lose a month. Steps here are the raw stretches (also asked
  /// for as daily totals above), to find walks.
  static const _stretches = {
    HealthDataType.HEART_RATE: HealthMetric.heartRate,
    HealthDataType.STEPS: HealthMetric.stepCount,
  };

  static List<HealthDataType> get types =>
      {..._dailyTotals.keys, ..._samples.keys, ..._stretches.keys}.toList();

  /// Asked for with the rest but not read on their own: on Health Connect
  /// the plugin reads a workout's distance and calories inside the workout
  /// read, which fails without these permissions.
  static List<HealthDataType> get _workoutExtras => [
    if (_isAndroid) ...[
      HealthDataType.DISTANCE_DELTA,
      HealthDataType.TOTAL_CALORIES_BURNED,
    ],
  ];

  /// Every type access is asked for.
  static List<HealthDataType> get requested => [...types, ..._workoutExtras];

  Future<void> _configure() async {
    if (_configured) return;
    await _health.configure();
    _configured = true;
  }

  @override
  Future<bool> isAvailable() async {
    if (!_isIOS && !_isAndroid) return false;
    if (_isIOS) return true;
    try {
      await _configure();
      return await _health.isHealthConnectAvailable();
    } catch (e) {
      debugPrint('Health Connect check failed: $e');
      return false;
    }
  }

  @override
  Future<void> install() async {
    if (_isAndroid) await _health.installHealthConnect();
  }

  @override
  Future<bool> requestAccess() async {
    try {
      await _configure();
      final types = HealthPluginSource.requested;
      return await _health.requestAuthorization(
        types,
        permissions: [for (final _ in types) HealthDataAccess.READ],
      );
    } catch (e) {
      debugPrint('Health permission request failed: $e');
      return false;
    }
  }

  @override
  Future<List<HealthSample>> read(DateTime from, DateTime to) async {
    await _configure();
    final samples = <HealthSample>[];
    failures = [];

    // Daily totals from midnight to midnight.
    final start = DateTime(from.year, from.month, from.day);
    for (final entry in _dailyTotals.entries) {
      try {
        final points = await _health
            .getHealthIntervalDataFromTypes(
              startDate: start,
              endDate: to,
              types: [entry.key],
              interval: const Duration(days: 1).inSeconds,
            )
            .timeout(_timeout);
        samples.addAll(points.map((p) => _toSample(p, entry.value)).nonNulls);
      } catch (e) {
        debugPrint('Reading ${entry.key.name} failed: $e');
        failures.add('${entry.key.name}: $e');
      }
    }

    for (final entry in _samples.entries) {
      try {
        final points = _health.removeDuplicates(
          await _health
              .getHealthDataFromTypes(
                types: [entry.key],
                startTime: start,
                endTime: to,
              )
              .timeout(_timeout),
        );
        samples.addAll(points.map((p) => _toSample(p, entry.value)).nonNulls);
      } catch (e) {
        debugPrint('Reading ${entry.key.name} failed: $e');
        failures.add('${entry.key.name}: $e');
      }
    }

    for (final entry in _stretches.entries) {
      var weekStart = start;
      while (weekStart.isBefore(to)) {
        final weekEnd = weekStart.add(const Duration(days: 7));
        final end = weekEnd.isBefore(to) ? weekEnd : to;
        try {
          final points = _health.removeDuplicates(
            await _health
                .getHealthDataFromTypes(
                  types: [entry.key],
                  startTime: weekStart,
                  endTime: end,
                )
                .timeout(_timeout),
          );
          samples.addAll(points.map((p) => _toSample(p, entry.value)).nonNulls);
        } catch (e) {
          debugPrint('Reading ${entry.key.name} failed: $e');
          failures.add('${entry.key.name}: $e');
          break;
        }
        weekStart = end;
      }
    }
    return samples;
  }

  static HealthSample? _toSample(HealthDataPoint p, HealthMetric metric) {
    final value = p.value;
    final double number;
    String? label;
    double? metres;
    if (value is NumericHealthValue) {
      number = value.numericValue.toDouble();
    } else if (value is WorkoutHealthValue) {
      number = 1;
      label = value.workoutActivityType.name;
      // Part of the workout itself on iOS (no extra permission). Health
      // Connect adds it only where distance may be read, which the app
      // doesn't ask for: there it is usually missing.
      metres = _metres(value.totalDistance, value.totalDistanceUnit);
    } else {
      return null;
    }
    return HealthSample(
      metric: metric,
      value: number,
      from: p.dateFrom,
      to: p.dateTo,
      source: p.sourceName,
      label: label,
      distanceM: metres,
    );
  }

  static double? _metres(num? distance, HealthDataUnit? unit) {
    if (distance == null || distance <= 0) return null;
    return switch (unit) {
      HealthDataUnit.MILE => distance * 1609.344,
      HealthDataUnit.YARD => distance * 0.9144,
      HealthDataUnit.FOOT => distance * 0.3048,
      HealthDataUnit.METER || null => distance.toDouble(),
      _ => null,
    };
  }
}
