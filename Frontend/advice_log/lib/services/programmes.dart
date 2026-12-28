import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/models/programme.dart';
import 'package:advice_log/services/days.dart';

/// Whether today's session can go ahead.
enum ProgrammeStatus {
  /// As planned.
  ready,

  /// After an alarm, a fresh sprain or strain, or pain in a leg, hip or
  /// foot: the GP or a physio says when to restart, not the app.
  paused,
}

/// The three week-by-week programmes, and how a user moves through one.
/// Written for this app; general beginner build-ups, not tailored advice.
class Programmes {
  const Programmes._();

  static final List<Programme> all = [startRunning, walking, strength];

  static Programme? byId(String? id) =>
      all.where((p) => p.id == id).firstOrNull;

  // ------------------------------------------------------- start running

  static const _warmUp = TimedPart(
    Pace.briskWalk,
    5 * 60,
    role: PartRole.warmUp,
  );
  static const _coolDown = TimedPart(
    Pace.easyWalk,
    5 * 60,
    role: PartRole.coolDown,
  );

  /// A running session: warm-up walk, [repeats] × run [run] seconds with
  /// [walk] seconds of walking after each (none: one run), cool-down.
  static ProgrammeSession _run(int repeats, int run, [int walk = 0]) =>
      ProgrammeSession([
        _warmUp,
        TimedPart(Pace.run, run, repeats: repeats, recover: walk),
        _coolDown,
      ]);

  static ProgrammeWeek _same(ProgrammeSession s, int times) =>
      ProgrammeWeek(List.filled(times, s));

  /// Nine weeks, three sessions a week: from a minute of running at a time
  /// to 30 minutes without stopping.
  static final Programme startRunning = Programme(
    id: 'start_running',
    activity: Activity.run,
    restDays: 1,
    weeks: [
      _same(_run(8, 60, 90), 3),
      _same(_run(6, 90, 120), 3),
      _same(_run(6, 120, 90), 3),
      ProgrammeWeek([_run(5, 180, 90), _run(5, 180, 90), _run(4, 240, 90)]),
      ProgrammeWeek([_run(4, 300, 90), _run(3, 420, 90), _run(2, 600, 120)]),
      ProgrammeWeek([_run(2, 720, 120), _run(2, 780, 90), _run(1, 1200)]),
      ProgrammeWeek([_run(1, 1320), _run(1, 1500), _run(1, 1500)]),
      ProgrammeWeek([_run(1, 1500), _run(1, 1680), _run(1, 1680)]),
      ProgrammeWeek([_run(1, 1680), _run(1, 1800), _run(1, 1800)]),
    ],
  );

  // ----------------------------------------------------------- walking

  static ProgrammeSession _walk(int easy, [int brisk = 0]) => ProgrammeSession([
    if (brisk == 0)
      TimedPart(Pace.easyWalk, easy * 60)
    else ...[
      if (easy > 0) TimedPart(Pace.easyWalk, easy * 60, role: PartRole.warmUp),
      TimedPart(Pace.briskWalk, brisk * 60),
      if (easy > 0)
        TimedPart(Pace.easyWalk, easy * 60, role: PartRole.coolDown),
    ],
  ]);

  /// Six weeks, five walks a week, for after a long break or an illness:
  /// from 10 minutes at an easy pace to 30 minutes brisk.
  static final Programme walking = Programme(
    id: 'walking',
    activity: Activity.walk,
    restDays: 0,
    weeks: [
      _same(_walk(10), 5),
      _same(_walk(15), 5),
      _same(_walk(5, 10), 5),
      _same(_walk(5, 15), 5),
      _same(_walk(5, 20), 5),
      _same(_walk(0, 30), 5),
    ],
  );

  // ---------------------------------------------------------- strength

  static const _strengthWarmUp = TimedPart(
    Pace.march,
    3 * 60,
    role: PartRole.warmUp,
  );
  static const _strengthCoolDown = TimedPart(
    Pace.easyWalk,
    3 * 60,
    role: PartRole.coolDown,
  );

  /// A strength session: every move for [sets] sets, with these reps (and
  /// a plank of [plank] seconds). Push-ups go from the wall to the knees in
  /// week 5.
  static ProgrammeSession _strength({
    required int sets,
    required int squat,
    required int push,
    bool knees = false,
    required int bridge,
    required int step,
    required int plank,
    required int birdDog,
  }) => ProgrammeSession([
    _strengthWarmUp,
    MovePart(Move.chairSquat, sets: sets, reps: squat),
    MovePart(knees ? Move.kneePushUp : Move.wallPushUp, sets: sets, reps: push),
    MovePart(Move.gluteBridge, sets: sets, reps: bridge),
    MovePart(Move.stepUp, sets: sets, reps: step),
    MovePart(Move.plank, sets: sets, hold: plank),
    MovePart(Move.birdDog, sets: sets, reps: birdDog),
    _strengthCoolDown,
  ]);

  /// Eight weeks, two sessions a week, body weight only.
  static final Programme strength = Programme(
    id: 'strength',
    activity: Activity.strength,
    restDays: 1,
    weeks: [
      for (final s in [
        _strength(
          sets: 2,
          squat: 8,
          push: 8,
          bridge: 8,
          step: 6,
          plank: 15,
          birdDog: 5,
        ),
        _strength(
          sets: 2,
          squat: 10,
          push: 10,
          bridge: 10,
          step: 8,
          plank: 20,
          birdDog: 6,
        ),
        _strength(
          sets: 2,
          squat: 12,
          push: 12,
          bridge: 12,
          step: 10,
          plank: 25,
          birdDog: 8,
        ),
        _strength(
          sets: 3,
          squat: 10,
          push: 10,
          bridge: 12,
          step: 10,
          plank: 25,
          birdDog: 8,
        ),
        _strength(
          sets: 3,
          squat: 12,
          push: 6,
          knees: true,
          bridge: 15,
          step: 10,
          plank: 30,
          birdDog: 8,
        ),
        _strength(
          sets: 3,
          squat: 12,
          push: 8,
          knees: true,
          bridge: 15,
          step: 12,
          plank: 35,
          birdDog: 10,
        ),
        _strength(
          sets: 3,
          squat: 15,
          push: 10,
          knees: true,
          bridge: 15,
          step: 12,
          plank: 40,
          birdDog: 10,
        ),
        _strength(
          sets: 3,
          squat: 15,
          push: 12,
          knees: true,
          bridge: 20,
          step: 15,
          plank: 45,
          birdDog: 12,
        ),
      ])
        _same(s, 2),
    ],
  );

  // -------------------------------------------------------- progression

  static bool isFinished(Programme p, ProgrammeProgress progress) =>
      progress.week >= p.weeks.length;

  /// Today's session, or null once the programme is finished.
  static ProgrammeSession? current(Programme p, ProgrammeProgress progress) =>
      isFinished(p, progress) ? null : p.at(progress.week, progress.session);

  /// After a session is done: the next one, the next week after the last
  /// session of a week.
  static ProgrammeProgress next(
    Programme p,
    ProgrammeProgress progress, {
    required DateTime now,
  }) {
    if (isFinished(p, progress)) return progress;
    final lastOfWeek =
        progress.session + 1 >= p.weeks[progress.week].sessions.length;
    return progress.copyWith(
      week: lastOfWeek ? progress.week + 1 : progress.week,
      session: lastOfWeek ? 0 : progress.session + 1,
      lastDone: now,
    );
  }

  /// This week again from its first session (also the last week once the
  /// programme is finished).
  static ProgrammeProgress repeatWeek(
    Programme p,
    ProgrammeProgress progress,
  ) => progress.copyWith(
    week: progress.week.clamp(0, p.weeks.length - 1),
    session: 0,
  );

  /// The week before, from its first session.
  static ProgrammeProgress backWeek(Programme p, ProgrammeProgress progress) =>
      progress.copyWith(
        week: (progress.week - 1).clamp(0, p.weeks.length - 1),
        session: 0,
      );

  /// The day the next session is best done: after [Programme.restDays]
  /// days off. Null when it can be today.
  static DateTime? restUntil(
    Programme p,
    ProgrammeProgress progress, {
    required DateTime now,
  }) {
    final last = progress.lastDone;
    if (last == null) return null;
    final next = Days.add(last, p.restDays + 1);
    return next.isAfter(Days.start(now)) ? next : null;
  }

  /// Whether today's session can go ahead, from what the Exercise tab
  /// already knows from the journal: an alarm, a fresh sprain or pain in a
  /// leg, hip or foot pauses it. No alternative session: what to do
  /// instead is for the GP or a physio.
  static ProgrammeStatus status(
    Programme p, {
    required bool alarm,
    required bool freshInjury,
    required bool painInLegs,
  }) => alarm || freshInjury || painInLegs
      ? ProgrammeStatus.paused
      : ProgrammeStatus.ready;
}
