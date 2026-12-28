import 'package:advice_log/models/exercise.dart';

/// How a timed part of a session is done.
enum Pace {
  easyWalk('easy'),
  briskWalk('brisk'),
  run('run'),
  // On the spot, before a strength session.
  march('march');

  const Pace(this.id);

  final String id;

  /// "Run", "Easy walk": in large text on the timer.
  String get labelKey => 'programmes.pace_$id';
}

/// A bodyweight exercise of the strength programme. Its name and a
/// one-line description of how to do it are under `programmes.move`.
enum Move {
  chairSquat('chair_squat'),
  wallPushUp('wall_push_up'),
  kneePushUp('knee_push_up'),
  gluteBridge('glute_bridge'),
  stepUp('step_up'),
  plank('plank'),
  birdDog('bird_dog');

  const Move(this.id);

  final String id;

  String get nameKey => 'programmes.move.$id.name';
  String get howKey => 'programmes.move.$id.how';
}

/// One line of a session: something timed, or a strength exercise.
sealed class SessionPart {
  const SessionPart();

  /// How long it takes, roughly (seconds).
  int get seconds;
}

/// Walking or running: once for [seconds], or [repeats] times with
/// [recover] seconds of walking after each ("8 × run 1 min, walk 90 s").
class TimedPart extends SessionPart {
  const TimedPart(
    this.pace,
    this.work, {
    this.repeats = 1,
    this.recover = 0,
    this.role = PartRole.main,
  });

  final Pace pace;

  /// Seconds of [pace] each time.
  final int work;
  final int repeats;

  /// Seconds of walking after each one.
  final int recover;

  final PartRole role;

  bool get isIntervals => repeats > 1 && recover > 0;

  @override
  int get seconds => repeats * (work + recover);
}

/// The warm-up, the session itself, or the cool-down.
enum PartRole { warmUp, main, coolDown }

/// A strength exercise: [sets] of [reps], or of a hold of [hold] seconds.
class MovePart extends SessionPart {
  const MovePart(this.move, {required this.sets, this.reps, this.hold})
    : assert((reps == null) != (hold == null));

  final Move move;
  final int sets;
  final int? reps;
  final int? hold;

  /// Reps are counted on each side (step-ups, bird-dog).
  bool get eachSide => move == Move.stepUp || move == Move.birdDog;

  // About 3 seconds a rep (twice for each side), and a minute's rest
  // between sets.
  @override
  int get seconds =>
      sets * (hold ?? (reps! * 3 * (eachSide ? 2 : 1))) + (sets - 1) * 60;
}

/// What to do today: the parts in order.
class ProgrammeSession {
  const ProgrammeSession(this.parts);

  final List<SessionPart> parts;

  /// How long it takes, in whole minutes, as it is logged.
  int get minutes =>
      (parts.fold(0, (s, p) => s + p.seconds) / 60).round().clamp(1, 600);

  /// The timed parts one after the other, intervals spelled out: what the
  /// timer counts down. Empty for a strength session, which goes by sets
  /// and reps.
  List<(Pace, int)> get timeline => [
    if (!parts.any((p) => p is MovePart))
      for (final p in parts.whereType<TimedPart>())
        for (var i = 0; i < p.repeats; i++) ...[
          (p.pace, p.work),
          if (p.recover > 0) (Pace.easyWalk, p.recover),
        ],
  ];

  bool get hasTimer => timeline.isNotEmpty;

  /// Where the timer is after [elapsed] seconds: the index in [timeline]
  /// and the seconds left of it, or null when it has run out.
  (int, int)? timerAt(int elapsed) {
    var end = 0;
    for (final (i, (_, seconds)) in timeline.indexed) {
      end += seconds;
      if (elapsed < end) return (i, end - elapsed);
    }
    return null;
  }
}

/// A week of a programme.
class ProgrammeWeek {
  const ProgrammeWeek(this.sessions);

  final List<ProgrammeSession> sessions;
}

/// A week-by-week programme on the Exercise tab. Its title and summary are
/// under `programmes.<id>`.
class Programme {
  const Programme({
    required this.id,
    required this.activity,
    required this.weeks,
    required this.restDays,
  });

  final String id;

  /// What a finished session is logged as.
  final Activity activity;

  final List<ProgrammeWeek> weeks;

  /// Days off between sessions: a day between runs or strength sessions.
  final int restDays;

  int get sessionsPerWeek => weeks.first.sessions.length;

  int get totalSessions => weeks.fold(0, (n, w) => n + w.sessions.length);

  String get titleKey => 'programmes.$id.title';
  String get summaryKey => 'programmes.$id.summary';

  /// The session at [week] and [session] (both from 0).
  ProgrammeSession at(int week, int session) => weeks[week].sessions[session];
}

/// Where the user is in a programme. [week] and [session] count from 0;
/// [week] equal to the number of weeks means it is finished.
class ProgrammeProgress {
  const ProgrammeProgress({
    required this.programmeId,
    this.week = 0,
    this.session = 0,
    this.lastDone,
  });

  final String programmeId;
  final int week;
  final int session;

  /// When the last session of the programme was done.
  final DateTime? lastDone;

  ProgrammeProgress copyWith({int? week, int? session, DateTime? lastDone}) =>
      ProgrammeProgress(
        programmeId: programmeId,
        week: week ?? this.week,
        session: session ?? this.session,
        lastDone: lastDone ?? this.lastDone,
      );

  Map<String, dynamic> toJson() => {
    'id': programmeId,
    'week': week,
    'session': session,
    if (lastDone != null) 'lastDone': lastDone!.toIso8601String(),
  };

  static ProgrammeProgress? fromJson(Object? json) {
    if (json is! Map || json['id'] is! String) return null;
    return ProgrammeProgress(
      programmeId: json['id'] as String,
      week: (json['week'] as num?)?.round() ?? 0,
      session: (json['session'] as num?)?.round() ?? 0,
      lastDone: DateTime.tryParse('${json['lastDone']}'),
    );
  }
}
