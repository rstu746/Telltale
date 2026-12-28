import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/message.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_finder.dart';
import 'package:advice_log/services/insights_calculator.dart';
import 'package:advice_log/services/local_classifier.dart';
import 'package:advice_log/services/period_summary.dart';
import 'package:flutter_test/flutter_test.dart';

Chat _entry(
  String id,
  int day,
  String domain,
  String tag, {
  List<(String, String)> others = const [],
  String? continues,
}) => Chat(
  id: id,
  title: tag,
  createdAt: DateTime(2026, 11, day, 9),
  domainId: domain,
  tag: tag,
  otherDomainIds: [for (final o in others) o.$1],
  otherTags: [for (final o in others) o.$2],
  continuesId: continues,
);

void main() {
  final week = [
    _entry('a', 21, 'pain', 'Rugpijn', others: [('pain', 'Schouderpijn')]),
    // The update on the same episode adds nothing new.
    _entry('b', 22, 'pain', 'Rugpijn', continues: 'a'),
    _entry(
      'c',
      23,
      'pain',
      'Kniepijn',
      others: [('nutrition', 'Cafeïne'), ('headache', 'Duizelig')],
    ),
    _entry(
      'd',
      24,
      'headache',
      'Hoofdpijn',
      others: [
        ('mental', 'Stress'),
        ('mental', 'Suïcidale gedachten'),
        ('pain', 'Nekpijn'),
      ],
    ),
    _entry('e', 25, 'fitness', 'Running'),
  ];

  test('each complaint is counted once per entry, by its own name', () {
    final counts = {
      for (final c in ComplaintCounts.of(week, label: (t) => t.tag))
        c.label: c.count,
    };
    expect(counts, {
      // On the first entry and its update.
      'Rugpijn': 2,
      'Schouderpijn': 1,
      'Kniepijn': 1,
      'Duizelig': 1,
      'Hoofdpijn': 1,
      'Stress': 1,
      'Suïcidale gedachten': 1,
      'Nekpijn': 1,
      'Running': 1,
    });
  });

  test('Insights and the report summary count the same way', () {
    final insights = InsightsCalculator.calculate(
      chats: week,
      checkIns: const [],
      periodDays: 7,
      now: DateTime(2026, 11, 27),
    );
    // Pain: back, shoulder, knee and neck, each one episode.
    expect(
      {for (final e in insights.domainCounts) e.key.id: e.value}['pain'],
      4,
    );
    final summary =
        PeriodSummary(
          translate: (k, {args}) => '$k ${args?.values.join(' ')}',
        ).local(
          PeriodFacts(
            from: DateTime(2026, 11, 20),
            to: DateTime(2026, 11, 27),
            entries: week,
          ),
        );
    expect(summary, isNot(contains('Cafeïne')));
    expect(summary, isNot(contains('Stress / Suïcidale gedachten')));
  });

  test('every update counts, also two on one entry', () {
    expect(
      PeriodFacts(
        from: DateTime(2026, 11, 20),
        to: DateTime(2026, 11, 27),
        entries: week,
        allFollowUps: const [FollowUpOutcome.worse, FollowUpOutcome.better],
      ).allFollowUps,
      [FollowUpOutcome.worse, FollowUpOutcome.better],
    );
  });

  group('what belongs to another complaint', () {
    Future<Set<String?>> parts(String text, {String context = ''}) async => {
      for (final c in await ComplaintFinder().find(text, context: context))
        c.part ?? c.domain.id,
    };

    test('pain behind the eye is the migraine', () async {
      expect(await parts('Migraine terug, pijn achter mn linkeroog'), {
        'headache',
      });
    });

    test('a tight neck and shoulders are part of a tension headache', () async {
      expect(
        await parts(
          'Just tight neck and shoulders.',
          context: 'Tension headache since 3am, band across the forehead',
        ),
        isEmpty,
      );
      // Without a tension headache they are their own complaints.
      expect(
        await parts('Hoofdpijn weer, en mn nek en schouders zitten vast'),
        {'headache', 'neck', 'shoulder'},
      );
    });

    test('"not like a panic attack" is stress, not panic', () async {
      final c = await ComplaintFinder().find(
        'its not like a panic attack i dont think, just stressed out',
      );
      expect(c.map((c) => c.tag), ['Stress']);
    });

    test('a racing heart is logged as palpitations', () async {
      final c = await ComplaintFinder().find('cant sleep, heart going mad');
      expect(c.map((c) => c.tag), contains('Palpitations'));
    });

    test('a question in a later message logs nothing', () async {
      expect(
        await ComplaintFinder().find(
          'kan het door mn rug komen dat ik zo slecht slaap',
          skipQuestions: true,
        ),
        isEmpty,
      );
    });

    test(
      'an ache from carrying is pain, a sprain or a fall an injury',
      () async {
        Future<List<String>> tags(String text) async => [
          for (final c in await ComplaintFinder().find(text)) c.tag,
        ];
        expect(await tags('Mijn rug en pols ook weer ambetant'), [
          'Back pain',
          'Wrist pain',
        ]);
        expect(await tags('wrist hurts from carrying the baby'), [
          'Wrist pain',
        ]);
        expect(await tags('Fell off my bike and my wrist is swollen'), [
          'Wrist injury',
        ]);
        expect(await tags('Enkel verzwikt bij het voetballen'), [
          'Ankle injury',
        ]);
      },
    );

    test('between the shoulder blades is the back', () async {
      expect(
        await parts('mijn rug is ambetant, vooral tussen de schouderbladen'),
        {'back'},
      );
    });

    test('what you did is not a complaint, a rating is', () async {
      expect(
        await parts('Iced the shin, foam rolled calves. Shin down to 2/10'),
        {'shin'},
      );
    });
  });

  test('only taps on the Today card are next-day updates', () {
    Message note(String text) => Message(
      chatId: 'a',
      content: text,
      isByUser: true,
      timestamp: DateTime(2026, 11, 22),
    );
    expect(
      PeriodFacts.outcomesOf([
        note('Update: worse today.'),
        // A typed update copied onto the earlier entry is not a tap.
        note('Update: ankle is way better today, still a bit puffy'),
        note('Update: vandaag beter.'),
      ]),
      [FollowUpOutcome.worse, FollowUpOutcome.better],
    );
  });

  test(
    'worrying, tiredness and low mood are each their own complaint',
    () async {
      final c = await ComplaintFinder().find(
        'Slaap slecht, piekeren over van alles, al weken moe en nergens zin in',
      );
      expect(c.map((c) => c.tag), [
        'Poor sleep',
        'Worrying',
        'Fatigue',
        'Low mood',
      ]);
    },
  );

  test('a headache in other words is a headache', () async {
    for (final text in [
      'Nu voel ik mn hoofd weer',
      'a dull pressure round my forehead',
      'head is thumping again',
    ]) {
      final c = await ComplaintFinder().find(text);
      expect(c.map((c) => c.domain.id), ['headache'], reason: text);
    }
  });

  test('vague words are not a severity', () {
    final c = LocalClassifier();
    expect(c.estimateSeverity('a bit of a headache'), isNull);
    expect(c.estimateSeverity('voel me licht in het hoofd'), isNull);
    expect(c.estimateSeverity('unbearable pain'), 10);
    expect(c.estimateSeverity('pain is 6/10'), 6);
  });
}
