import 'dart:math';
import 'dart:ui' show PlatformDispatcher;

import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/services/database.dart';
import 'package:clock/clock.dart';

/// A week of exercise: what was done, the calories and how the plan went.
class ExerciseWeek {
  const ExerciseWeek({
    required this.start,
    required this.sessions,
    required this.minutes,
    required this.activeKcal,
    required this.kcalEstimated,
    required this.steps,
    required this.progress,
    this.distanceKm = 0,
    this.longestKm = 0,
    this.workMinutes = 0,
  });

  /// Monday of the week.
  final DateTime start;

  /// Newest first.
  final List<ExerciseSession> sessions;

  /// Exercise minutes (toward the 150 a week); physical work apart.
  final int minutes;
  final int workMinutes;

  /// Active calories: from the phone's health app when it has them,
  /// otherwise estimated from the sessions logged here.
  final double? activeKcal;
  final bool kcalEstimated;

  /// Average steps a day (health app), or null.
  final double? steps;

  /// Per plan goal: sessions done this week.
  final Map<String, int> progress;

  /// Running, walking, cycling and swimming distance this week, and the
  /// longest single session.
  final double distanceKm;
  final double longestKm;
}

/// Exercise logged by hand and the weekly training plan, kept on the phone
/// next to the journal. Workouts from Apple Health / Health Connect are read
/// from the imported daily data, never copied here.
class ExerciseRepository {
  ExerciseRepository({
    List<DailyMetrics> Function()? healthDays,
    List<ExerciseSession> Function()? journalSessions,
    this.onChanged,
  }) : _healthDays = healthDays ?? (() => const []),
       _journal = journalSessions ?? (() => const []);

  final List<DailyMetrics> Function() _healthDays;

  /// Exercise the user wrote about in the journal ([JournalExercise]).
  final List<ExerciseSession> Function() _journal;

  /// Called after a session is logged, deleted or put back.
  final void Function()? onChanged;

  static const String _sessionsKey = 'exerciseSessions';
  static const String _planKey = 'trainingPlan';
  static const String _caloriesKey = 'showCalories';

  /// Whether calories are shown at all (on Exercise and Insights). Some
  /// people are better off without them, for example while recovering
  /// from an eating disorder.
  static bool get showCalories =>
      Database.getSetting<bool>(_caloriesKey) ?? true;

  static Future<void> setShowCalories(bool on) =>
      Database.setSetting(_caloriesKey, on);

  static const String _milesKey = 'distanceMiles';

  /// Distances in miles rather than km: the user's choice, or miles on a
  /// phone set to the UK or the US.
  static bool get miles =>
      Database.getSetting<bool>(_milesKey) ??
      const {
        'GB',
        'US',
      }.contains(PlatformDispatcher.instance.locale.countryCode);

  static Future<void> setMiles(bool on) => Database.setSetting(_milesKey, on);

  static const String _alarmCheckedKey = 'exerciseAlarmChecked';

  /// The alarm entry the user said a doctor has checked (its time).
  static DateTime? get alarmChecked =>
      DateTime.tryParse(Database.getSetting<String>(_alarmCheckedKey) ?? '');

  static Future<void> setAlarmChecked(DateTime alarm) =>
      Database.setSetting(_alarmCheckedKey, alarm.toIso8601String());

  /// Body weight for estimates when none is known (kg).
  static const double defaultWeightKg = 70;

  List<ExerciseSession> get loggedSessions => [
    for (final j in Database.getSetting<List>(_sessionsKey) ?? const [])
      ?ExerciseSession.fromJson(j),
  ]..sort((a, b) => b.at.compareTo(a.at));

  List<PlanGoal> get plan => [
    for (final j in Database.getSetting<List>(_planKey) ?? const [])
      ?PlanGoal.fromJson(j),
  ];

  String _id() =>
      '${clock.now().microsecondsSinceEpoch}${Random().nextInt(1000)}';

  /// Logs a session; its calories are estimated from the activity, effort,
  /// length and the latest weight from the health app.
  Future<ExerciseSession> log({
    required Activity activity,
    required int minutes,
    Effort effort = Effort.moderate,
    String note = '',
    DateTime? at,
    double? distanceKm,
    double? liftKg,
    int? reps,
    int? feel,
    int? soreness,
  }) async {
    final session = ExerciseSession(
      id: _id(),
      at: at ?? clock.now(),
      activity: activity,
      minutes: minutes,
      effort: effort,
      note: note.trim(),
      kcal: estimateKcal(activity, minutes, effort, weightKg),
      distanceKm: distanceKm,
      weightKg: liftKg,
      reps: reps,
      feel: feel,
      soreness: soreness,
    );
    await Database.setSetting(_sessionsKey, [
      for (final s in [session, ...loggedSessions]) s.toJson(),
    ]);
    onChanged?.call();
    return session;
  }

  /// Puts a deleted session back (undo).
  Future<void> restore(ExerciseSession session) async {
    if (session.fromJournal) {
      await Database.setSetting(_hiddenKey, [
        for (final id in _hidden)
          if (id != session.id) id,
      ]);
    } else {
      await Database.setSetting(_sessionsKey, [
        for (final s in [session, ...loggedSessions]) s.toJson(),
      ]);
    }
    onChanged?.call();
  }

  Future<void> deleteSession(String id) async {
    // Exercise read from the journal is hidden, not deleted: the entry
    // stays as written.
    if (id.startsWith('journal-')) {
      await Database.setSetting(_hiddenKey, [..._hidden, id]);
    } else {
      await Database.setSetting(_sessionsKey, [
        for (final s in loggedSessions)
          if (s.id != id) s.toJson(),
      ]);
    }
    onChanged?.call();
  }

  static const String _hiddenKey = 'exerciseJournalHidden';

  Set<String> get _hidden => {
    for (final id in Database.getSetting<List>(_hiddenKey) ?? const []) '$id',
  };

  Future<void> saveGoal({
    String? id,
    required Activity activity,
    required int perWeek,
    int? minutes,
  }) async {
    final goal = PlanGoal(
      id: id ?? _id(),
      activity: activity,
      perWeek: perWeek,
      minutes: minutes,
    );
    final goals = plan;
    final i = goals.indexWhere((g) => g.id == goal.id);
    if (i < 0) {
      goals.add(goal);
    } else {
      goals[i] = goal;
    }
    await Database.setSetting(_planKey, [for (final g in goals) g.toJson()]);
  }

  Future<void> deleteGoal(String id) => Database.setSetting(_planKey, [
    for (final g in plan)
      if (g.id != id) g.toJson(),
  ]);

  /// The latest weight from the health app, or null.
  double? get knownWeightKg {
    final days = _healthDays().toList()..sort((a, b) => b.day.compareTo(a.day));
    return days.map((d) => d.weightKg).whereType<double>().firstOrNull;
  }

  /// The weight used for estimates: the health app's, or [defaultWeightKg].
  double get weightKg => knownWeightKg ?? defaultWeightKg;

  /// Active calories of a session, rounded to 10: (MET x effort - 1) x
  /// weight (kg) x hours. The 1 is what the body burns at rest anyway, so
  /// the number matches the health app's "active" calories rather than the
  /// total.
  static double estimateKcal(
    Activity activity,
    int minutes,
    Effort effort,
    double weightKg,
  ) {
    final active = (activity.met * effort.factor - 1).clamp(0.5, 20.0);
    return (active * weightKg * minutes / 60 / 10).round() * 10.0;
  }

  /// Workouts from the health app as sessions, with how far they went
  /// when the health app knows.
  List<ExerciseSession> healthSessions() => [
    for (final d in _healthDays())
      for (final (i, w) in d.workoutDetails.indexed)
        if (w.minutes > 0)
          ExerciseSession(
            id: 'health-${d.day}-$i',
            at: DateTime.parse(d.day).add(const Duration(hours: 12)),
            activity: Activity.fromWorkoutType(w.type),
            minutes: w.minutes,
            distanceKm: w.km,
            fromHealth: true,
          ),
  ];

  /// Every session, newest first. A session logged here that the health
  /// app also recorded (same activity, same day) counts once: the health
  /// app's, with the note from here. Exercise written about in the journal
  /// counts when neither has it.
  List<ExerciseSession> allSessions() {
    final health = healthSessions();
    String day(DateTime d) => '${d.year}-${d.month}-${d.day}';
    final recorded = {for (final h in health) '${day(h.at)}|${h.activity.id}'};
    final logged = [
      for (final s in loggedSessions)
        if (!recorded.contains('${day(s.at)}|${s.activity.id}')) s,
    ];
    final notes = {
      for (final s in loggedSessions)
        if (s.note.isNotEmpty) '${day(s.at)}|${s.activity.id}': s.note,
    };
    final known = {
      ...recorded,
      for (final s in loggedSessions) '${day(s.at)}|${s.activity.id}',
      // A run the health app recorded is the walk the journal speaks of
      // that day: in Dutch "rondje gelopen" and "even gaan lopen" are
      // said of runs as often as of walks.
      for (final h in health)
        if (h.activity == Activity.run) '${day(h.at)}|${Activity.walk.id}',
    };
    final journal = _journal();
    // The health app knows how long, the journal may say how far.
    final minutes = {
      for (final h in health) '${day(h.at)}|${h.activity.id}': h.minutes,
    };
    // What the health app measured wins over what was written.
    final written = {
      for (final j in journal)
        if (j.distanceKm case final km?)
          if ((minutes['${day(j.at)}|${j.activity.id}'] ?? 0) / km >=
              j.activity.fastestPace)
            '${day(j.at)}|${j.activity.id}': km,
    };
    return [
      ...logged,
      for (final h in health)
        if (notes['${day(h.at)}|${h.activity.id}'] != null ||
            written['${day(h.at)}|${h.activity.id}'] != null)
          ExerciseSession(
            id: h.id,
            at: h.at,
            activity: h.activity,
            minutes: h.minutes,
            note: notes['${day(h.at)}|${h.activity.id}'] ?? '',
            distanceKm:
                h.distanceKm ?? written['${day(h.at)}|${h.activity.id}'],
            fromHealth: true,
          )
        else
          h,
      for (final j in journal)
        if (!known.contains('${day(j.at)}|${j.activity.id}') &&
            !_hidden.contains(j.id))
          j,
    ]..sort((a, b) => b.at.compareTo(a.at));
  }

  /// What the user does often (the same activity and length at least
  /// twice in the last 30 days), most often first, for logging it again
  /// with one tap: "Walk · 30 min".
  List<(Activity, int)> routines({DateTime? now, int max = 3}) {
    final since = (now ?? clock.now()).subtract(const Duration(days: 30));
    final counts = <(Activity, int), int>{};
    for (final s in allSessions()) {
      if (s.fromHealth || s.minutes < 5 || s.at.isBefore(since)) continue;
      final key = (s.activity, (s.minutes / 5).round() * 5);
      counts[key] = (counts[key] ?? 0) + 1;
    }
    final often = counts.entries.where((e) => e.value >= 2).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [for (final e in often.take(max)) e.key];
  }

  /// Whether [s] counts toward [goal]: the activity, and at least two
  /// thirds of the goal's minutes (a 5-minute walk is not a 30-minute one).
  static bool countsToward(ExerciseSession s, PlanGoal goal) =>
      s.activity == goal.activity &&
      (goal.minutes == null || s.minutes * 3 >= goal.minutes! * 2);

  static DateTime mondayOf(DateTime d) {
    return DateTime(d.year, d.month, d.day - (d.weekday - DateTime.monday));
  }

  /// This week (Monday to Sunday) as of [now].
  ExerciseWeek week({DateTime? now}) {
    final start = mondayOf(now ?? clock.now());
    // By the calendar: the week the clocks change has 167 or 169 hours.
    final end = DateTime(start.year, start.month, start.day + 7);
    bool inWeek(DateTime at) => !at.isBefore(start) && at.isBefore(end);
    final sessions = [
      for (final s in allSessions())
        if (inWeek(s.at)) s,
    ];
    final days = [
      for (final d in _healthDays())
        if (inWeek(DateTime.parse(d.day))) d,
    ];
    final healthKcal = days
        .map((d) => d.activeEnergyKcal)
        .whereType<double>()
        .toList();
    final estimated = sessions
        .where((s) => !s.fromHealth)
        .map((s) => s.kcal)
        .whereType<double>()
        .toList();
    final steps = days.map((d) => d.steps).whereType<int>().toList();
    return ExerciseWeek(
      start: start,
      sessions: sessions,
      minutes: sessions
          .where((s) => s.activity.isExercise)
          .fold(0, (a, s) => a + s.minutes),
      workMinutes: sessions
          .where((s) => !s.activity.isExercise)
          .fold(0, (a, s) => a + s.minutes),
      activeKcal: healthKcal.isNotEmpty
          ? healthKcal.reduce((a, b) => a + b)
          : estimated.isEmpty
          ? null
          : estimated.reduce((a, b) => a + b),
      kcalEstimated: healthKcal.isEmpty && estimated.isNotEmpty,
      steps: steps.isEmpty
          ? null
          : steps.reduce((a, b) => a + b) / steps.length,
      progress: {
        for (final g in plan)
          g.id: sessions.where((s) => countsToward(s, g)).length,
      },
      distanceKm: sessions.fold(0.0, (a, s) => a + (s.distanceKm ?? 0)),
      longestKm: sessions.fold(0.0, (a, s) => max(a, s.distanceKm ?? 0)),
    );
  }
}
