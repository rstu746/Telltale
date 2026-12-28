import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/models/programme.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/repositories/programme_repository.dart';
import 'package:advice_log/services/backup_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/programmes.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

Map<String, dynamic> _strings(String lang) =>
    jsonDecode(File('assets/translations/$lang.json').readAsStringSync())
        as Map<String, dynamic>;

/// Every key path under [node] ("part.intervals").
Set<String> _keys(Map node, [String prefix = '']) => {
  for (final e in node.entries)
    if (e.value is Map)
      ..._keys(e.value as Map, '$prefix${e.key}.')
    else
      '$prefix${e.key}',
};

void main() {
  final runner = Programmes.startRunning;
  final walking = Programmes.walking;
  final strength = Programmes.strength;

  /// The longest run of a session, in seconds.
  int longestRun(ProgrammeSession s) => s.parts
      .whereType<TimedPart>()
      .where((p) => p.pace == Pace.run)
      .fold(0, (m, p) => p.work > m ? p.work : m);

  group('the programmes', () {
    test('start running: 9 weeks of 3, from 1-minute runs to 30 minutes', () {
      expect(runner.weeks, hasLength(9));
      expect(runner.weeks.every((w) => w.sessions.length == 3), isTrue);
      expect(runner.activity, Activity.run);

      final first = runner.at(0, 0);
      final [warmUp, intervals, coolDown] = first.parts.cast<TimedPart>();
      expect(warmUp.role, PartRole.warmUp);
      expect(coolDown.role, PartRole.coolDown);
      expect(intervals.pace, Pace.run);
      expect(
        (intervals.repeats, intervals.work, intervals.recover),
        (8, 60, 90),
      );

      // The last session: 30 minutes without stopping.
      final last = runner.weeks.last.sessions.last;
      final run = last.parts.cast<TimedPart>()[1];
      expect((run.repeats, run.work, run.recover), (1, 30 * 60, 0));

      // The longest run never gets shorter from one week to the next.
      final weekly = [
        for (final w in runner.weeks)
          w.sessions.map(longestRun).reduce((a, b) => a > b ? a : b),
      ];
      for (var i = 1; i < weekly.length; i++) {
        expect(weekly[i], greaterThanOrEqualTo(weekly[i - 1]));
      }
    });

    test('walking: 6 weeks of 5, from 10 minutes to 30 brisk', () {
      expect(walking.weeks, hasLength(6));
      expect(walking.weeks.every((w) => w.sessions.length == 5), isTrue);
      expect(walking.at(0, 0).minutes, 10);
      final last = walking.weeks.last.sessions.last.parts.single as TimedPart;
      expect((last.pace, last.work), (Pace.briskWalk, 30 * 60));
    });

    test('strength: 8 weeks of 2, every move, sets and reps build up', () {
      expect(strength.weeks, hasLength(8));
      expect(strength.weeks.every((w) => w.sessions.length == 2), isTrue);
      Set<Move> moves(ProgrammeSession s) => {
        for (final p in s.parts.whereType<MovePart>()) p.move,
      };
      expect(moves(strength.at(0, 0)), {
        Move.chairSquat,
        Move.wallPushUp,
        Move.gluteBridge,
        Move.stepUp,
        Move.plank,
        Move.birdDog,
      });
      // From the wall to the knees halfway.
      expect(moves(strength.at(7, 1)), contains(Move.kneePushUp));
      expect(moves(strength.at(7, 1)), isNot(contains(Move.wallPushUp)));

      int volume(ProgrammeSession s) => s.parts
          .whereType<MovePart>()
          .where((p) => p.move != Move.kneePushUp && p.move != Move.wallPushUp)
          .fold(0, (n, p) => n + p.sets * (p.reps ?? p.hold!));
      for (var w = 1; w < strength.weeks.length; w++) {
        expect(
          volume(strength.at(w, 0)),
          greaterThanOrEqualTo(volume(strength.at(w - 1, 0))),
        );
      }
    });

    test('every programme, move and part has words in both languages', () {
      final en = _strings('en')['programmes'] as Map<String, dynamic>;
      final nl = _strings('nl')['programmes'] as Map<String, dynamic>;
      expect(_keys(nl), _keys(en));
      for (final p in Programmes.all) {
        expect((en[p.id] as Map).keys, containsAll(['title', 'summary']));
      }
      for (final m in Move.values) {
        expect((en['move'] as Map)[m.id], containsPair('how', isNotEmpty));
      }
      final part = en['part'] as Map;
      for (final pace in Pace.values) {
        expect(en['pace_${pace.id}'], isNotNull);
        expect(part[pace.id], isNotNull);
      }
      for (final p in Programmes.all) {
        for (final w in p.weeks) {
          for (final s in w.sessions) {
            for (final t in s.parts.whereType<TimedPart>()) {
              if (t.role == PartRole.warmUp) {
                expect(part['warm_up_${t.pace.id}'], isNotNull);
              }
            }
          }
        }
      }
    });

    test('no branded or treatment words in the programme texts', () {
      for (final lang in ['en', 'nl']) {
        final text = jsonEncode(_strings(lang)['programmes']).toLowerCase();
        for (final word in ['couch', 'c25k', 'treat', 'cure', 'behandel']) {
          expect(text, isNot(contains(word)), reason: '$lang: $word');
        }
      }
    });
  });

  group('the timer', () {
    test('counts down the intervals one after the other', () {
      final first = runner.at(0, 0);
      final timeline = first.timeline;
      // Warm-up, 8 runs with a walk after each, cool-down.
      expect(timeline, hasLength(1 + 16 + 1));
      expect(timeline[1], (Pace.run, 60));
      expect(timeline[2], (Pace.easyWalk, 90));
      expect(first.timerAt(0), (0, 300));
      expect(first.timerAt(299), (0, 1));
      expect(first.timerAt(300), (1, 60));
      expect(first.timerAt(370), (2, 80));
      expect(first.timerAt(first.minutes * 60), isNull);
      expect(first.minutes, 5 + 20 + 5);
    });

    test('a strength session has no timer', () {
      expect(strength.at(0, 0).hasTimer, isFalse);
    });
  });

  group('moving through a programme', () {
    final now = DateTime(2026, 12, 3, 18);
    const start = ProgrammeProgress(programmeId: 'start_running');

    test('session by session, then the next week, then finished', () {
      var p = start;
      p = Programmes.next(runner, p, now: now);
      expect((p.week, p.session), (0, 1));
      expect(p.lastDone, now);
      p = Programmes.next(runner, p, now: now);
      p = Programmes.next(runner, p, now: now);
      expect((p.week, p.session), (1, 0));
      for (var i = 0; i < 3 * 8; i++) {
        p = Programmes.next(runner, p, now: now);
      }
      expect(Programmes.isFinished(runner, p), isTrue);
      expect(Programmes.current(runner, p), isNull);
      // Nothing after the end.
      expect(Programmes.next(runner, p, now: now).week, p.week);
    });

    test('repeat a week or go back one', () {
      const p = ProgrammeProgress(
        programmeId: 'start_running',
        week: 2,
        session: 2,
      );
      final again = Programmes.repeatWeek(runner, p);
      expect((again.week, again.session), (2, 0));
      final back = Programmes.backWeek(runner, p);
      expect((back.week, back.session), (1, 0));
      // Not before the first week.
      final first = Programmes.backWeek(runner, start);
      expect((first.week, first.session), (0, 0));
      // The last week again once finished.
      final done = Programmes.repeatWeek(
        runner,
        const ProgrammeProgress(programmeId: 'start_running', week: 9),
      );
      expect((done.week, done.session), (8, 0));
    });

    test('a day off between runs, none between walks', () {
      final ran = start.copyWith(lastDone: DateTime(2026, 12, 3, 8));
      expect(
        Programmes.restUntil(runner, ran, now: now),
        DateTime(2026, 12, 5),
      );
      expect(
        Programmes.restUntil(runner, ran, now: DateTime(2026, 12, 5, 7)),
        isNull,
      );
      final walked = ProgrammeProgress(
        programmeId: 'walking',
        lastDone: DateTime(2026, 12, 2, 20),
      );
      expect(Programmes.restUntil(walking, walked, now: now), isNull);
      expect(Programmes.restUntil(runner, start, now: now), isNull);
    });
  });

  group('pain and alarms', () {
    ProgrammeStatus status(
      Programme p, {
      bool alarm = false,
      bool fresh = false,
      bool legs = false,
    }) => Programmes.status(
      p,
      alarm: alarm,
      freshInjury: fresh,
      painInLegs: legs,
    );

    test('an alarm or a fresh sprain pauses every programme', () {
      for (final p in Programmes.all) {
        expect(status(p, alarm: true), ProgrammeStatus.paused);
        expect(status(p, fresh: true, legs: true), ProgrammeStatus.paused);
      }
    });

    test('leg, hip or foot pain pauses: no alternative session', () {
      for (final p in Programmes.all) {
        expect(status(p, legs: true), ProgrammeStatus.paused);
      }
      expect(status(runner), ProgrammeStatus.ready);
    });
  });

  group('stored progress', () {
    late Directory dir;
    late ExerciseRepository exercise;
    late ProgrammeRepository repo;
    final thursday = DateTime(2026, 11, 26, 18);

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('healthlog_programmes');
      await Database.initForTesting(dir.path);
      exercise = ExerciseRepository();
      repo = ProgrammeRepository(exercise);
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    test('a finished session is logged and counts in the week', () async {
      await repo.start(runner);
      expect(repo.activeProgramme, runner);
      expect(repo.active!.week, 0);

      final result = await withClock(
        Clock.fixed(thursday),
        () => repo.complete(note: 'Start running: week 1, session 1'),
      );
      final (logged, before) = result!;
      expect(logged.activity, Activity.run);
      expect(logged.minutes, 30);
      expect(logged.note, 'Start running: week 1, session 1');
      expect(before.session, 0);
      expect((repo.active!.week, repo.active!.session), (0, 1));
      expect(repo.active!.lastDone, thursday);

      final week = exercise.week(now: thursday);
      expect(week.sessions.single.id, logged.id);
      expect(week.minutes, 30);

      // Undo takes both back.
      await repo.undo(logged, before);
      expect(exercise.loggedSessions, isEmpty);
      expect(repo.active!.session, 0);
    });

    test('progress is kept when stopping, and resumed', () async {
      await repo.start(walking);
      await repo.save(
        const ProgrammeProgress(programmeId: 'walking', week: 3, session: 1),
      );
      await repo.stop();
      expect(repo.active, isNull);
      await repo.start(runner);
      await repo.start(walking);
      expect((repo.active!.week, repo.active!.session), (3, 1));
      // A finished programme starts again from the beginning.
      await repo.save(const ProgrammeProgress(programmeId: 'walking', week: 6));
      await repo.start(walking);
      expect(repo.active!.week, 0);
      expect(repo.progressOf('start_running'), isNotNull);
    });

    test(
      'progress is in the backup and removed with the health data',
      () async {
        await repo.start(runner);
        await repo.save(
          const ProgrammeProgress(
            programmeId: 'start_running',
            week: 4,
            session: 2,
          ),
        );
        final backups = BackupService(iterations: 1000);
        final bytes = await backups.createBackup('correct horse');

        await Database.clearAllData();
        expect(repo.active, isNull);
        expect(repo.progressOf('start_running'), isNull);

        await backups.restore(bytes, 'correct horse');
        expect(repo.activeProgramme, runner);
        expect((repo.active!.week, repo.active!.session), (4, 2));
      },
    );
  });
}
