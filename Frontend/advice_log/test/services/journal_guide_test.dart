import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:flutter_test/flutter_test.dart';

/// Resolves keys against the real translation file, so these tests read the
/// texts users will see.
String Function(String, {Map<String, String>? args}) translator(String lang) {
  final data = jsonDecode(
    File('assets/translations/$lang.json').readAsStringSync(),
  );
  return (key, {args}) {
    Object? node = data;
    for (final part in key.split('.')) {
      node = (node as Map)[part];
    }
    var text = node as String;
    args?.forEach((k, v) => text = text.replaceAll('{$k}', v));
    return text;
  };
}

void main() {
  final en = translator('en');
  final guide = JournalGuide(translate: en);

  group('detect', () {
    test('longer phrases win and order follows the text', () {
      expect(
        guide
            .detect("I didn't sleep well, think it's because of my cold")
            .map((s) => s.id),
        ['sleep', 'cold'],
      );
      // "sore throat" is a cold, not pain.
      expect(
        guide
            .detect('Kept waking up, blocked nose and a sore throat')
            .map((s) => s.id),
        ['sleep', 'cold'],
      );
      expect(
        guide
            .detect('Still tired and a bit dizzy, head full of cotton wool')
            .map((s) => s.id),
        ['fatigue', 'dizziness'],
      );
      expect(
        guide
            .detect('Ik heb slecht geslapen en voel me grieperig')
            .map((s) => s.id),
        ['sleep', 'cold'],
      );
      expect(guide.detect('Had a lovely day with friends'), isEmpty);
    });
  });

  group('a day with a cold, without a model', () {
    test('morning: one question, then where to go, then a short note', () {
      const first = "I didn't sleep well, think it's because of my cold";
      final ask = guide.decide(turns: [(true, first)])!;
      expect(ask.step, GuideStep.ask);
      expect(
        guide.compose(ask),
        'Sorry to hear you slept badly. Was it broken sleep, waking up a lot, '
        'or did you sleep through but still wake up tired?',
      );

      final turns = [
        (true, first),
        (false, guide.compose(ask)),
        (true, 'Kept waking up, blocked nose and a sore throat'),
      ];
      final advise = guide.decide(turns: turns)!;
      expect(advise.step, GuideStep.advise);
      // No tips: thanks, and where the notes are for the GP.
      expect(
        guide.compose(advise),
        'Thanks, that helps. ${en('guide.settle')}',
      );

      final note = guide.decide(
        turns: [
          ...turns,
          (false, guide.compose(advise)),
          (true, 'Maybe 5 hours in total'),
        ],
      )!;
      expect(note.step, GuideStep.followUp);
      expect(guide.compose(note), "Got it, I've added that to today's entry.");
    });

    test('afternoon: notes the earlier entry, no advice', () {
      final d = guide.decide(
        turns: [
          (
            true,
            'Ah still feeling tired and a bit dizzy, like my head is full of '
                'cotton wool',
          ),
        ],
        earlier: [
          "I didn't sleep well, think it's because of my cold / Kept waking "
              'up, blocked nose and a sore throat',
        ],
      )!;
      expect(d.step, GuideStep.advise);
      expect(
        guide.compose(d),
        "I've noted this alongside what you logged earlier today. "
        '${en('guide.settle')}',
      );
      // Never what it is or what caused it.
      expect(guide.compose(d), isNot(contains('cold')));
    });

    test('a question from the user gets no other question back', () {
      final d = guide.decide(
        turns: [(true, 'Still tired, should I go to the gym tonight?')],
      )!;
      expect(d.step, GuideStep.advise);
      expect(d.question, isNull);
    });
  });

  test('mentions the GP when it is severe or lasting', () {
    final severe = guide.decide(
      turns: [(true, 'Bad headache for two weeks now, throbbing')],
    )!;
    expect(severe.step, GuideStep.advise); // "throbbing" answers the question
    expect(severe.gpNote, contains('your GP'));
    expect(severe.gpNote, contains(en('guide.visit')));

    // Mild: only "if it doesn't settle".
    final mild = guide.decide(turns: [(true, 'Slight headache, dull')])!;
    expect(mild.gpNote, startsWith(en('guide.settle')));
    expect(mild.gpNote, isNot(contains(en('guide.headache.gp'))));
  });

  test('every situation has complete texts in English and Dutch', () {
    for (final lang in ['en', 'nl']) {
      final t = translator(lang);
      for (final s in JournalGuide.situations) {
        for (final key in ['ack', 'question', 'gp']) {
          expect(t('guide.${s.id}.$key'), isNotEmpty, reason: '$lang $key');
        }
        expect(t('guide.${s.id}.question'), endsWith('?'));
      }
      for (final key in ['settle', 'settle_physio', 'visit', 'noted']) {
        expect(t('guide.$key'), isNotEmpty, reason: '$lang $key');
      }
    }
  });

  test('a category maps to its situation', () {
    expect(JournalGuide.forDomain(HealthDomain.respiratory)!.id, 'cold');
    expect(JournalGuide.forDomain(HealthDomain.injury)!.id, 'injury');
  });

  test('a GP or physio for muscles and joints, the GP otherwise', () {
    final back = guide.decide(
      turns: [(true, 'Hurt my back lifting boxes yesterday, sharp, tips?')],
    )!;
    expect(back.gpNote, contains(en('guide.settle_physio')));
    final sleep = guide.decide(
      turns: [(true, 'Slept badly, kept waking up. Any tips?')],
    )!;
    expect(sleep.gpNote, contains(en('guide.settle')));
    expect(sleep.gpNote, isNot(contains('physio')));
  });

  group('injuries and swelling', () {
    test('recognises sprains, swelling and pain after the gym', () {
      for (final text in [
        'Swollen ankle after football',
        'I think I sprained my wrist',
        'Pain after gym in my shoulder',
        'Knee is inflamed again',
        'Enkel verzwikt bij het hardlopen',
      ]) {
        expect(guide.detect(text).first.id, 'injury', reason: text);
      }
      // These stay where they belong.
      expect(guide.detect('Swollen glands and a sore throat').first.id, 'cold');
      expect(guide.detect('Went to the gym, felt great').first.id, 'exercise');
    });

    test('asks about weight-bearing, then refers, no RICE', () {
      const first = 'Rolled my ankle playing football';
      final ask = guide.decide(turns: [(true, first)])!;
      expect(ask.step, GuideStep.ask);
      expect(
        ask.question,
        'Can you put weight on it and walk, and is it very swollen or bruised?',
      );

      final advise = guide.decide(
        turns: [
          (true, first),
          (false, guide.compose(ask)),
          (true, 'I can walk on it but it is a bit swollen'),
        ],
      )!;
      expect(advise.step, GuideStep.advise);
      expect(advise.urgentNote, isNull);
      final text = guide.compose(advise);
      expect(text, contains(en('guide.settle_physio')));
      for (final tip in ['RICE', 'ice', 'paracetamol', 'buprofen']) {
        expect(text, isNot(contains(tip)));
      }
      final painful = guide.compose(
        guide.decide(
          turns: [(true, 'Rolled my ankle, it is really painful and swollen')],
        )!,
      );
      expect(painful, isNot(contains('paracetamol')));
      expect(painful, isNot(contains('buprofen')));
    });

    test("can't walk on it: get it checked today, no questions first", () {
      final d = guide.decide(
        turns: [(true, "Twisted my ankle and I can't put any weight on it")],
      )!;
      expect(d.step, GuideStep.advise);
      expect(d.question, isNull);
      expect(
        d.urgentNote,
        startsWith("Not being able to walk or put weight on it"),
      );
      expect(d.gpNote, isNull);
      final text = guide.compose(d);
      expect(text, contains('an emergency department'));
      expect(text, isNot(contains('RICE')));
      expect(text, isNot(contains('rest it')));

      final nl = JournalGuide(
        translate: translator('nl'),
      ).decide(turns: [(true, 'Enkel verzwikt, ik kan er niet op staan')])!;
      expect(nl.urgentNote, contains('spoedeisende hulp'));
    });

    test('a sore knee that can still be walked on is not urgent', () {
      final d = guide.decide(turns: [(true, 'Knee hurts after a long walk')])!;
      expect(d.urgentNote, isNull);
    });
  });

  test('the direct tone leaves out the sympathetic opener', () {
    final d = guide.decide(turns: [(true, 'Rolled my ankle, it is swollen')])!;
    expect(guide.compose(d), startsWith('Ouch, sorry to hear that.'));
    expect(
      guide.compose(d, brief: true),
      isNot(startsWith('Ouch, sorry to hear that.')),
    );
    expect(guide.compose(d, brief: true), isNotEmpty);
  });

  test('the direct tone never gives an empty reply', () {
    const first = 'Rugpijn na het werk, stijf';
    final nl = JournalGuide(translate: translator('nl'));
    final advice = nl.decide(turns: [(true, first)])!;
    final next = nl.decide(
      turns: [
        (true, first),
        (false, nl.compose(advice, brief: true)),
        (true, 'ja 7 van de 10 denk ik'),
      ],
    )!;
    expect(nl.compose(next, brief: true), isNotEmpty);
  });

  group('fixes from tester reviews', () {
    test('a migraine where light "hurts" is a headache', () {
      final found = guide.detect(
        'Migraine on the left side and light hurts my eyes',
      );
      expect(found.map((s) => s.id), ['headache']);
      final injury = guide.detect('Rolled my ankle, it hurts');
      expect(injury.map((s) => s.id), ['injury']);
    });

    test('the GP note appears once per entry', () {
      const first = 'Bad headache for two weeks now, throbbing, 8/10';
      final advice = guide.decide(turns: [(true, first)])!;
      expect(advice.gpNote, isNotNull);
      final again = guide.decide(
        turns: [
          (true, first),
          (false, guide.compose(advice)),
          (true, 'Should I lie down for a bit?'),
        ],
      )!;
      expect(again.gpNote, isNull);
    });

    test('"if it doesn\'t settle" is said once per entry', () {
      const first = 'Slept badly, kept waking up at 3';
      final advice = guide.decide(turns: [(true, first)])!;
      expect(advice.gpNote, contains(en('guide.settle')));
      final again = guide.decide(
        turns: [
          (true, first),
          (false, guide.compose(advice)),
          (true, 'How can I sleep better?'),
        ],
      )!;
      expect(again.gpNote, isNull);
    });

    test('a shoulder is asked about moving it, not walking on it', () {
      final shoulder = guide.decide(
        turns: [(true, 'Pain after the gym in my right shoulder')],
      )!;
      expect(
        shoulder.question,
        'Can you move it and use it normally, and is it very swollen or bruised?',
      );
      final arm = guide.decide(
        turns: [(true, "Hurt my wrist at the gym and can't move it")],
      )!;
      expect(arm.urgentNote, startsWith("Not being able to move or use it"));
    });

    test('"it hurts" after an injury is noted', () {
      const first = 'Rolled my ankle on my run, it is swollen';
      final advice = guide.decide(turns: [(true, first)])!;
      final note = guide.decide(
        turns: [
          (true, first),
          (false, guide.compose(advice)),
          (true, 'I can walk on it but it hurts'),
        ],
      )!;
      expect(note.step, GuideStep.followUp);
      expect(guide.compose(note), isNot(contains('rather than resting')));
    });

    test('asking about medicine brings no medicine note', () {
      const first = 'Migraine, throbbing on the left side';
      final advice = guide.decide(turns: [(true, first)])!;
      final again = guide.decide(
        turns: [
          (true, first),
          (false, guide.compose(advice)),
          (true, 'Should I take something for it?'),
        ],
      )!;
      expect(guide.compose(again), isNot(contains('paracetamol')));
    });

    test('the urgent reply stays short', () {
      final d = guide.decide(
        turns: [(true, "Twisted my knee and I can't put weight on it")],
      )!;
      expect(d.gpNote, isNull);
      expect(guide.compose(d), isNot(contains(en('guide.settle_physio'))));
    });

    test("thanks only when they answered our question", () {
      const first = 'Rolled my ankle playing football';
      final ask = guide.decide(turns: [(true, first)])!;
      final question = guide.decide(
        turns: [
          (true, first),
          (false, guide.compose(ask)),
          (true, 'Should I still go running?'),
        ],
      )!;
      expect(question.ack, isNot('Thanks, that helps.'));
    });
  });

  test('topics outside the guide are left to the assistant', () {
    expect(guide.decide(turns: [(true, 'Had a lovely day')]), isNull);
  });

  group('round 8 replies', () {
    GuideDecision d(String text) => guide.decide(turns: [(true, text)])!;

    test('a knee that is worse and unstable: have it checked', () {
      final knee = d(
        'Knee is worse than yesterday, a bit swollen and unstable on the '
        'stairs. Tips?',
      );
      expect(knee.gpNote, contains(en('guide.check_joint')));
      // Comparing two places is not getting worse.
      expect(
        d('Back is worse than my shoulder, tips?').gpNote ?? '',
        isNot(contains(en('guide.check_joint'))),
      );
    });
  });

  group('period cramps get their own reply, never "your stomach"', () {
    for (final (lang, text) in [
      ('en', 'period started. cramps 8/10, took 2 ibuprofen and a paracetamol'),
      ('en', 'Bad period pain today, tips?'),
      ('nl', 'Ongesteld en buikkrampen, 7 van de 10. Tips?'),
      ('nl', 'Menstruatiepijn vandaag, wat helpt?'),
    ]) {
      test('$lang: "$text"', () {
        final t = translator(lang);
        final g = JournalGuide(translate: t);
        // The stomach texts ("your stomach is playing up") and the general
        // pain ones never appear.
        final stomach = [
          for (final k in [
            'guide.stomach.ack',
            'guide.stomach.gp',
            'guide.pain.ack',
          ])
            t(k),
        ];
        for (final understood in ['stomach', 'pain']) {
          final d = g.decide(turns: [(true, text)], understood: understood)!;
          expect(d.primary.id, 'period_pain');
          final reply = g.compose(d);
          for (final s in stomach) {
            expect(reply, isNot(contains(s)));
          }
          expect(reply, startsWith(t('guide.period_pain.ack')));
        }
      });
    }

    test('a stomach ache without a period keeps the stomach reply', () {
      final d = guide.decide(turns: [(true, 'Stomach cramps after lunch')])!;
      expect(d.primary.id, 'stomach');
    });
  });
}
