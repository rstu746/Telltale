import 'dart:convert';
import 'dart:io';

import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/patterns/day_table.dart';
import 'package:advice_log/services/patterns/quick_things.dart';
import 'package:advice_log/services/patterns/thing_reader.dart';
import 'package:advice_log/services/patterns/things.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

final DateTime _start = DateTime(2026, 11, 2);

DateTime _day(int d) => Days.add(_start, d);

DayEntry _entry(int day, List<String> complaints, String words) => (
  at: _day(day).add(const Duration(hours: 20)),
  complaints: complaints,
  words: words,
);

Map<String, dynamic> _json(String code) =>
    jsonDecode(File('assets/translations/$code.json').readAsStringSync())
        as Map<String, dynamic>;

/// "Anything else today?": what is tapped for a day, kept with the entry,
/// and counted for the patterns the same as what is read in the words.
void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_day_things');
    await Database.initForTesting(dir.path);
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  group('the chips', () {
    test('eight kinds, in the order of the sheet', () {
      expect(
        [for (final k in QuickThings.all) k.id],
        [
          'water',
          'sleep',
          'coffee',
          'alcohol',
          'meal',
          'stress',
          'exercise',
          'screen',
        ],
      );
      // Water, sleep, coffee, alcohol and screens take two choices; the
      // rest one tap.
      expect(
        [
          for (final k in QuickThings.all)
            if (k.single) k.id,
        ],
        ['meal', 'stress', 'exercise'],
      );
    });

    test('map to the things the patterns already know', () {
      Set<String> keys(String choice) => {
        for (final t in QuickThings.thingsOf([choice])) t.key,
      };
      expect(keys('water_little'), {'little_water'});
      expect(keys('water_plenty'), {'plenty_water'});
      expect(keys('sleep_short'), {BuiltInThings.shortNight});
      expect(keys('sleep_good'), {'good_night'});
      expect(keys('coffee_lots'), {'coffee', 'much_coffee'});
      expect(keys('alcohol_some'), {'alcohol'});
      expect(keys('meal_skipped'), {'skipped_meal'});
      expect(keys('stressful'), {'stress'});
      expect(keys('screen_lots'), {'screens'});
      expect(keys('screen_little'), {'little_screen'});
    });

    test('every chip, question and answer has words in English and Dutch', () {
      for (final code in ['en', 'nl']) {
        final quick = _json(code)['quick'] as Map<String, dynamic>;
        final things = _json(code)['things'] as Map<String, dynamic>;
        for (final k in QuickThings.all) {
          expect((quick['t'] as Map)[k.id], isA<String>(), reason: k.id);
          for (final c in k.choices) {
            expect((quick['c'] as Map)[c.id], isA<String>(), reason: c.id);
            for (final t in QuickThings.thingsOf([c.id])) {
              expect(things[t.key], isA<String>(), reason: t.key);
            }
          }
        }
        for (final q in QuickThings.questions) {
          expect((quick['q'] as Map)[q.id], isA<String>(), reason: q.id);
          for (final a in q.answers) {
            expect(
              (quick['a'] as Map)['${q.id}_${a.id}'],
              isA<String>(),
              reason: '${q.id}_${a.id}',
            );
          }
        }
      }
    });
  });

  group('kept with the entry', () {
    test('one choice per kind; a new read by the model keeps them', () async {
      await EntryThings.setTapped('a', ['water_little', 'meal_skipped']);
      await EntryThings.tap('a', 'water_plenty');
      expect(EntryThings.tapped('a'), ['meal_skipped', 'water_plenty']);
      await EntryThings.save('a', 42, const [
        Thing('coffee', ThingCategory.food),
      ]);
      expect(EntryThings.all()['a']?.hash, 42);
      expect(EntryThings.tapped('a'), ['meal_skipped', 'water_plenty']);
      expect(
        {for (final t in EntryThings.forPatterns()['a']!) t.key},
        {'coffee', 'skipped_meal', 'plenty_water'},
      );
      await EntryThings.untap('a', 'meal_skipped');
      expect(EntryThings.tapped('a'), ['water_plenty']);
      expect(EntryThings.allTapped(), {
        'a': ['water_plenty'],
      });
    });

    test('an entry with only taps reads as not read by the model', () async {
      await EntryThings.setTapped('b', ['stressful']);
      expect(EntryThings.all()['b']?.hash, 0);
      expect(EntryThings.all()['b']?.things, isEmpty);
      await EntryThings.prune({'other'});
      expect(EntryThings.tapped('b'), isEmpty);
    });
  });

  group('in the table of days', () {
    test('a tapped thing counts like one written about', () {
      final t = DayTable.build(
        from: _start,
        to: _day(4),
        entries: [
          _entry(0, ['pain|Headache'], 'headache'),
          _entry(1, [], 'fine'),
          _entry(2, ['pain|Headache'], 'barely drank any water'),
        ],
        modelThings: [
          (
            at: _day(0).add(const Duration(hours: 20)),
            things: QuickThings.thingsOf(['water_little']),
          ),
        ],
      );
      expect(t.features['th:little_water'], isNotNull);
      expect(t.rowOf(_day(0))?['th:little_water'], isTrue);
      expect(t.rowOf(_day(1))?['th:little_water'], isFalse);
      expect(t.rowOf(_day(2))?['th:little_water'], isTrue);
    });

    test('a short night tapped is a short night', () {
      final t = DayTable.build(
        from: _start,
        to: _day(2),
        entries: [_entry(0, [], 'tired'), _entry(1, [], 'fine')],
        modelThings: [
          (
            at: _day(0).add(const Duration(hours: 20)),
            things: QuickThings.thingsOf(['sleep_short']),
          ),
        ],
      );
      expect(t.rowOf(_day(0))?['sleep_short'], isTrue);
      expect(t.rowOf(_day(1))?['sleep_short'], isFalse);
      expect(t.features['th:${BuiltInThings.shortNight}'], isNull);
    });

    test('a thing on one day only is kept aside, not compared', () {
      final t = DayTable.build(
        from: _start,
        to: _day(2),
        entries: [
          _entry(0, ['pain|Headache'], 'barely drank any water'),
          _entry(1, [], 'fine'),
        ],
      );
      expect(t.features['th:little_water'], isNull);
      expect(t.onceThings['little_water'], {_day(0)});
    });
  });

  group('the other side in words', () {
    Set<String> keys(String text) => {
      for (final t in BuiltInThings.inText(text)) t.key,
    };

    test('plenty of water and a good night', () {
      expect(keys('Drank plenty of water today'), contains('plenty_water'));
      expect(keys('veel water gedronken'), contains('plenty_water'));
      expect(keys('Slept well, felt fine'), contains('good_night'));
      expect(keys('lekker geslapen'), contains('good_night'));
    });

    test('not when said the other way round', () {
      expect(
        keys("didn't drink enough water"),
        isNot(contains('plenty_water')),
      );
      expect(
        keys('niet genoeg water gedronken'),
        isNot(contains('plenty_water')),
      );
      expect(keys("haven't slept well"), isNot(contains('good_night')));
      expect(keys('niet zo goed geslapen'), isNot(contains('good_night')));
      expect(keys('not well rested'), isNot(contains('good_night')));
    });
  });
}
