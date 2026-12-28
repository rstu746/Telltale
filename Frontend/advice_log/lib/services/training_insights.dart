import 'package:advice_log/services/local_format.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/services/translator.dart';

/// A personal best: the longest distance or fastest pace for an activity,
/// or the heaviest lift.
class PersonalBest {
  const PersonalBest(this.kind, this.activity, this.value, this.at);

  /// 'distance', 'pace' or 'weight'.
  final String kind;
  final Activity activity;
  final double value;
  final DateTime at;
}

/// How training goes over time: personal bests, minutes per week, and how
/// sessions felt next to sleep, soreness and mood beforehand. Counted from
/// the user's own sessions; no advice.
class TrainingInsights {
  TrainingInsights({Translate? translate}) : _t = translate ?? defaultTranslate;

  final Translate _t;

  /// Bests per activity, from [sessions] (oldest record wins a tie).
  static List<PersonalBest> bests(Iterable<ExerciseSession> sessions) {
    final best = <String, PersonalBest>{};
    void consider(PersonalBest b, {required bool lower}) {
      final k = '${b.kind}|${b.activity.id}';
      final old = best[k];
      if (old == null || (lower ? b.value < old.value : b.value > old.value)) {
        best[k] = b;
      }
    }

    final sorted = sessions.toList()..sort((a, b) => a.at.compareTo(b.at));
    for (final s in sorted) {
      if (s.hasDistance && s.distanceKm != null) {
        consider(
          PersonalBest('distance', s.activity, s.distanceKm!, s.at),
          lower: false,
        );
        // Pace counts from 1 km, so a sprint to the bus is not a record,
        // and only at a pace the activity can have: a run at walking pace
        // was paused or mislabelled.
        if (s.distanceKm! >= 1 &&
            s.paceMinPerKm != null &&
            s.paceMinPerKm! >= s.activity.fastestPace &&
            s.paceMinPerKm! <= s.activity.slowestPace) {
          consider(
            PersonalBest('pace', s.activity, s.paceMinPerKm!, s.at),
            lower: true,
          );
        }
      }
      if (s.weightKg != null) {
        consider(
          PersonalBest('weight', s.activity, s.weightKg!, s.at),
          lower: false,
        );
      }
    }
    return best.values.toList()..sort((a, b) => b.at.compareTo(a.at));
  }

  /// The bests [session] sets against [earlier] sessions.
  static List<PersonalBest> newBests(
    ExerciseSession session,
    Iterable<ExerciseSession> earlier,
  ) {
    final before = {
      for (final b in bests(earlier)) '${b.kind}|${b.activity.id}': b,
    };
    return [
      for (final b in bests([session]))
        if (before['${b.kind}|${b.activity.id}'] case final old?)
          if (b.kind == 'pace' ? b.value < old.value : b.value > old.value) b,
    ];
  }

  /// "5:12 /km", "18.0 km", "60 kg"; distance and pace in miles when
  /// [miles].
  static String format(PersonalBest b, {bool miles = false}) =>
      switch (b.kind) {
        'pace' => DistanceUnit.pace(b.value, miles: miles),
        'distance' => DistanceUnit.format(b.value, miles: miles),
        _ => '${b.value % 1 == 0 ? b.value.toInt() : b.value} kg',
      };

  /// How sessions felt next to how ready the user was: sleep the night
  /// before (health app), soreness before, the mood check-in that day.
  /// A line needs 3 rated sessions on each side and a clear difference.
  List<String> readiness(
    Iterable<ExerciseSession> sessions, {
    List<DailyMetrics> healthDays = const [],
    List<CheckIn> checkIns = const [],
  }) {
    final rated = [
      for (final s in sessions)
        if (s.feel != null) s,
    ];
    String day(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
    final sleepOn = {
      for (final d in healthDays)
        if (d.sleepMinutes != null) d.day: d.sleepMinutes!,
    };
    final moodOn = {for (final c in checkIns) c.day: c.mood};
    final lines = <String>[];
    void compare(String key, bool? Function(ExerciseSession) good) {
      final yes = <int>[], no = <int>[];
      for (final s in rated) {
        final g = good(s);
        if (g == null) continue;
        (g ? yes : no).add(s.feel!);
      }
      if (yes.length < 3 || no.length < 3) return;
      double avg(List<int> v) => v.reduce((a, b) => a + b) / v.length;
      final a = avg(yes), b = avg(no);
      if ((a - b).abs() < 0.5) return;
      lines.add(
        _t(
          'training.$key',
          args: {
            'good': LocalFormat.decimal(a),
            'other': LocalFormat.decimal(b),
            'n': '${yes.length + no.length}',
          },
        ),
      );
    }

    compare('sleep', (s) {
      final night = sleepOn[day(s.at)];
      return night == null ? null : night >= 7 * 60;
    });
    compare('soreness', (s) => s.soreness == null ? null : s.soreness == 0);
    compare('mood', (s) {
      final m = moodOn[day(s.at)];
      // A good mood: 7 or more out of 10.
      return m == null ? null : m >= 7;
    });
    return lines;
  }

  /// Distance per week (km) for the last [weeks] weeks, oldest first,
  /// with the Monday each starts on and the longest session that week.
  static List<(DateTime, double, double)> weeklyDistance(
    Iterable<ExerciseSession> sessions, {
    required DateTime now,
    int weeks = 8,
  }) {
    final monday = DateTime(now.year, now.month, now.day - (now.weekday - 1));
    return [
      for (var i = weeks - 1; i >= 0; i--)
        () {
          final start = DateTime(monday.year, monday.month, monday.day - 7 * i);
          final end = DateTime(start.year, start.month, start.day + 7);
          final km = [
            for (final s in sessions)
              if (!s.at.isBefore(start) && s.at.isBefore(end))
                s.distanceKm ?? 0,
          ];
          return (
            start,
            km.fold(0.0, (a, b) => a + b),
            km.fold(0.0, (a, b) => a > b ? a : b),
          );
        }(),
    ];
  }

  /// Body parts that training load can bear on.
  static const Set<String> loadParts = {
    'knee',
    'shin',
    'achilles',
    'calf',
    'hamstring',
    'thigh',
    'heel',
    'ankle',
    'hip',
    'foot',
    'leg',
    'back',
  };

  /// A pain or injury next to the training before it, described and never
  /// explained: "Shin pain started 1 day after your longest run in 4 weeks
  /// (18.0 mi)", or "... in a week with 40% more distance than the 3 weeks
  /// before". [starts] are the complaints (label, start) to look at.
  List<String> loadBeforeComplaints(
    Iterable<ExerciseSession> sessions,
    Iterable<(String, DateTime)> starts, {
    bool miles = false,
  }) {
    final distance = [
      for (final s in sessions)
        if ((s.distanceKm ?? 0) > 0) s,
    ]..sort((a, b) => a.at.compareTo(b.at));
    DateTime day(DateTime d) => DateTime(d.year, d.month, d.day);
    final lines = <String>[];
    for (final (label, start) in starts) {
      final startDay = day(start);
      // The last distance session in the 3 days before (or that day).
      final before = distance.where((s) {
        final gap = Days.between(s.at, startDay);
        return gap >= 0 && gap <= 3 && !s.at.isAfter(start);
      }).lastOrNull;
      if (before != null) {
        final month = distance.where(
          (s) =>
              !s.at.isAfter(before.at) &&
              before.at.difference(s.at).inDays < 28 &&
              s.activity == before.activity,
        );
        final longest = month.every((s) => s.distanceKm! <= before.distanceKm!);
        if (longest && month.length >= 3) {
          final gap = Days.between(before.at, startDay);
          lines.add(
            _t(
              'training.after_longest',
              args: {
                'complaint': label,
                'when': _t('training.days_after_$gap'),
                'activity': _t('training.longest_${before.activity.id}'),
                'distance': DistanceUnit.format(
                  before.distanceKm!,
                  miles: miles,
                ),
              },
            ),
          );
          continue;
        }
      }
      // The week it started against the three weeks before.
      final weeks = weeklyDistance(distance, now: start, weeks: 4);
      final earlier = weeks.take(3).map((w) => w.$2).toList();
      final average = earlier.fold(0.0, (a, b) => a + b) / 3;
      final now = weeks.last.$2;
      if (earlier.every((w) => w > 0) && now >= average * 1.3) {
        lines.add(
          _t(
            'training.after_jump',
            args: {
              'complaint': label,
              'percent': '${((now / average - 1) * 100).round()}',
            },
          ),
        );
      }
    }
    return lines;
  }

  /// Minutes per week for the last [weeks] weeks, oldest first, with the
  /// Monday each starts on.
  static List<(DateTime, int)> weeklyMinutes(
    Iterable<ExerciseSession> sessions, {
    required DateTime now,
    int weeks = 6,
  }) {
    final monday = DateTime(now.year, now.month, now.day - (now.weekday - 1));
    return [
      for (var i = weeks - 1; i >= 0; i--)
        () {
          final start = DateTime(monday.year, monday.month, monday.day - 7 * i);
          final end = DateTime(start.year, start.month, start.day + 7);
          return (
            start,
            sessions
                .where(
                  (s) =>
                      s.activity.isExercise &&
                      !s.at.isBefore(start) &&
                      s.at.isBefore(end),
                )
                .fold(0, (a, s) => a + s.minutes),
          );
        }(),
    ];
  }
}
