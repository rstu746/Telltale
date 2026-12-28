import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_severity.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/levels.dart';
import 'package:advice_log/services/local_classifier.dart';
import 'package:advice_log/services/patterns/day_table.dart';
import 'package:flutter_test/flutter_test.dart';

/// One severity scale (0-10, 10 worst, as typed) and levels for energy,
/// mood and sleep (0-10, 10 best), in English and Dutch.
void main() {
  final classifier = LocalClassifier();

  group('severity is stored as typed, 0-10', () {
    test('Dev\'s 3/10 stays 3, never 4', () {
      expect(classifier.estimateSeverity('Lower back pain, 3/10'), 3);
      expect(classifier.estimateSeverity('Rugpijn, 3 van de 10'), 3);
      expect(classifier.estimateSeverity('0/10 today'), 0);
      expect(classifier.estimateSeverity('pain 10 out of 10'), 10);
    });

    test('words map to the same scale', () {
      expect(classifier.estimateSeverity('a mild ache'), 4);
      expect(classifier.estimateSeverity('ondraaglijke pijn'), 10);
    });

    test('an energy, mood or sleep level is not a severity', () {
      expect(classifier.estimateSeverity('energie 1/10'), isNull);
      expect(classifier.estimateSeverity('energy 2/10, mood 3/10'), isNull);
      expect(classifier.estimateSeverity('energie 1/10, hoofdpijn 6/10'), 6);
      expect(classifier.estimateSeverity('slept 4/10, headache 7/10'), 7);
    });
  });

  group('vague numbers count, for the complaint in their clause', () {
    final back = Topic(HealthDomain.pain, 'Back pain');
    final head = Topic(HealthDomain.headache, 'Headache');
    final keys = [
      (key: ComplaintCounts.keyOf(back), topic: back),
      (key: ComplaintCounts.keyOf(head), topic: head),
    ];
    final entry = Chat(
      id: 'a',
      title: 'Back',
      createdAt: DateTime(2026, 12, 1, 9),
      domainId: 'pain',
      tag: 'Back pain',
      otherDomainIds: const ['headache'],
      otherTags: const ['Headache'],
    );
    Map<String, int> rate(String text) =>
        ComplaintSeverity.ofEntry(entry, text, keys);

    test('"een 5 ofzo", "maybe a 6", "rug 5"', () {
      expect(rate('rugpijn, een 5 ofzo'), {'body:back': 5});
      expect(rate('back pain, maybe a 6'), {'body:back': 6});
      expect(rate('rug 5'), {'body:back': 5});
      expect(rate('back 7 I think'), {'body:back': 7});
    });

    test('a rating belongs to the complaint in its clause', () {
      expect(rate('back pain 3/10, headache 7/10'), {
        'body:back': 3,
        'headache': 7,
      });
    });

    test('not a rating: a time, a count or a dose', () {
      expect(rate('back pain since 5'), isEmpty);
      expect(rate('rugpijn sinds 5 dagen'), isEmpty);
      expect(rate('back pain, took 2 paracetamol'), isEmpty);
    });

    test('energy in the message is not the back\'s rating', () {
      expect(rate('energie 1/10, rug 6/10'), {'body:back': 6});
      expect(rate('energy 2/10 and my back hurts'), isEmpty);
    });
  });

  group('levels: energy, mood and sleep, 10 best', () {
    test('read from the words, English and Dutch', () {
      expect(Levels.read('energie 1/10'), (energy: 1, mood: null, sleep: null));
      expect(Levels.read('Mood 7/10 today, energy about 5'), (
        energy: 5,
        mood: 7,
        sleep: null,
      ));
      expect(Levels.read('stemming 3 van de 10, slaap 6/10'), (
        energy: null,
        mood: 3,
        sleep: 6,
      ));
    });

    test('hours of sleep and units are not levels', () {
      expect(Levels.read('slept 6 hours'), (
        energy: null,
        mood: null,
        sleep: null,
      ));
      expect(Levels.read('6 uur geslapen, energie 2 dagen laag'), (
        energy: null,
        mood: null,
        sleep: null,
      ));
    });

    test('stripped before a severity is read', () {
      expect(
        Levels.strip('energie 1/10, hoofdpijn 6/10').trim(),
        isNot(contains('1/10')),
      );
      expect(Levels.strip('hoofdpijn 6/10'), contains('6/10'));
    });

    test('faces and averages', () {
      expect(
        [for (var i = 1; i <= 5; i++) Levels.fromFiveStep(i)],
        [2, 4, 6, 8, 10],
      );
      expect(
        [for (var l = 0; l <= 10; l++) Levels.step(l)],
        [1, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5],
      );
      expect(Levels.average([2, null, 8]), 5);
      expect(Levels.average(const <int?>[null]), isNull);
      expect(Levels.isLow(4), isTrue);
      expect(Levels.isLow(5), isFalse);
      expect(Levels.isLow(null), isNull);
    });
  });

  test('the pattern finder: low mood and energy at 4 or less', () {
    final start = DateTime(2026, 11, 1);
    CheckIn on(int d, {int? mood, int? energy}) => CheckIn(
      day: CheckIn.dayKey(Days.add(start, d)),
      mood: mood,
      energy: energy,
      timestamp: Days.add(start, d).add(const Duration(hours: 21)),
    );
    final table = DayTable.build(
      from: start,
      to: Days.add(start, 3),
      checkIns: [
        on(0, mood: 4, energy: 5),
        on(1, mood: 5, energy: 4),
        on(2, energy: 1),
      ],
    );
    expect(table.rows[0]['mood_low'], isTrue);
    expect(table.rows[0]['energy_low'], isFalse);
    expect(table.rows[1]['mood_low'], isFalse);
    expect(table.rows[1]['energy_low'], isTrue);
    // A level not given stays unknown.
    expect(table.rows[2]['mood_low'], isNull);
    expect(table.rows[2]['energy_low'], isTrue);
  });
}
