import 'dart:convert';
import 'dart:io';

import 'package:advice_log/services/care_country.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/message.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/good_day.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/mood_support.dart';
import 'package:advice_log/services/reply_fold.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:flutter_test/flutter_test.dart';

String Function(String, {Map<String, String>? args}) _translator(String lang) {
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

/// Replies that don't ask what was told, no tips or medicine notes, where
/// to go when it keeps coming back, and the safety checks around low mood
/// and panic.
void main() {
  // The numbers of the UK unless a test picks another country.
  setUp(() => CareCountry.debugOverride = CareCountry.uk);
  tearDown(() => CareCountry.debugOverride = null);

  final en = _translator('en');
  final nl = _translator('nl');
  final guideEn = JournalGuide(translate: en);
  final guideNl = JournalGuide(translate: nl);

  AssistantService service(String lang) => AssistantService(
    engine: () => null,
    guided: GuidedAssistant(translate: _translator(lang)),
    guide: JournalGuide(translate: _translator(lang)),
    answers: () async =>
        AnswerLibrary.fromJson(File(AnswerLibrary.asset).readAsStringSync()),
  );

  Chat entry(String domain, String tag, {List<String> others = const []}) =>
      Chat(
        id: 'c',
        title: 'Entry',
        createdAt: DateTime(2026, 12),
        domainId: domain,
        tag: tag,
      );

  Future<({String step, String text})> replyTo(
    List<String> said, {
    String lang = 'en',
    Chat? chat,
  }) async {
    final c = chat ?? Chat(id: 'c', title: 'Entry', createdAt: DateTime(2026));
    final r = await service(lang).replyFor(
      ReplyInput(
        chat: c,
        history: [
          for (final (i, text) in said.indexed)
            Message(
              chatId: c.id,
              content: text,
              timestamp: DateTime(2026, 12, 1, 9, i),
              isByUser: i.isEven,
            ),
        ],
        profile: const UserProfile(),
        related: const [],
        safety: SafetyService().assess(said.last),
        languageCode: lang,
      ),
    );
    return (step: r.step, text: r.reply.text);
  }

  test('fold markers', () {
    final text = 'Short. ${ReplyFold.wrap('Long warnings.')} After.';
    expect(ReplyFold.has(text), isTrue);
    expect(ReplyFold.plain(text), 'Short. Long warnings. After.');
    expect(ReplyFold.parts(text), [
      ('Short. ', false),
      ('Long warnings.', true),
      (' After.', false),
    ]);
  });

  group('the app does not ask what it was told', () {
    test('the same knee yesterday: advice, not the question (nl, en)', () {
      final nlDay2 = guideNl.decide(
        turns: [
          (true, 'De knie is slechter dan gisteren, vannacht wakker geworden'),
        ],
        recent: ['Na de middagwandeling met de hond pijn in de rechterknie'],
      )!;
      expect(nlDay2.step, isNot(GuideStep.ask));
      expect(nlDay2.question, isNull);
      final enDay2 = guideEn.decide(
        turns: [(true, 'My knee is sore again today')],
        recent: ['Knee started hurting after the walk yesterday'],
      )!;
      expect(enDay2.question, isNull);
      // Another part of the body is a new complaint: asked.
      final back = guideEn.decide(
        turns: [(true, 'My back is sore today')],
        recent: ['Knee started hurting after the walk yesterday'],
      )!;
      expect(back.step, GuideStep.ask);
    });

    test('the cause was given: only what it is like is asked', () {
      expect(
        guideEn
            .decide(turns: [(true, 'Back is sore from deadlifts yesterday')])!
            .question,
        en('guide.pain.question_kind'),
      );
      expect(
        guideNl
            .decide(
              turns: [(true, 'Mijn schouder doet pijn na het tuinieren')],
            )!
            .question,
        nl('guide.pain.question_kind'),
      );
      // What it is like was told: no question at all.
      expect(
        guideEn
            .decide(turns: [(true, 'Sharp pain in my shoulder today')])!
            .question,
        isNull,
      );
    });

    test('a headache: "where is it?" not asked when told', () {
      // Told (Femke): advice straight away, in Dutch too.
      for (final said in [
        'Hoofdpijn sinds vanochtend, aan één kant, bonkend',
        'Migraine terug om 3 uur, pijn achter mn linkeroog',
        'Hoofdpijn, drukkend bij mijn voorhoofd',
      ]) {
        expect(
          guideNl.decide(turns: [(true, said)])!.question,
          isNull,
          reason: said,
        );
      }
      expect(
        guideEn.decide(turns: [(true, 'Throbbing headache today')])!.question,
        isNull,
      );
      expect(
        guideEn.decide(turns: [(true, 'Headache today')])!.question,
        en('guide.headache.question'),
      );
      // A headache like the one two days ago: not asked again.
      final again = guideNl.decide(
        turns: [(true, 'Nu voel ik mn hoofd weer')],
        recent: ['Migraine terug om 3 uur, pijn achter mn linkeroog'],
      )!;
      expect(again.question, isNull);
    });

    test('low mood: how long, unless that is known (en, nl)', () {
      expect(
        guideEn
            .decide(
              turns: [(true, 'Feeling really low today, I cried at work')],
            )
            ?.question,
        en('guide.stress.question_mood'),
      );
      expect(
        guideNl
            .decide(
              turns: [
                (
                  true,
                  'Vandaag voel ik mij precies een beetje leeg en triestig, '
                      'slecht geslapen',
                ),
              ],
            )
            ?.question,
        nl('guide.stress.question_mood'),
      );
      // "Al weken": known, so no sleep question either (Anouk).
      final weeks = guideNl.decide(
        turns: [(true, 'Slaap slecht, al weken moe en nergens zin in')],
      )!;
      expect(weeks.question, isNull);
    });
  });

  group('when it keeps coming back', () {
    test('"happens most long runs": the GP or a sports physio', () {
      final first =
          '18 miles this morning, felt lightheaded for 10 mins after I '
          'stopped, legs sore. Any tips?';
      final advice = guideEn.decide(turns: [(true, first)])!;
      final d = guideEn.decide(
        turns: [
          (true, first),
          (false, guideEn.compose(advice)),
          (
            true,
            'Also stomach was rough from about mile 14. Happens most long '
                'runs tbh',
          ),
        ],
      )!;
      expect(d.gpNote, contains(en('guide.run_recurring')));
      expect(guideEn.compose(d), isNot(contains('gel')));
      final n = guideNl.decide(
        turns: [
          (
            true,
            'Buikpijn tijdens de duurloop, dat heb ik bij elke duurloop. '
                'Tips?',
          ),
        ],
      )!;
      expect(n.gpNote, contains(nl('guide.run_recurring')));
    });
  });

  group('low mood that lasts: where to get support', () {
    test('weeks, several days, or logged on three days', () {
      final now = DateTime(2026, 12, 5);
      expect(
        MoodSupport.due(now: (now, 'Feeling low for weeks now'), earlier: []),
        'weeks',
      );
      expect(
        MoodSupport.due(
          now: (now, 'al weken moe en nergens zin in'),
          earlier: [],
        ),
        'weeks',
      );
      expect(
        MoodSupport.due(
          now: (now, 'Voel me leeg, dat gebeurt nu al een paar dagen'),
          earlier: [],
        ),
        'days',
      );
      expect(
        MoodSupport.due(
          now: (now, 'feeling down again'),
          earlier: [
            (DateTime(2026, 12, 3), 'Feeling low and flat'),
            (DateTime(2026, 12, 1), 'I cried at work, feeling sad'),
          ],
        ),
        'days',
      );
      // One day, or no low mood today: nothing.
      expect(
        MoodSupport.due(now: (now, 'feeling a bit down'), earlier: []),
        isNull,
      );
      expect(
        MoodSupport.due(
          now: (now, 'Lie down after lunch, low back pain'),
          earlier: [(DateTime(2026, 12, 3), 'Feeling low')],
        ),
        isNull,
      );
    });

    test('the line names the GP and the lines (en, nl, a new parent)', () {
      final g = GuidedAssistant(translate: en);
      expect(g.moodSupport('weeks'), contains('GP'));
      expect(g.moodSupport('weeks'), contains('a crisis line in your country'));
      expect(g.moodSupport('weeks'), isNot(contains('116 123')));
      final n = GuidedAssistant(translate: nl);
      CareCountry.debugOverride = CareCountry.nl;
      final days = n.moodSupport('days', parent: true);
      expect(days, contains('huisarts'));
      expect(days, contains('een crisislijn in je land'));
      expect(days, isNot(contains('113')));
      expect(days, contains('Kind en Gezin'));
      // No numbers, so Belgium reads the same as the Netherlands.
      CareCountry.debugOverride = CareCountry.be;
      expect(n.moodSupport('days', parent: true), days);
      expect(MoodSupport.aboutParent('de kleine ligt aan de borst'), isTrue);
    });
  });

  group('panic: never talked down', () {
    const sam =
        "it's not pain in my chest, more tight and fluttery like I can't get "
        "a proper breath, I get it when I'm panicky. it eased off after about "
        '20 mins sitting in the car';

    test('panic logged before: a tight chest is still urgent', () {
      final s = SafetyService();
      expect(s.assessAll([sam]), SafetyLevel.emergency);
      expect(
        s.assessAll([
          'Had a panic attack on the bus, felt anxious all day',
          sam,
        ]),
        SafetyLevel.emergency,
      );
    });

    test('the emergency number is said once in a message, not twice', () async {
      final r = await replyTo([
        "it's not pain in my chest, more tight, like I can't breathe",
        'guided.emergency',
        'What can I do about palpitations?',
      ]);
      expect(r.step, 'earlier_alarm');
      expect(
        RegExp('emergency number').allMatches(r.text).length,
        1,
        reason: r.text,
      );
    });
  });

  group('a good day gets no "anything bothering you?"', () {
    test('felt lush, voel me top (en, nl)', () async {
      final good = entry('wellbeing', 'Good day');
      final r = await replyTo([
        'Good day today!! walked along the Taff after work and felt lush, '
            'hardly anxious at all',
      ], chat: good);
      expect(r.text, isNot(contains(en('guided.check_in'))));
      final n = await replyTo(
        ['Voel me top vandaag, lekker gewandeld'],
        lang: 'nl',
        chat: good,
      );
      expect(n.text, isNot(contains(nl('guided.check_in'))));
      expect(
        GoodDay.feltGood('Great session at the gym, new squat PR'),
        isFalse,
      );
      expect(GoodDay.feltGood('felt lush'), isTrue);
    });
  });

  group('a health question goes to the GP, not answered', () {
    for (final (lang, question, answer) in [
      (
        'nl',
        'Ik word duizelig als ik opsta, wat kan ik doen?',
        'Het is draaierig noch misselijk, meer licht in het hoofd',
      ),
      (
        'en',
        'I get dizzy when I stand up, what can I do?',
        "It's more light-headed, it lasts about 10 seconds",
      ),
    ]) {
      test(lang, () async {
        final t = _translator(lang);
        final first = await replyTo([question], lang: lang);
        expect(first.step, 'unanswered');
        expect(first.text, contains(t('questions.cant_answer')));
        expect(first.text, contains(t('questions.add_offer')));
        // An answer to the app's question is logged, not answered.
        final asked = '${first.text}\n\n${t('guide.dizziness.question')}';
        final r = await replyTo([question, asked, answer], lang: lang);
        expect(r.text, isNot(contains(t('questions.cant_answer'))));
        // The same question again: the GP again, never "see above".
        final same = await replyTo([
          question,
          first.text,
          question,
        ], lang: lang);
        expect(same.text, contains(t('questions.cant_answer')));
      });
    }
  });

  group('"can I play on Wednesday?" on a leg injury', () {
    test('no checklist: a question for the GP or physio', () async {
      final r = await replyTo([
        'ankle is way better today, still a bit puffy',
        'guide.noted',
        'can i play on wednesday or is that dumb',
      ]);
      expect(r.text, contains(en('questions.cant_answer')));
      expect(r.text, isNot(contains('hop')));
    });
  });

  group('a model reply stays with the parts of the body named', () {
    test('a wrist entry: no sentences about the back (nl, en)', () {
      expect(
        AssistantService.onlyNamedParts(
          'Dat klinkt vervelend. Doe wat oefeningen voor je rug om die '
              'spanning te verminderen. Rust je pols waar het kan.',
          'Mijn pols doet zeer, links, als ik de fles vastneem',
        ),
        'Dat klinkt vervelend. Rust je pols waar het kan.',
      );
      expect(
        AssistantService.onlyNamedParts(
          'Sorry about your wrist. Stretch your back gently. If your neck '
              'goes numb, see your GP.',
          'My wrist hurts when I lift the kettle',
        ),
        'Sorry about your wrist. If your neck goes numb, see your GP.',
      );
    });
  });
}
