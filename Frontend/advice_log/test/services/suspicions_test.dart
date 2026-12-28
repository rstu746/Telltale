import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/patterns/day_table.dart';
import 'package:advice_log/services/patterns/link_reactions.dart';
import 'package:advice_log/services/patterns/pattern_reader.dart';
import 'package:advice_log/services/patterns/pattern_words.dart';
import 'package:advice_log/services/patterns/suspicions.dart';
import 'package:advice_log/services/patterns/thing_reader.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

final DateTime _start = DateTime(2026, 11, 2);

DateTime _day(int d) => Days.add(_start, d);

DayEntry _entry(int day, List<String> complaints, String words) => (
  at: _day(day).add(const Duration(hours: 20)),
  complaints: complaints,
  words: words,
);

final PatternWords _words = PatternWords(
  translate: (k, {args}) => k,
  complaintName: (k) => k,
);

/// Headaches on three days; very little water on the first two of them
/// only, or on all three when [enough].
DayTable _oneDayShort({bool enough = false}) => DayTable.build(
  from: _start,
  to: _day(7),
  entries: [
    _entry(0, ['headache'], 'barely drank any water'),
    _entry(1, [], 'fine'),
    _entry(2, [], 'fine'),
    _entry(3, ['headache'], 'very little water again'),
    _entry(4, [], 'fine'),
    _entry(5, [
      'headache',
    ], enough ? 'hardly any water, again' : 'long day at the desk'),
    _entry(6, [], 'fine'),
  ],
);

Future<Chat> _headacheEntry(DateTime at, {HealthDomain? domain}) async {
  final chat = await Database.createChat(title: 'Headache', createdAt: at);
  final classified = chat.copyWith(
    domainId: (domain ?? HealthDomain.headache).id,
    tag: domain == null ? 'Headache' : 'Cough',
  );
  await Database.updateChat(classified);
  return classified;
}

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_suspicions');
    await Database.initForTesting(dir.path);
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  group('one day short', () {
    test('a rule pair on two days is noted; on three it is a link', () async {
      final t = _oneDayShort();
      expect(Suspicions.together(t, 'cx:headache', 'th:little_water'), 2);
      await Suspicions.update(t, _words);
      expect(
        [for (final s in Suspicions.all()) '${s.complaintId}/${s.question}'],
        ['cx:headache/water'],
      );
      final enough = _oneDayShort(enough: true);
      expect(Suspicions.together(enough, 'cx:headache', 'th:little_water'), 3);
      await Suspicions.update(enough, _words);
      expect(Suspicions.all(), isEmpty);
    });

    test('a pair the user said does not fit is never asked about', () async {
      await LinkReactions.setById(
        'th:little_water>cx:headache',
        LinkReaction.hidden,
      );
      await Suspicions.update(_oneDayShort(), _words);
      await Suspicions.note('cx:headache', 'th:little_water');
      expect(Suspicions.all(), isEmpty);
    });

    test('only things there is a question for', () async {
      await Suspicions.note('cx:headache', 'th:pollen');
      await Suspicions.note('mood_low', 'th:little_water');
      expect(Suspicions.all(), isEmpty);
      await Suspicions.note('cx:headache', 'sleep_short');
      expect(Suspicions.all().single.question, 'sleep');
    });

    test("the model's link with two days that hold is heard", () {
      final t = _oneDayShort(enough: true);
      final heard = <String>[];
      List<SpottedLink> read(List<String> dates) => PatternReader.ground(
        {
          'links': [
            {
              'complaint': 'headache',
              'thing': 'little water',
              'observation': 'Your headaches came on days with little water.',
              'dates': dates,
            },
          ],
        },
        t,
        {'headache': 'cx:headache', 'little water': 'th:little_water'},
        words: _words,
        complaintLabel: (_) => 'headache',
        onShort: (c, th) => heard.add('$c/$th'),
      );
      // Two of the three days hold (no headache on 3 Nov).
      expect(read(['2026-11-02', '2026-11-03', '2026-11-05']), isEmpty);
      expect(heard, ['cx:headache/th:little_water']);
      heard.clear();
      // One holds: too far off to ask about.
      expect(read(['2026-11-02', '2026-11-03', '2026-11-04']), isEmpty);
      expect(heard, isEmpty);
      // All three hold: a link.
      expect(read(['2026-11-02', '2026-11-05', '2026-11-07']), hasLength(1));
      expect(heard, isEmpty);
    });
  });

  group('asked on the next entry with the complaint', () {
    setUp(() => Suspicions.note('cx:headache', 'th:little_water'));

    test('one question, about water', () async {
      final chat = await _headacheEntry(_day(8));
      final asked = Clarifier.dayThingQuestions(chat, 'headache again');
      expect(asked, hasLength(1));
      expect(asked.single.kind, ClarifyKind.dayThing);
      expect(asked.single.what, 'water');
      expect(asked.single.options, ['little', 'normal', 'plenty']);
      final cough = await _headacheEntry(
        _day(8),
        domain: HealthDomain.respiratory,
      );
      expect(Clarifier.dayThingQuestions(cough, 'coughing'), isEmpty);
    });

    test('not when the words or a chip that day already say', () async {
      final chat = await _headacheEntry(_day(8));
      expect(
        Clarifier.dayThingQuestions(chat, 'headache, drank loads of water'),
        isEmpty,
      );
      final earlier = await _headacheEntry(
        _day(8).add(const Duration(hours: 1)),
      );
      await EntryThings.setTapped(earlier.id, ['water_plenty']);
      expect(Clarifier.dayThingQuestions(chat, 'headache again'), isEmpty);
    });

    test('ranks just below safety and counts within the two', () async {
      final chat = await _headacheEntry(_day(8));
      final day = Clarifier.dayThingQuestions(chat, 'headache').single;
      final topic = Topic(HealthDomain.headache, 'Headache');
      final alarm = ClarifyQuestion(ClarifyKind.alarmNow, topic, const []);
      final list = ClarifyQuestion(
        ClarifyKind.addToList,
        topic,
        const [],
        what: '1',
      );
      final where = ClarifyQuestion(
        ClarifyKind.detail,
        topic,
        const [],
        what: 'where',
      );
      expect(
        [
          for (final q in Clarifier.capped(chat.id, [where, list, day, alarm]))
            q.kind,
        ],
        [ClarifyKind.alarmNow, ClarifyKind.dayThing],
      );
      expect(
        [
          for (final q in Clarifier.capped(chat.id, [where, list, day])) q.kind,
        ],
        [ClarifyKind.dayThing, ClarifyKind.addToList],
      );
    });

    test(
      'the answer is kept for the day; not asked again for a week',
      () async {
        final chat = await _headacheEntry(_day(8));
        final q = Clarifier.dayThingQuestions(chat, 'headache').single;
        await withClock(Clock.fixed(_day(8)), () async {
          await Clarifier.apply(chat, q, const ClarifyAnswer.day('little'));
        });
        expect(EntryThings.tapped(chat.id), ['water_little']);
        // Answered here: not again on this entry.
        expect(Clarifier.dayThingQuestions(chat, 'headache'), isEmpty);
        final next = await _headacheEntry(_day(10));
        withClock(Clock.fixed(_day(10)), () {
          expect(Clarifier.dayThingQuestions(next, 'headache'), isEmpty);
        });
        withClock(Clock.fixed(_day(16)), () {
          expect(Clarifier.dayThingQuestions(next, 'headache'), hasLength(1));
        });
      },
    );

    test('"Normal" keeps nothing but counts as asked', () async {
      final chat = await _headacheEntry(_day(8));
      final q = Clarifier.dayThingQuestions(chat, 'headache').single;
      await Clarifier.apply(chat, q, const ClarifyAnswer.day('normal'));
      expect(EntryThings.tapped(chat.id), isEmpty);
      expect(Suspicions.all().single.lastAsked, isNotNull);
    });

    test('skipped twice: never again', () async {
      for (final d in [8, 16]) {
        final chat = await _headacheEntry(_day(d));
        await withClock(Clock.fixed(_day(d)), () async {
          final q = Clarifier.dayThingQuestions(chat, 'headache').single;
          await Clarifier.apply(chat, q, ClarifyAnswer.skip);
        });
      }
      final later = await _headacheEntry(_day(40));
      withClock(Clock.fixed(_day(40)), () {
        expect(Clarifier.dayThingQuestions(later, 'headache'), isEmpty);
      });
    });
  });
}
