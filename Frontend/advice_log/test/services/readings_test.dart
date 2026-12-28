import 'package:advice_log/models/chat.dart';
import 'package:advice_log/services/readings.dart';
import 'package:flutter_test/flutter_test.dart';

List<String> _found(String text) => [for (final r in Readings.find(text)) '$r'];

void main() {
  group('readings that count', () {
    final cases = <String, List<String>>{
      // Dutch, with decimal commas.
      'Nuchter glucose vanochtend 7,8 mmol/l. Bloeddruk 148/92, pols 71.': [
        'glucose 7.8',
        'blood pressure 148/92',
        'pulse 71',
      ],
      'Bloeddruk vanochtend 152/94, pols 68. Glucose nuchter 6,9.': [
        'blood pressure 152/94',
        'pulse 68',
        'glucose 6.9',
      ],
      'bloeddruk 152 over 94': ['blood pressure 152/94'],
      'Bloeddruk gemeten: 139 op 88.': ['blood pressure 139/88'],
      'RR 160/95 bij de huisarts': ['blood pressure 160/95'],
      'Bovendruk en onderdruk: 141/87 mmHg': ['blood pressure 141/87'],
      'Mijn bloedsuiker was 5,4 voor het ontbijt': ['glucose 5.4'],
      'suiker 6.9': ['glucose 6.9'],
      'Suiker nuchter 8,2, iets hoger dan normaal': ['glucose 8.2'],
      'Glucose om 07.15 u 6,9.': ['glucose 6.9'],
      'Glucose 2 uur na het eten 9,1': ['glucose 9.1 after eating'],
      '7,8 mmol vanochtend': ['glucose 7.8'],
      'hartslag 72 en voel me prima': ['pulse 72'],
      'Hartslag in rust 52 vanochtend.': ['pulse 52'],
      'Rusthartslag 49, lekker uitgerust': ['pulse 49'],
      'Polsslag van 88 na het opstaan': ['pulse 88'],
      'Koorts: 38,2 graden.': ['temperature 38.2'],
      '38,2 graden vanochtend, voel me beroerd': ['temperature 38.2'],
      'Koorts vannacht, vanochtend nog 37,9.': ['temperature 37.9'],
      'Temperatuur 37,4': ['temperature 37.4'],
      // English.
      'temp 37.8 on the thermometer': ['temperature 37.8'],
      'Temp 39 this morning, shivery': ['temperature 39.0'],
      'Fever of 38.5 last night': ['temperature 38.5'],
      'resting HR 48': ['pulse 48'],
      'Resting HR 48 this morning, legs heavy after the long run': ['pulse 48'],
      'pulse 68': ['pulse 68'],
      'Pulse rate is 64.': ['pulse 64'],
      'heart rate 70 when I woke up': ['pulse 70'],
      '71 bpm sitting on the sofa': ['pulse 71'],
      'BP 128/82, pulse 66': ['blood pressure 128/82', 'pulse 66'],
      'Blood pressure 152 over 94 again': ['blood pressure 152/94'],
      'blood sugar 5.6 before breakfast': ['glucose 5.6'],
      'BG 5.4': ['glucose 5.4'],
      'Blood glucose was 11.2 after dinner': ['glucose 11.2 after eating'],
      'Sugar 6.1 fasting': ['glucose 6.1'],
      // A statement before the question counts.
      'Bloeddruk 148/92, is dat te hoog?': ['blood pressure 148/92'],
      'My BP was 150/95, should I be worried?': ['blood pressure 150/95'],
      // The same reading twice is one reading.
      'Pols 71. Ja echt, pols 71.': ['pulse 71'],
    };
    for (final e in cases.entries) {
      test(e.key, () => expect(_found(e.key), e.value));
    }
  });

  group('numbers that are not readings', () {
    for (final text in [
      // Dates, scores, times.
      'Bloeddruk meten op 28/11 bij de huisarts',
      'Pain 3/10 today, blood pressure fine',
      'Hoofdpijn 6 op 10, bloeddruk moet ik nog meten',
      'Om 07.15 u wakker, glucose nog niet gemeten',
      'Appointment at 14.30 about my blood pressure',
      'Bloeddruk afspraak 12/12/2026',
      // Distances, doses, other units.
      'Ran 5,4 km, avg HR 158, max HR 176.',
      'Tempo run, avg HR 158.',
      'Easy 10k, heart rate 145 most of the way',
      'Na het fietsen pols 120',
      'Metformine 500 mg bij het ontbijt, suiker nog niet gemeten',
      'Twee klontjes suiker in de koffie, suiker 2 klontjes',
      'sugar in my tea, 2 spoons',
      'HbA1c 53 mmol/mol bij de praktijkondersteuner',
      'Glucose 7,2% volgens het lab',
      'glucose 140 mg/dl',
      'Pols 3 dagen dik en pijnlijk',
      'Mijn pols 40 minuten gekoeld',
      'temp 39 hours this week at the warehouse',
      // Targets, limits, ranges, negations.
      'De huisarts wil dat mijn suiker onder de 7 blijft',
      'Streefwaarde bloeddruk 140/90',
      'Target for my sugar is 4 to 7 before meals',
      'Glucose tussen 4 en 7 is goed zegt de POH',
      'Below 135/85 is normal for home readings',
      'No fever, not even 37.5',
      'Als mijn suiker boven 10 komt moet ik bellen',
      'If my temperature goes to 38.5 I should call',
      // Questions and plans.
      'Should I check my blood pressure?',
      'Is 148/92 too high?',
      'Is een glucose van 7,8 te hoog?',
      'Moet ik mijn bloeddruk vaker meten?',
      'Morgen bloeddruk meten, doel 135/85',
      'Going to check my BP tomorrow, last time it was fine',
      // The weather, a joint, a bath.
      'Buiten 35 graden, veel gedronken',
      '36 degrees outside, heatwave',
      'Knie kan ik maar 40 graden buigen',
      'Bath water 38.5 degrees, lovely',
      // Numbers with no word for what they are.
      'Slept 7.5 hours, felt ok',
      '148/92',
      'Vanochtend 7,8',
      'Week 38 of the pregnancy, feeling fine',
      'Licht verhoogde bloeddruk, geen bloeddrukpillen.',
    ]) {
      test(text, () => expect(_found(text), isEmpty));
    }
  });

  test('implausible values are left out', () {
    expect(_found('Bloeddruk 300/92'), isEmpty);
    expect(_found('Bloeddruk 92/148'), isEmpty);
    expect(_found('Bloeddruk 120/30'), isEmpty);
    expect(_found('pols 15'), isEmpty);
    expect(_found('pols 250'), isEmpty);
    expect(_found('glucose 48'), isEmpty);
    expect(_found('glucose 1.2'), isEmpty);
    expect(_found('temp 45'), isEmpty);
    expect(_found('temp 33.5'), isEmpty);
    // A pulse is a whole number.
    expect(_found('pols 71,5'), isEmpty);
  });

  test('numbers in Dutch get a decimal comma', () {
    final r = Readings.find('Glucose 7,8, bloeddruk 148/92, temp 37.8');
    expect(
      [for (final x in r) Readings.number(x, languageCode: 'nl')],
      ['7,8', '148/92', '37,8'],
    );
    expect([for (final x in r) Readings.number(x)], ['7.8', '148/92', '37.8']);
  });

  test('readings keep the time of their entry', () {
    final a = Chat(
      id: 'a',
      title: 'a',
      createdAt: DateTime(2026, 12, 1, 7, 30),
    );
    final b = Chat(
      id: 'b',
      title: 'b',
      createdAt: DateTime(2026, 12, 3, 7, 15),
    );
    final texts = {
      'a': 'Nuchter glucose vanochtend 7,8 mmol/l. Bloeddruk 148/92, pols 71.',
      'b': 'Bloeddruk vanochtend 152/94, pols 68. Glucose nuchter 6,9.',
    };
    final readings = Readings.fromEntries([b, a], textOf: (c) => texts[c.id]!);
    expect(readings.map((r) => r.entryId), ['a', 'a', 'a', 'b', 'b', 'b']);
    expect(readings.first.at, DateTime(2026, 12, 1, 7, 30));

    final summaries = ReadingSummary.of(readings);
    expect(summaries.map((s) => s.kind), [
      ReadingKind.bloodPressure,
      ReadingKind.pulse,
      ReadingKind.glucose,
    ]);
    final bp = summaries.first;
    expect(bp.count, 2);
    expect(Readings.number(bp.latest), '152/94');
    expect(Readings.number(bp.average), '150/93');
    final glucose = summaries.last;
    expect(Readings.number(glucose.average, languageCode: 'nl'), '7,4');
  });

  test('summaries describe, never compare with a reference', () {
    final s = ReadingSummary(ReadingKind.glucose, const [
      Reading(ReadingKind.glucose, 11.2, afterMeal: true),
    ]);
    expect(s.count, 1);
    expect(Readings.number(s.average), '11.2');
    expect(Readings.number(s.highest), '11.2');
  });

  test('glucose belongs to diabetes when the user has it', () {
    expect(
      Readings.glucoseCondition(['POTS', 'Diabetes type 2']),
      'Diabetes type 2',
    );
    expect(Readings.glucoseCondition(['Suikerziekte']), 'Suikerziekte');
    expect(Readings.glucoseCondition(['Migraine']), isNull);
  });
}
