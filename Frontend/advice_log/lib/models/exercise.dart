import 'package:advice_log/services/local_format.dart';
import 'package:flutter/material.dart';

/// The kinds of exercise the app knows, with their energy cost in METs
/// (Compendium of Physical Activities, moderate pace) for estimating the
/// calories of a session logged by hand.
enum Activity {
  run('run', Icons.directions_run, 9.8),
  walk('walk', Icons.directions_walk, 3.5),
  // Everyday cycling (about 16 km/h), not a race pace.
  cycle('cycle', Icons.directions_bike, 5.5),
  swim('swim', Icons.pool, 6.0),
  strength('strength', Icons.fitness_center, 3.5),
  yoga('yoga', Icons.self_improvement, 2.5),
  sport('sport', Icons.sports_tennis, 7.0),
  // Football in general (training and a casual match).
  football('football', Icons.sports_soccer, 7.0),
  // Physical work: building, bricklaying, carrying, digging (general
  // construction work, outdoors).
  work('work', Icons.construction, 4.0),
  other('other', Icons.sports, 4.0);

  const Activity(this.id, this.icon, this.met);

  final String id;
  final IconData icon;

  /// Metabolic equivalent: kcal per kg per hour.
  final double met;

  String get labelKey => 'exercise.activity.$id';

  /// The topic label of an entry about this activity ("Running"), in
  /// English; [TagLabels] translates it.
  String get tag => switch (this) {
    run => 'Running',
    walk => 'Walking',
    cycle => 'Cycling',
    swim => 'Swimming',
    strength => 'Strength training',
    yoga => 'Yoga',
    sport => 'Sport',
    football => 'Football',
    work => 'Physical work',
    other => 'Workout',
  };

  /// The fastest pace a person can keep up (minutes per km), a little
  /// beyond world records: anything faster is a mistake in the numbers.
  double get fastestPace => switch (this) {
    run => 2.5,
    walk => 5.0,
    cycle => 1.0,
    swim => 9.0,
    _ => 0,
  };

  /// The slowest pace that still counts as the activity (minutes per km):
  /// 11:20 /km (18:14 /mi) is a walk, not a run to call a personal best.
  double get slowestPace => switch (this) {
    run => 10.0,
    walk => 20.0,
    cycle => 6.0,
    swim => 50.0,
    _ => double.infinity,
  };

  /// Sport and exercise; physical work (a day of bricklaying) is moving,
  /// but does not count toward the weekly exercise minutes.
  bool get isExercise => this != work;

  /// Running, walking, cycling, swimming: distance and pace.
  bool get hasDistance => const {'run', 'walk', 'cycle', 'swim'}.contains(id);

  static Activity fromId(String? id) =>
      values.where((a) => a.id == id).firstOrNull ?? other;

  /// The activity of an Apple Health / Health Connect workout type
  /// ("RUNNING", "TRADITIONAL_STRENGTH_TRAINING").
  static Activity fromWorkoutType(String type) {
    final t = type.toUpperCase();
    if (t.contains('RUN') || t.contains('JOG')) return run;
    if (t.contains('WALK') || t.contains('HIK')) return walk;
    if (t.contains('BIK') || t.contains('CYCL')) return cycle;
    if (t.contains('SWIM')) return swim;
    if (t.contains('STRENGTH') ||
        t.contains('WEIGHT') ||
        t.contains('FUNCTIONAL') ||
        t.contains('CROSS_TRAINING') ||
        t.contains('HIGH_INTENSITY') ||
        t.contains('CORE')) {
      return strength;
    }
    if (t.contains('YOGA') || t.contains('PILATES') || t.contains('STRETCH')) {
      return yoga;
    }
    if (t.contains('SOCCER') ||
        (t.contains('FOOTBALL') && !t.contains('AMERICAN'))) {
      return football;
    }
    if (t.contains('TENNIS') ||
        t.contains('PADEL') ||
        t.contains('FOOTBALL') ||
        t.contains('BASKETBALL') ||
        t.contains('HOCKEY') ||
        t.contains('BADMINTON') ||
        t.contains('SQUASH')) {
      return sport;
    }
    return other;
  }
}

/// Kilometres or miles, as the user prefers.
class DistanceUnit {
  const DistanceUnit._();

  static const double kmPerMile = 1.609344;

  /// "9.0 km" or "5.6 mi" ("9,0 km" in Dutch).
  static String format(double km, {required bool miles, int digits = 1}) =>
      miles
      ? '${LocalFormat.decimal(km / kmPerMile, digits: digits)} mi'
      : '${LocalFormat.decimal(km, digits: digits)} km';

  /// "5:12 /km" or "8:22 /mi" from minutes per km.
  static String pace(double minPerKm, {required bool miles}) {
    final v = miles ? minPerKm * kmPerMile : minPerKm;
    var whole = v.floor();
    var seconds = ((v - whole) * 60).round();
    if (seconds == 60) {
      whole++;
      seconds = 0;
    }
    return '$whole:${seconds.toString().padLeft(2, '0')} /${miles ? 'mi' : 'km'}';
  }

  /// A distance typed in the user's unit, in km.
  static double toKm(double value, {required bool miles}) =>
      miles ? value * kmPerMile : value;

  /// A distance in km, in the user's unit.
  static double fromKm(double km, {required bool miles}) =>
      miles ? km / kmPerMile : km;
}

/// How hard a session was.
enum Effort {
  easy('easy', 0.8),
  moderate('moderate', 1.0),
  hard('hard', 1.25);

  const Effort(this.id, this.factor);

  final String id;

  /// Scales the activity's MET value.
  final double factor;

  String get labelKey => 'exercise.effort.$id';

  static Effort fromId(String? id) =>
      values.where((e) => e.id == id).firstOrNull ?? moderate;
}

/// One exercise session: logged by hand, or a workout from Apple Health /
/// Health Connect.
class ExerciseSession {
  const ExerciseSession({
    required this.id,
    required this.at,
    required this.activity,
    required this.minutes,
    this.effort = Effort.moderate,
    this.note = '',
    this.kcal,
    this.fromHealth = false,
    this.distanceKm,
    this.weightKg,
    this.reps,
    this.feel,
    this.soreness,
    this.fromJournal = false,
  });

  final String id;
  final DateTime at;
  final Activity activity;
  final int minutes;
  final Effort effort;
  final String note;

  /// Calories: estimated for a session logged by hand.
  final double? kcal;

  /// A workout read from the phone's health app (not editable here).
  final bool fromHealth;

  /// Exercise the user wrote about in the journal and did not log here:
  /// it counts in the week, and logging it replaces it.
  final bool fromJournal;

  /// Performance: how far (km), or for strength the heaviest weight (kg)
  /// and the reps of the main set.
  final double? distanceKm;
  final double? weightKg;
  final int? reps;

  /// How it felt, 1 (heavy) .. 5 (strong).
  final int? feel;

  /// Soreness before training: 0 none, 1 a bit, 2 sore.
  final int? soreness;

  /// Minutes per km, for distance sports.
  double? get paceMinPerKm =>
      distanceKm == null || distanceKm! < 0.5 || minutes <= 0
      ? null
      : minutes / distanceKm!;

  Map<String, dynamic> toJson() => {
    'id': id,
    'at': at.toIso8601String(),
    'activity': activity.id,
    'minutes': minutes,
    'effort': effort.id,
    'note': note,
    if (kcal != null) 'kcal': kcal,
    if (distanceKm != null) 'distanceKm': distanceKm,
    if (weightKg != null) 'weightKg': weightKg,
    if (reps != null) 'reps': reps,
    if (feel != null) 'feel': feel,
    if (soreness != null) 'soreness': soreness,
  };

  static ExerciseSession? fromJson(Object? json) {
    if (json is! Map) return null;
    final at = DateTime.tryParse('${json['at']}');
    final minutes = json['minutes'];
    if (at == null || minutes is! num || json['id'] is! String) return null;
    return ExerciseSession(
      id: json['id'] as String,
      at: at,
      activity: Activity.fromId(json['activity'] as String?),
      minutes: minutes.round(),
      effort: Effort.fromId(json['effort'] as String?),
      note: (json['note'] as String?) ?? '',
      kcal: (json['kcal'] as num?)?.toDouble(),
      distanceKm: (json['distanceKm'] as num?)?.toDouble(),
      weightKg: (json['weightKg'] as num?)?.toDouble(),
      reps: (json['reps'] as num?)?.round(),
      feel: (json['feel'] as num?)?.round(),
      soreness: (json['soreness'] as num?)?.round(),
    );
  }

  /// Distance sports, where pace and distance mean something.
  bool get hasDistance => activity.hasDistance;
}

/// One goal of a weekly training plan: "Run 3 times a week, 30 minutes".
class PlanGoal {
  const PlanGoal({
    required this.id,
    required this.activity,
    required this.perWeek,
    this.minutes,
  });

  final String id;
  final Activity activity;
  final int perWeek;

  /// Minutes per session; a shorter session still counts.
  final int? minutes;

  Map<String, dynamic> toJson() => {
    'id': id,
    'activity': activity.id,
    'perWeek': perWeek,
    if (minutes != null) 'minutes': minutes,
  };

  static PlanGoal? fromJson(Object? json) {
    if (json is! Map || json['id'] is! String) return null;
    final perWeek = json['perWeek'];
    if (perWeek is! num) return null;
    return PlanGoal(
      id: json['id'] as String,
      activity: Activity.fromId(json['activity'] as String?),
      perWeek: perWeek.round(),
      minutes: (json['minutes'] as num?)?.round(),
    );
  }
}
