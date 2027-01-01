import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/services/challenges/challenge_autofill.dart';
import 'package:advice_log/services/challenges/challenge_finder.dart';
import 'package:advice_log/services/challenges/challenge_progress.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/days.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

const plan =
    'I start a modified 75 hard today and need to: 90 minutes exercise, '
    '3L water drink, 10 pages of a book read, follow a diet, '
    'write diary entry every day';

/// A named challenge with the user's own parts, entries that talk about
/// several of them, and the parts the app fills in itself.
void main() {
  final now = DateTime(2027, 1, 4, 20);

  List<Tracker> parts([String text = plan, String lang = 'en']) => [
    for (final p in ChallengeFinder.named(text, languageCode: lang)!.parts)
      if (p.on) p.idea.toTracker(now, group: '75 Hard'),
  ];

  group('the parts as written', () {
    test('a modified 75 Hard is the list the user gives', () {
      final c = ChallengeFinder.named(plan)!;
      expect((c.title, c.days, c.dayNow), ('75 Hard', 75, 1));
      expect(
        [for (final p in c.parts) (p.idea.name, p.idea.target, p.idea.unit)],
        [
          ('Exercise', 90.0, 'min'),
          ('Water', 3.0, 'L'),
          ('Pages read', 10.0, ''),
          ('Kept to my eating plan', null, ''),
          ('Diary entry', null, ''),
        ],
      );
      expect(c.parts.every((p) => p.on), isTrue);
      expect(c.parts.first.idea.auto, TrackerAuto.exercise);
      expect(c.parts.last.idea.auto, TrackerAuto.entry);
    });

    test('in Dutch', () {
      final c = ChallengeFinder.named(
        'Vandaag begonnen met 75 hard: 90 minuten bewegen, 3 liter water, '
        '10 bladzijden lezen, gezond eten en elke dag mijn dagboek',
        languageCode: 'nl',
      )!;
      expect(
        [for (final p in c.parts) p.idea.name],
        [
          'Beweging',
          'Water',
          'Bladzijden gelezen',
          'Volgens mijn eetplan',
          'Dagboek geschreven',
        ],
      );
    });

    test('hours, sets, glasses and the day it is', () {
      final c = ChallengeFinder.named(
        'Day 5 of 75 hard: 2 x 45 min workout, 8 glasses of water, no alcohol',
      )!;
      expect(c.dayNow, 5);
      expect(
        [for (final p in c.parts) (p.idea.name, p.idea.target)],
        [('Exercise', 90.0), ('Glasses of water', 8.0), ('No alcohol', null)],
      );
      final h = ChallengeFinder.named('75 soft: 1.5 hours exercise, 2L water')!;
      expect(h.parts.first.idea.target, 90);
    });

    test('one part written keeps the usual ones, calories stay out', () {
      expect(
        ChallengeFinder.named('Starting 75 Hard, 3L water')!.parts,
        hasLength(7),
      );
      expect(
        ChallengeFinder.named('75 hard: 3L water, 10 pages, 1200 calories'),
        isNull,
      );
    });
  });

  group('an entry about several parts', () {
    List<String> names(String text, {String from = plan}) => [
      for (final t in ChallengeFinder.allMentioned(parts(from), text)) t.name,
    ];

    test('the words from the request', () {
      expect(
        names(
          'been very mindful today, read through my book, drank a lot of '
          'tea and water, did some yoga',
        ),
        ['Exercise', 'Water', 'Pages read'],
      );
    });

    test('other ways to say it', () {
      expect(names('Had 2 litres of water and stuck to my diet'), [
        'Water',
        'Kept to my eating plan',
      ]);
      expect(names('Boek gelezen en veel water gedronken'), [
        'Water',
        'Pages read',
      ]);
    });

    test('symptoms and appointments are not progress', () {
      for (final text in [
        'I think I have a water infection',
        'Hot water bottle on my back helped',
        'Need to book a GP appointment',
        'Blood pressure read 130/85',
        'Headache since this morning, 6/10',
        'Skipped my run, knee hurts',
      ]) {
        expect(names(text), isEmpty, reason: text);
      }
    });

    test('litres only from litres', () {
      final water = parts()[1];
      expect(ChallengeFinder.amountFor(water, 'drank 2.5L of water'), 2.5);
      expect(ChallengeFinder.amountFor(water, 'drank 500 ml water'), 0.5);
      expect(ChallengeFinder.amountFor(water, 'water: 3 litres'), 3);
      expect(
        ChallengeFinder.amountFor(water, 'drank 2 glasses of water'),
        null,
      );
      expect(ChallengeFinder.amountFor(water, 'drank lots of water'), null);
    });
  });

  group('filled in by the app', () {
    late Directory dir;
    late TrackerRepository repo;
    var entries = <Chat>[];
    var sessions = <ExerciseSession>[];
    late Tracker exercise, diary;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('autofill');
      await Database.initForTesting(dir.path);
      repo = TrackerRepository();
      entries = [];
      sessions = [];
      final start = DateTime(2027, 1, 1);
      final made = [
        for (final p in ChallengeFinder.named(plan)!.parts)
          p.idea.toTracker(start, group: '75 Hard'),
      ];
      for (final t in made) {
        await repo.save(t);
      }
      exercise = made.first;
      diary = made.last;
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    Future<void> refresh([DateTime? at]) => withClock(
      Clock.fixed(at ?? now),
      () => ChallengeAutofill(
        repo,
        entries: () => entries,
        sessions: () => sessions,
      ).refresh(),
    );
    Chat entry(DateTime at, {String? tag}) => Chat(
      id: '$at',
      title: 'x',
      createdAt: at,
      tag: tag,
      domainId: tag == null ? null : 'general',
    );
    ExerciseSession did(DateTime at, int minutes, [Activity? a]) =>
        ExerciseSession(
          id: '$at',
          at: at,
          activity: a ?? Activity.yoga,
          minutes: minutes,
          fromHealth: true,
        );
    double? on(Tracker t, int day) =>
        repo.valueOn(t.id, day: DateTime(2027, 1, day));

    test('the diary entry and the minutes of the day', () async {
      entries = [entry(DateTime(2027, 1, 3, 9)), entry(now)];
      sessions = [
        did(DateTime(2027, 1, 4, 8), 60),
        did(DateTime(2027, 1, 4, 18), 35, Activity.walk),
        // Work is moving, not exercise; no length counts for nothing.
        did(DateTime(2027, 1, 4, 10), 200, Activity.work),
        did(DateTime(2027, 1, 3, 10), 0),
        // Before the challenge began.
        did(DateTime(2026, 12, 31, 10), 90),
      ];
      await refresh();
      expect([for (var d = 1; d <= 4; d++) on(diary, d)], [null, null, 1, 1]);
      expect(
        [for (var d = 1; d <= 4; d++) on(exercise, d)],
        [null, null, null, 95],
      );
      expect(ChallengeProgress.keeps(exercise, on(exercise, 4)), isTrue);
      expect(repo.values(), hasLength(3));
    });

    test('a question to the app is not a diary entry', () async {
      entries = [entry(now, tag: 'Data question')];
      await refresh();
      expect(on(diary, 4), isNull);
    });

    test('late watch data, and a deleted entry', () async {
      entries = [entry(now)];
      sessions = [did(DateTime(2027, 1, 4, 8), 30)];
      await refresh();
      expect(on(exercise, 4), 30);
      sessions = [did(DateTime(2027, 1, 4, 8), 90)];
      entries = [];
      await refresh();
      expect((on(exercise, 4), on(diary, 4)), (90, null));
      // The health app disconnected later: the day keeps what was done.
      sessions = [];
      await refresh(Days.add(now, 2));
      expect(on(exercise, 4), 90);
    });

    test('what the user set by hand stays', () async {
      entries = [entry(now)];
      sessions = [did(now, 30)];
      await refresh();
      await repo.setValue(exercise.id, 75, day: now);
      await repo.setValue(diary.id, null, day: now);
      sessions = [did(now, 45)];
      await refresh();
      expect((on(exercise, 4), on(diary, 4)), (75, null));
    });

    test('survives storage; the user sees it change once', () async {
      expect(repo.byId(exercise.id)!.auto, TrackerAuto.exercise);
      entries = [entry(now)];
      await refresh();
      final before = repo.changes.value;
      await refresh();
      expect(repo.changes.value, before);
      await Database.clearAllData();
      expect(Database.getSetting<Map>(TrackerRepository.autoKey), isNull);
    });
  });
}
