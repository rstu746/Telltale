import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/models/programme.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/programmes.dart';
import 'package:clock/clock.dart';

/// Where the user is in each programme they started, and which one they
/// are doing now, kept on the phone with the exercise log. A finished
/// session is logged through [ExerciseRepository], so it counts in the
/// week like any other.
class ProgrammeRepository {
  ProgrammeRepository(this._exercise);

  final ExerciseRepository _exercise;

  /// One setting: `{'active': id or null, 'progress': [...]}`. In the
  /// backup and removed with the rest of the health data.
  static const String storageKey = 'programmes';

  Map get _stored => Database.getSetting<Map>(storageKey) ?? const {};

  List<ProgrammeProgress> get _all => [
    for (final j in (_stored['progress'] as List?) ?? const [])
      ?ProgrammeProgress.fromJson(j),
  ];

  /// The programme being followed, or null.
  Programme? get activeProgramme =>
      Programmes.byId(_stored['active'] as String?);

  /// Progress in the programme being followed, or null.
  ProgrammeProgress? get active {
    final p = activeProgramme;
    return p == null ? null : progressOf(p.id);
  }

  ProgrammeProgress? progressOf(String id) =>
      _all.where((p) => p.programmeId == id).firstOrNull;

  Future<void> _write(String? active, List<ProgrammeProgress> progress) =>
      Database.setSetting(storageKey, {
        'active': active,
        'progress': [for (final p in progress) p.toJson()],
      });

  /// Follows [programme]: where the user left it, or from the start when
  /// it is new or was finished.
  Future<void> start(Programme programme) async {
    final known = progressOf(programme.id);
    final fresh = known == null || Programmes.isFinished(programme, known)
        ? ProgrammeProgress(programmeId: programme.id)
        : known;
    await save(fresh, active: programme.id);
  }

  /// Stops following a programme; its progress is kept for later.
  Future<void> stop() => _write(null, _all);

  /// Stores [progress] (repeat a week, back a week).
  Future<void> save(ProgrammeProgress progress, {String? active}) =>
      _write(active ?? _stored['active'] as String?, [
        for (final p in _all)
          if (p.programmeId != progress.programmeId) p,
        progress,
      ]);

  /// Logs today's session of the active programme as an exercise session
  /// and moves on to the next one. Returns what was logged and the
  /// progress before, for undo.
  Future<(ExerciseSession, ProgrammeProgress)?> complete({
    required String note,
  }) async {
    final programme = activeProgramme;
    final before = active;
    if (programme == null || before == null) return null;
    final session = Programmes.current(programme, before);
    if (session == null) return null;
    final now = clock.now();
    final logged = await _exercise.log(
      activity: programme.activity,
      minutes: session.minutes,
      effort: Effort.moderate,
      note: note,
      at: now,
    );
    await save(Programmes.next(programme, before, now: now));
    return (logged, before);
  }

  /// Takes back a session logged by [complete].
  Future<void> undo(ExerciseSession logged, ProgrammeProgress before) async {
    await _exercise.deleteSession(logged.id);
    await save(before);
  }
}
