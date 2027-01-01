import 'dart:io';

import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/services/challenges/challenge_finder.dart';
import 'package:advice_log/services/challenges/challenge_progress.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

/// Challenges from what the user writes: found by rules (and the model),
/// never for medicines, fasting, weight loss or calories, and tracked day
/// by day.
void main() {
  final now = DateTime(2026, 12, 20, 9);

  ChallengeIdea? find(String text, {String lang = 'en'}) =>
      ChallengeFinder.rules(text, now: now, languageCode: lang);

  group('found by rules', () {
    final cases = <String, (String, TrackerKind, int, double?, String)>{
      'Starting a 30 day no sugar challenge today': (
        'No sugar',
        TrackerKind.yesNo,
        30,
        null,
        '',
      ),
      'Going to cut out alcohol for two weeks': (
        'No alcohol',
        TrackerKind.yesNo,
        14,
        null,
        '',
      ),
      'Doing dry january this year': (
        'No alcohol',
        TrackerKind.yesNo,
        31,
        null,
        '',
      ),
      "I'm going to walk 10,000 steps every day this month": (
        'Steps',
        TrackerKind.number,
        30,
        10000,
        'steps',
      ),
      'Challenge: 10k steps a day for 3 weeks': (
        'Steps',
        TrackerKind.number,
        21,
        10000,
        'steps',
      ),
      'From today I want to drink 8 glasses of water every day': (
        'Glasses of water',
        TrackerKind.count,
        30,
        8,
        '',
      ),
      '30 day challenge: 50 squats every day': (
        'Squats',
        TrackerKind.count,
        30,
        50,
        '',
      ),
      'Going to do 20 minutes of yoga every day for a month': (
        'Yoga',
        TrackerKind.number,
        30,
        20,
        'min',
      ),
      'Trying to be in bed by 10:30 every day for 21 days': (
        'In bed by 10:30',
        TrackerKind.yesNo,
        21,
        null,
        '',
      ),
      'Plan to walk every day for the next 2 weeks': (
        'Walk',
        TrackerKind.yesNo,
        14,
        null,
        '',
      ),
      'Starting a no social media challenge for 7 days': (
        'No social media',
        TrackerKind.yesNo,
        7,
        null,
        '',
      ),
      'Stoptober starts now': ('No smoking', TrackerKind.yesNo, 31, null, ''),
    };
    cases.forEach((text, want) {
      test(text, () {
        final idea = find(text);
        expect(idea, isNotNull, reason: text);
        expect(idea!.name, want.$1);
        expect(idea.kind, want.$2);
        expect(idea.days, want.$3);
        expect(idea.target, want.$4);
        expect(idea.unit, want.$5);
        expect(idea.words, isNotEmpty);
      });
    });

    test('in Dutch', () {
      final a = find('Ik ga 30 dagen geen suiker eten', lang: 'nl')!;
      expect((a.name, a.kind, a.days), ('Geen suiker', TrackerKind.yesNo, 30));
      final b = find('Vanaf vandaag elke dag 10.000 stappen', lang: 'nl')!;
      expect((b.name, b.target, b.unit), ('Stappen', 10000.0, 'stappen'));
      final c = find('Uitdaging: elke dag 8 glazen water', lang: 'nl')!;
      expect(
        (c.name, c.kind, c.target),
        ('Glazen water', TrackerKind.count, 8),
      );
      final d = find('Ik wil twee weken elke dag wandelen', lang: 'nl')!;
      expect((d.name, d.days), ('Wandelen', 14));
    });
  });

  group('nothing is offered', () {
    for (final text in [
      // Ordinary entries, even with "every day" or a length.
      'Headache every day this week, about 6/10',
      'Walked 4 miles today, knee a bit sore',
      'No headache today',
      'Back pain for 3 days now',
      'Slept badly again, every day the same',
      'Had 3 coffees and a headache',
      // A plan with nothing the app can track by rules.
      'Going to be kinder to myself every day',
    ]) {
      test(text, () => expect(find(text), isNull));
    }
  });

  group('never for medicines, fasting, weight loss or calories', () {
    for (final text in [
      'Going to stop taking my meds for 30 days',
      '30 day challenge: no painkillers',
      'Starting a water fast for 5 days',
      'Challenge: lose 5 kg this month',
      'Going to eat under 1200 calories every day for a month',
      'Ik ga een week vasten',
      'Uitdaging: elke dag geen medicijnen',
      'Starting a no food after 6 challenge, want to lose weight',
    ]) {
      test(text, () {
        expect(ChallengeFinder.blocked(text), isTrue);
        expect(find(text), isNull);
      });
    }
    test('but fast food and breakfast are fine', () {
      expect(ChallengeFinder.blocked('no fast food for 30 days'), isFalse);
      expect(ChallengeFinder.blocked('breakfast every day'), isFalse);
      expect(
        find('No fast food for 30 days, starting today')!.name,
        'No fast food',
      );
    });
  });

  group('common challenges by name', () {
    final cases = <String, (String, TrackerKind, int, double?, String)>{
      'Doing dry july': ('No alcohol', TrackerKind.yesNo, 31, null, ''),
      'Signed up for Go Sober for October': (
        'No alcohol',
        TrackerKind.yesNo,
        31,
        null,
        '',
      ),
      'Dry Feb starts today': ('No alcohol', TrackerKind.yesNo, 28, null, ''),
      'Steptember challenge with work': (
        'Steps',
        TrackerKind.number,
        28,
        10000,
        'steps',
      ),
      'Doing RED January this year': (
        'Active',
        TrackerKind.yesNo,
        31,
        null,
        '',
      ),
      'Starting the 22 push-up challenge': (
        'Push-ups',
        TrackerKind.count,
        22,
        22,
        '',
      ),
      '30 day squat challenge': ('Squats', TrackerKind.count, 30, null, ''),
      'Starting a 30 day plank challenge': (
        'Plank',
        TrackerKind.number,
        30,
        null,
        'sec',
      ),
      'Giving up chocolate for Lent': (
        'No chocolate',
        TrackerKind.yesNo,
        40,
        null,
        '',
      ),
      'Digital detox challenge, starting now': (
        'Digital detox',
        TrackerKind.yesNo,
        7,
        null,
        '',
      ),
      'Doing 30 days of gratitude': (
        'Gratitude',
        TrackerKind.yesNo,
        30,
        null,
        '',
      ),
      'Cold shower challenge for 2 weeks': (
        'Cold shower',
        TrackerKind.yesNo,
        14,
        null,
        '',
      ),
      'No spend challenge this month': (
        'No spending',
        TrackerKind.yesNo,
        30,
        null,
        '',
      ),
      '100 days of running starts today': (
        'Running',
        TrackerKind.yesNo,
        100,
        null,
        '',
      ),
    };
    cases.forEach((text, want) {
      test(text, () {
        final idea = find(text);
        expect(idea, isNotNull, reason: text);
        expect((
          idea!.name,
          idea.kind,
          idea.days,
          idea.target,
          idea.unit,
        ), want);
        expect(idea.words, isNotEmpty);
      });
    });

    test('in Dutch', () {
      final a = find('Ik doe mee aan IkPas', lang: 'nl')!;
      expect((a.name, a.days), ('Geen alcohol', 30));
      final b = find('Tournée Minérale gaat weer beginnen', lang: 'nl')!;
      expect((b.name, b.days), ('Geen alcohol', 28));
      final c = find('Geen chocola in de vastentijd', lang: 'nl')!;
      expect((c.name, c.days), ('Geen chocola', 40));
      final d = find('Uitdaging: 30 dagen koude douche', lang: 'nl')!;
      expect((d.name, d.days), ('Koude douche', 30));
    });

    test('75 Hard: its parts, eating left for the user to tick', () {
      final c = ChallengeFinder.named('Day 1 of 75 Hard, here we go')!;
      expect((c.title, c.days), ('75 Hard', 75));
      expect(
        [for (final p in c.parts) p.idea.name],
        [
          'Workout 45 min',
          'Outdoor workout 45 min',
          'Water',
          'Pages read',
          'No alcohol',
          'Kept to my eating plan',
          'Diary entry',
        ],
      );
      expect(
        [for (final p in c.parts) p.on],
        [true, true, true, true, true, false, false],
      );
      final water = c.parts[2].idea;
      expect(
        (water.kind, water.target, water.unit),
        (TrackerKind.number, 3.8, 'L'),
      );
      expect(c.parts[3].idea.target, 10);
      for (final p in c.parts) {
        expect(p.idea.days, 75);
        expect(ChallengeFinder.blocked(p.idea.name), isFalse);
      }
      final t = c.parts.first.idea.toTracker(now, group: c.title);
      expect(t.group, '75 Hard');
      expect(Tracker.fromJson(t.toJson())!.group, '75 Hard');
    });

    test('75 Soft and Dutch names', () {
      final c = ChallengeFinder.named('Starting 75soft', languageCode: 'nl')!;
      expect(c.title, '75 Soft');
      expect(
        [for (final p in c.parts) p.idea.name],
        [
          'Training 45 min',
          'Water',
          'Bladzijden gelezen',
          'Goed gegeten',
          'Dagboek geschreven',
        ],
      );
      expect(c.parts[1].idea.target, 3);
      expect(ChallengeFinder.signal('Starting 75 hard'), isTrue);
      expect(
        ChallengeFinder.named('Starting a 30 day no sugar challenge'),
        isNull,
      );
    });

    test('a later entry names the group', () {
      expect(
        ChallengeFinder.mentionsGroup('75 Hard', 'Day 4 of 75-hard'),
        isTrue,
      );
      expect(
        ChallengeFinder.mentionsGroup('75 Hard', 'did 75 HARD stuff'),
        isTrue,
      );
      expect(
        ChallengeFinder.mentionsGroup('75 Hard', 'Ran 7.5 km, hard'),
        isFalse,
      );
    });

    test('diets and religious fasts are not offered', () {
      for (final text in [
        'Starting Whole30 tomorrow',
        'Keto challenge for 30 days',
        'Juice cleanse challenge, 3 days',
        'Ramadan starts tomorrow, 30 days',
        '75 Hard and going to lose 10 kg',
      ]) {
        expect(ChallengeFinder.blocked(text), isTrue, reason: text);
        expect(find(text), isNull, reason: text);
        expect(ChallengeFinder.named(text), isNull, reason: text);
      }
      // The words of a symptom entry don't start one.
      expect(
        find('Plank hurt my shoulder, going to rest it every day'),
        isNull,
      );
      expect(
        find("Grateful my knee is better, going to stretch every day")!.name,
        'Stretch',
      );
      expect(find('3 days of headache now'), isNull);
      expect(ChallengeFinder.signal('3 days of headache now'), isFalse);
    });
  });

  group('the model', () {
    Map<String, dynamic> answer({
      bool challenge = true,
      String name = 'Cold showers',
      String kind = 'yesNo',
      num target = 0,
      String unit = '',
      int days = 30,
      String icon = 'drop',
      String word = 'shower',
    }) => {
      'challenge': challenge,
      'name': name,
      'kind': kind,
      'target': target,
      'unit': unit,
      'days': days,
      'icon': icon,
      'word': word,
    };
    const text = 'Going to end every shower cold this month';

    test('reads freer wording the rules miss', () {
      expect(find(text), isNull);
      final idea = ChallengeFinder.fromModel(answer(), text: text, now: now)!;
      expect(idea.name, 'Cold showers');
      expect(idea.kind, TrackerKind.yesNo);
      expect(idea.days, 30);
      expect(idea.icon, 'drop');
      expect(idea.words, contains('shower'));
    });

    test('its answer is checked', () {
      ChallengeIdea? read(Map<String, dynamic> a) =>
          ChallengeFinder.fromModel(a, text: text, now: now);
      expect(read(answer(challenge: false)), isNull);
      expect(read(answer(name: '')), isNull);
      expect(read(answer(name: 'Skip my tablets')), isNull);
      expect(read(answer(name: 'Under 1000 calories')), isNull);
      expect(read(answer(kind: 'diagnosis')), isNull);
      expect(read(answer(icon: 'skull'))!.icon, 'star');
      expect(read(answer(days: 900))!.days, ChallengeIdea.maxDays);
      // A word not in the entry is not used to spot it later.
      expect(read(answer(word: 'xyzzy'))!.words, isNot(contains('xyzzy')));
      // No goal on a yes/no challenge, no unit on a count.
      expect(read(answer(target: 5))!.target, isNull);
      expect(read(answer(kind: 'count', unit: 'kg'))!.unit, '');
    });

    test('is never asked about a blocked entry', () async {
      final engine = _FakeEngine(answer(name: 'No meds'));
      expect(
        await ChallengeFinder.withModel(
          engine,
          'Going to stop my meds for a month',
          now: now,
        ),
        isNull,
      );
      expect(engine.asked, 0);
      expect(
        (await ChallengeFinder.withModel(
          _FakeEngine(answer()),
          text,
          now: now,
        ))?.name,
        'Cold showers',
      );
    });

    test('a model that fails or is slow gives nothing', () async {
      expect(
        await ChallengeFinder.withModel(_FakeEngine(null), text, now: now),
        isNull,
      );
      expect(
        await ChallengeFinder.withModel(
          _FakeEngine(answer(), delay: const Duration(seconds: 2)),
          text,
          now: now,
          timeout: const Duration(milliseconds: 50),
        ),
        isNull,
      );
    });
  });

  group('a running challenge in a later entry', () {
    Tracker challenge(
      String name,
      TrackerKind kind,
      List<String> words, {
      double? target,
      String unit = '',
    }) => Tracker(
      id: name,
      name: name,
      kind: kind,
      added: DateTime(2026, 12, 15),
      endDay: '2027-01-13',
      target: target,
      unit: unit,
      words: words,
    );
    final sugar = challenge('No sugar', TrackerKind.yesNo, ['sugar']);
    final steps = challenge(
      'Steps',
      TrackerKind.number,
      ['step'],
      target: 10000,
      unit: 'steps',
    );
    final water = challenge('Glasses of water', TrackerKind.count, [
      'water',
    ], target: 8);

    test('is spotted by its words', () {
      final all = [sugar, steps, water];
      expect(ChallengeFinder.mentioned(all, 'Day 5 without sugar!'), sugar);
      expect(ChallengeFinder.mentioned(all, 'Did 12,400 steps today'), steps);
      expect(ChallengeFinder.mentioned(all, 'Drank 6 glasses of water'), water);
      expect(ChallengeFinder.mentioned(all, 'Headache again'), isNull);
    });

    test('with the amount written', () {
      expect(ChallengeFinder.amountFor(steps, 'Did 12,400 steps today'), 12400);
      expect(ChallengeFinder.amountFor(steps, 'about 9k steps'), 9000);
      expect(ChallengeFinder.amountFor(water, 'Drank 6 glasses of water'), 6);
      expect(ChallengeFinder.amountFor(steps, 'lots of steps'), isNull);
      expect(ChallengeFinder.amountFor(sugar, '3 sugar cravings'), isNull);
    });
  });

  group('progress', () {
    late Directory dir;
    final repo = TrackerRepository();
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('challenges');
      await Database.initForTesting(dir.path);
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    test('day, kept days and the run, for yes/no and a goal', () async {
      final start = DateTime(2026, 12, 15, 8);
      final idea = find('Starting a 10 day no sugar challenge')!;
      final t = idea.toTracker(start);
      expect(t.endDay, '2026-12-24');
      await repo.save(t);
      // Kept 15, 16, 18, 19; not 17.
      for (final d in [15, 16, 18, 19]) {
        await repo.setValue(t.id, 1, day: DateTime(2026, 12, d));
      }
      var p = ChallengeProgress.of(t, repo.values(trackerId: t.id), now);
      expect(
        (p.day, p.total, p.kept, p.streak, p.keptToday, p.over),
        (6, 10, 4, 2, false, false),
      );
      await repo.setValue(t.id, 1, day: now);
      p = ChallengeProgress.of(t, repo.values(trackerId: t.id), now);
      expect((p.kept, p.streak, p.keptToday), (5, 3, true));

      // After the last day: over, with how it went.
      final later = DateTime(2026, 12, 28);
      p = ChallengeProgress.of(t, repo.values(trackerId: t.id), later);
      expect((p.over, p.day, p.kept), (true, 10, 5));
      expect(ChallengeProgress.isOver(t, later), isTrue);
      expect(repo.challenges(now: later), isEmpty);
      expect(repo.challenges(now: later, includeOver: true), [isA<Tracker>()]);

      // A goal: only days that reach it count.
      final steps = find(
        'Challenge: 10k steps a day for 3 weeks',
      )!.toTracker(start);
      await repo.save(steps);
      await repo.setValue(steps.id, 12000, day: DateTime(2026, 12, 18));
      await repo.setValue(steps.id, 6000, day: DateTime(2026, 12, 19));
      p = ChallengeProgress.of(steps, repo.values(trackerId: steps.id), now);
      expect((p.kept, p.streak), (1, 0));
    });

    test('a named challenge counts a day when every part was kept', () async {
      final start = DateTime(2026, 12, 18, 8);
      final c = ChallengeFinder.named('Starting 75 Soft')!;
      final parts = [
        for (final p in c.parts.where((p) => p.on))
          p.idea.toTracker(start, group: c.title),
      ];
      for (final t in parts) {
        await repo.save(t);
      }
      final workout = parts[0], water = parts[1], pages = parts[2];
      // 18: all kept; 19: water short; 20 (today): all kept.
      for (final d in [18, 19, 20]) {
        final day = DateTime(2026, 12, d);
        await repo.setValue(workout.id, 1, day: day);
        await repo.setValue(water.id, d == 19 ? 2 : 3, day: day);
        await repo.setValue(pages.id, 12, day: day);
      }
      final p = ChallengeProgress.ofGroup(parts, {
        for (final t in parts) t.id: repo.values(trackerId: t.id),
      }, now);
      expect(
        (p.day, p.total, p.kept, p.streak, p.keptToday),
        (3, 75, 2, 1, true),
      );
    });

    test('a challenge survives storage, and offers are remembered', () async {
      final t = find(
        'Going to drink 8 glasses of water every day',
      )!.toTracker(now);
      await repo.save(t);
      final back = repo.byId(t.id)!;
      expect(back.isChallenge, isTrue);
      expect(back.endDay, t.endDay);
      expect(back.target, 8);
      expect(back.words, ['water']);

      await withClock(Clock.fixed(now), () async {
        expect(ChallengeOffers.state('e1'), isNull);
        expect(ChallengeOffers.model('e1').read, isFalse);
        await ChallengeOffers.setModel('e1', null);
        expect(ChallengeOffers.model('e1'), (read: true, idea: null));
        await ChallengeOffers.setState('e1', 'dismissed');
        expect(ChallengeOffers.state('e1'), 'dismissed');
        expect(ChallengeOffers.model('e1').read, isTrue);
        // Deleting the entry forgets it.
        await Database.deleteChat('e1');
        expect(ChallengeOffers.state('e1'), isNull);
      });
    });
  });
}

class _FakeEngine implements LlmEngine {
  _FakeEngine(this.reply, {this.delay = Duration.zero});

  final Map<String, dynamic>? reply;
  final Duration delay;
  int asked = 0;

  @override
  LlmLocation get location => LlmLocation.device;

  @override
  String get displayName => 'fake';

  @override
  Future<String> chat({
    required String system,
    required List<LlmTurn> history,
    double? temperature,
    int? maxOutputTokens,
    void Function(String partial)? onPartial,
  }) async => '';

  @override
  Future<Map<String, dynamic>> json({
    required String system,
    required String prompt,
    required Map<String, dynamic> schema,
    int? maxOutputTokens,
  }) async {
    asked++;
    await Future<void>.delayed(delay);
    final r = reply;
    if (r == null) throw const LlmException('no model');
    return r;
  }
}
