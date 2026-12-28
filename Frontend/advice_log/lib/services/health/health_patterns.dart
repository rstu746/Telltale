import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/models/health_domain.dart';

enum PatternMetric { sleep, steps, restingHeartRate }

/// "On days you logged a category, a metric averaged [entryAverage]
/// against [otherAverage] on other days." An observation, not a cause.
class HealthPattern {
  final HealthDomain domain;
  final PatternMetric metric;
  final double entryAverage;
  final double otherAverage;
  final int entryDays;

  const HealthPattern({
    required this.domain,
    required this.metric,
    required this.entryAverage,
    required this.otherAverage,
    required this.entryDays,
  });

  double get difference => entryAverage - otherAverage;
}

/// Compares device data on days with log entries of a category against the
/// other days. Needs a few days of each before reporting anything.
class HealthPatterns {
  static const int minEntryDays = 3;
  static const int minOtherDays = 5;

  static List<HealthPattern> find({
    required List<Chat> chats,
    required List<DailyMetrics> metrics,
  }) {
    final daysByDomain = <HealthDomain, Set<String>>{};
    for (final c in chats) {
      for (final d in c.domains) {
        if (d == HealthDomain.general) continue;
        (daysByDomain[d] ??= {}).add(CheckIn.dayKey(c.createdAt));
      }
    }

    final patterns = <HealthPattern>[];
    for (final entry in daysByDomain.entries) {
      for (final metric in PatternMetric.values) {
        double? value(DailyMetrics m) => switch (metric) {
          PatternMetric.sleep => m.sleepMinutes?.toDouble(),
          PatternMetric.steps => m.steps?.toDouble(),
          PatternMetric.restingHeartRate => m.restingHeartRate,
        };
        final onDays = <double>[];
        final otherDays = <double>[];
        for (final m in metrics) {
          final v = value(m);
          if (v == null) continue;
          (entry.value.contains(m.day) ? onDays : otherDays).add(v);
        }
        if (onDays.length < minEntryDays || otherDays.length < minOtherDays) {
          continue;
        }
        final a = _mean(onDays), b = _mean(otherDays);
        if (_notable(metric, a, b)) {
          patterns.add(
            HealthPattern(
              domain: entry.key,
              metric: metric,
              entryAverage: a,
              otherAverage: b,
              entryDays: onDays.length,
            ),
          );
        }
      }
    }
    // Biggest relative differences first.
    patterns.sort((x, y) => _relative(y).compareTo(_relative(x)));
    return patterns;
  }

  static bool _notable(PatternMetric metric, double a, double b) =>
      switch (metric) {
        PatternMetric.sleep => (a - b).abs() >= 45, // minutes
        PatternMetric.steps => b > 0 && (a - b).abs() / b >= 0.25,
        PatternMetric.restingHeartRate => (a - b).abs() >= 4, // bpm
      };

  static double _relative(HealthPattern p) =>
      p.otherAverage == 0 ? 0 : (p.difference / p.otherAverage).abs();

  static double _mean(List<double> xs) =>
      xs.fold<double>(0, (a, b) => a + b) / xs.length;
}
