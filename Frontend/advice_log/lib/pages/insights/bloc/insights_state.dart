part of 'insights_bloc.dart';

abstract class InsightsState {}

class InsightsLoadingState extends InsightsState {}

class InsightsLoadedState extends InsightsState {
  final InsightsData data;

  /// Device data for the same period; null when the platform has none.
  final HealthInsights? health;

  /// "What helps": how complaints went after medicines and activities,
  /// from all the user's notes (Plus; free sees one as a teaser).
  final List<HelpLine> helps;

  /// Whether there are medicines or exercise to look at for [helps].
  final bool helpSources;

  /// The period in a few sentences (the same text as the doctor report's
  /// summary), shown first; empty without entries.
  final List<String> summary;

  /// Exercise in the period: sessions and minutes (health app workouts and
  /// sessions logged by hand).
  final ({int sessions, int minutes})? exercise;

  /// Each complaint in the period with its days, most often first.
  final List<CountedTotal> counts;

  /// The pattern finder over the last year; null while it counts.
  final PatternRun? finder;

  /// Readings written in the period's entries (blood pressure, pulse,
  /// glucose, temperature), per kind; empty without any.
  final List<ReadingSummary> readings;

  /// The long-term condition glucose belongs to ("Diabetes type 2").
  final String? glucoseCondition;

  /// The user's own trackers over the period (empty: none made yet; null:
  /// not shown).
  final List<TrackerInsight>? trackers;

  InsightsLoadedState(
    this.data, {
    this.health,
    this.helps = const [],
    this.helpSources = false,
    this.summary = const [],
    this.exercise,
    this.counts = const [],
    this.finder,
    this.readings = const [],
    this.glucoseCondition,
    this.trackers,
  });

  InsightsLoadedState copyWith({PatternRun? finder}) => InsightsLoadedState(
    data,
    health: health,
    helps: helps,
    helpSources: helpSources,
    summary: summary,
    exercise: exercise,
    counts: counts,
    finder: finder ?? this.finder,
    readings: readings,
    glucoseCondition: glucoseCondition,
    trackers: trackers,
  );
}

/// One own tracker over the period, and the complaints next to it.
class TrackerInsight {
  const TrackerInsight(this.summary, this.comparisons);

  final TrackerSummary summary;
  final List<TrackerComparison> comparisons;
}

class HealthInsights {
  final bool connected;
  final String platformName;

  /// One slot per day of the period, oldest first (null = no data).
  final List<DailyMetrics?> perDay;
  final HealthBaseline averages;
  final List<HealthPattern> patterns;
  final int workouts;

  const HealthInsights({
    required this.connected,
    required this.platformName,
    required this.perDay,
    required this.averages,
    required this.patterns,
    required this.workouts,
  });

  bool get hasData => perDay.any((d) => d != null && !d.isEmpty);
}
