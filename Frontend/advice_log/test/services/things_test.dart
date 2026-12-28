import 'package:advice_log/services/patterns/thing_reader.dart';
import 'package:advice_log/services/patterns/things.dart';
import 'package:flutter_test/flutter_test.dart';

Set<String> _keys(String text) => {
  for (final t in BuiltInThings.inText(text)) t.key,
};

void main() {
  group('the built-in word list', () {
    test('finds things in English and Dutch', () {
      expect(
        _keys('Two coffees and a late night'),
        containsAll(['coffee', 'late_night']),
      );
      expect(
        _keys('Twee koffie en laat naar bed'),
        containsAll(['coffee', 'late_night']),
      );
      expect(
        _keys('Long day at the office, then pizza'),
        containsAll(['office', 'fast_food']),
      );
      expect(
        _keys('Ruzie gehad, veel stress op het werk'),
        containsAll(['argument', 'stress']),
      );
    });

    test('leaves out what the entry says did not happen', () {
      expect(_keys('No coffee today'), isNot(contains('coffee')));
      expect(_keys('geen alcohol dit weekend'), isNot(contains('alcohol')));
      expect(_keys('skipped the gym'), isNot(contains('gym')));
      expect(_keys("didn't drink any wine"), isNot(contains('alcohol')));
    });

    test('drinking little water and skipped meals are things themselves', () {
      expect(
        _keys('only one glass of water all day'),
        contains('little_water'),
      );
      expect(_keys('Maar één glas water gedronken'), contains('little_water'));
      expect(_keys('no water all day'), contains('little_water'));
      expect(_keys('skipped breakfast again'), contains('skipped_meal'));
    });

    group('skipped meals, as the trial wrote them', () {
      for (final text in [
        'Lunch vergeten door vergaderingen, duizelig op mijn werk',
        'Geen tijd gehad voor lunch. Even draaierig',
        'Pas om 4 uur iets gegeten.',
        'Niet ontbeten vandaag',
        'Avondeten overgeslagen',
        'Ontbijt overgeslagen. Duizelig bij het opstaan.',
        'Skipped lunch, too busy',
        'Forgot to eat until the evening',
        'No time for lunch again',
        "Didn't eat till 4",
        'No breakfast, rushed out',
      ]) {
        test('"$text"', () {
          expect(_keys(text), contains('skipped_meal'));
        });
      }

      test('a meal eaten is not a skipped one', () {
        expect(_keys('Lekkere lunch gehad'), isNot(contains('skipped_meal')));
        expect(
          _keys('Netjes 3 maaltijden gegeten'),
          isNot(contains('skipped_meal')),
        );
        expect(_keys('Goed ontbeten'), isNot(contains('skipped_meal')));
        expect(
          _keys('Big breakfast, then a walk'),
          isNot(contains('skipped_meal')),
        );
      });
    });

    group('alcohol only when a drink is named', () {
      for (final text in [
        'Feestje, pas om half 3 thuis',
        'Prima dag, feestje, druk op werk',
        "Went to a party, home late",
        'Koffie gedronken met een collega',
        'Maar één glas water gedronken',
        'Energy drinks to get through the shift',
        'Night out with friends',
      ]) {
        test('not: "$text"', () {
          expect(_keys(text), isNot(contains('alcohol')));
        });
      }
      for (final text in [
        '2 glasses of wine with dinner',
        'Pints watching the match',
        'Couple of gin and tonics',
        'Drinks after work, bit too many',
        'Bit hungover today',
        'Borrel met collega\'s',
        'Te veel gedronken gisteren',
        'Twee biertjes bij het eten',
        'Flinke kater vandaag',
        'Glas wijn bij het eten',
      ]) {
        test('"$text"', () {
          expect(_keys(text), contains('alcohol'));
        });
      }
    });

    test('dairy: milk, cheese and ice cream, not oat milk', () {
      expect(_keys('Cereal with milk for breakfast'), contains('dairy'));
      expect(_keys('Ice cream after dinner'), contains('dairy'));
      expect(_keys('Mac n cheese for tea'), contains('dairy'));
      expect(_keys('Greek yogurt for breakfast'), contains('dairy'));
      expect(_keys('Had a big latte'), contains('dairy'));
      expect(_keys('Kwark met fruit'), contains('dairy'));
      expect(_keys('Oat milk porridge'), isNot(contains('dairy')));
      expect(_keys('Havermelk in mijn koffie'), isNot(contains('dairy')));
    });

    test('a symptom or blood pressure is not a thing', () {
      expect(_keys('blood pressure 140/90'), isNot(contains('stress')));
      expect(_keys('feeling run down'), isNot(contains('running')));
    });

    test('merges what a model writes into the app\'s own keys', () {
      expect(BuiltInThings.keyOf('espresso'), 'coffee');
      expect(BuiltInThings.keyOf('koffie'), 'coffee');
      expect(BuiltInThings.keyOf('late night'), 'late_night');
      expect(BuiltInThings.keyOf('pad thai'), isNull);
    });
  });

  group('what the model read is checked', () {
    Map<String, dynamic> things(List<Map<String, Object>> list) => {
      'things': list,
    };

    test('keeps things in the entry, merged and capped', () {
      final out = ThingReader.checked(
        things([
          {'name': 'Espresso', 'category': 'food', 'negated': false},
          {'name': 'pad thai', 'category': 'food', 'negated': false},
          {'name': 'koffie', 'category': 'food', 'negated': false},
        ]),
        'An espresso at 4pm and pad thai for dinner',
      );
      expect([for (final t in out) t.key], ['coffee', 'pad thai']);
      expect(out.first.category, ThingCategory.food);
    });

    test('drops negated, made-up and symptom things', () {
      final out = ThingReader.checked(
        things([
          {'name': 'wine', 'category': 'food', 'negated': true},
          {'name': 'chocolate', 'category': 'food', 'negated': false},
          {'name': 'headache', 'category': 'body', 'negated': false},
          {'name': 'sushi', 'category': 'food', 'negated': false},
          {'name': 'office', 'category': 'place', 'negated': false},
        ]),
        'No wine. Headache at the office',
      );
      expect([for (final t in out) t.key], ['office']);
    });

    test('a known thing said as "no" in the words is dropped', () {
      final out = ThingReader.checked(
        things([
          {'name': 'coffee', 'category': 'food', 'negated': false},
        ]),
        'no coffee today',
      );
      expect(out, isEmpty);
    });

    test('bad JSON gives nothing', () {
      expect(ThingReader.checked({'things': 'coffee'}, 'coffee'), isEmpty);
      expect(ThingReader.checked({}, 'coffee'), isEmpty);
      expect(
        ThingReader.checked(
          things([
            {'name': 42, 'category': 'food', 'negated': false},
            {'name': 'coffee', 'category': 'weird', 'negated': false},
          ]),
          'coffee',
        ),
        isEmpty,
      );
    });

    test('at most ${ThingReader.maxPerEntry} from one entry', () {
      final names = [
        'coffee',
        'tea',
        'office',
        'friends',
        'rain',
        'pizza',
        'yoga',
        'sauna',
        'gaming',
        'family',
      ];
      final out = ThingReader.checked(
        things([
          for (final n in names)
            {'name': n, 'category': 'other', 'negated': false},
        ]),
        names.join(' and '),
      );
      expect(out.length, ThingReader.maxPerEntry);
    });
  });

  test('a fingerprint stays the same for the same words', () {
    expect(
      EntryThings.fingerprint('coffee and cake'),
      EntryThings.fingerprint('coffee and cake'),
    );
    expect(
      EntryThings.fingerprint('coffee and cake'),
      isNot(EntryThings.fingerprint('coffee and cakes')),
    );
  });
}
