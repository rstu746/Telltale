import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/conditions.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/good_day.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/period_summary.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

String Function(String, {Map<String, String>? args}) _english() {
  final data = jsonDecode(
    File('assets/translations/en.json').readAsStringSync(),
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

/// The questions this file is about: is it part of a condition, how did
/// it come on. What a complaint is like has its own tests
/// (symptom_details_test.dart).
extension on ChatRepository {
  List<ClarifyQuestion> openOld(Chat chat) => [
    for (final q in openQuestions(chat))
      if (q.kind != ClarifyKind.detail) q,
  ];
}

void main() {
  late Directory dir;
  late ChatRepository repo;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_conditions');
    await Database.initForTesting(dir.path);
    repo = ChatRepository(
      AssistantService(
        engine: () => null,
        guided: GuidedAssistant(translate: _english()),
        guide: JournalGuide(translate: _english()),
      ),
      SettingsRepository(),
    );
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('a corrected back ache stays pain and part of POTS next time', () async {
    await Conditions.add('POTS');
    final first = await repo.sendMessage(
      content: 'Strained my back again, it aches all day',
      languageCode: 'en',
    );
    final chat = first.chat.chat;
    final back = chat.topics.firstWhere(
      (t) => t.tag.toLowerCase().contains('back'),
    );
    // Whatever the app guessed, the user says: pain, part of my POTS.
    final pain = Conditions.switchKind(back, HealthDomain.pain, 'en');
    await repo.confirmClassification(
      chat.id,
      domain: pain.domain,
      tag: pain.tag,
      others: const [],
      links: const {'body:back': 'POTS'},
    );

    final next = await repo.sendMessage(
      content: 'Strained my back on the stairs, it aches again',
      languageCode: 'en',
    );
    final later = next.chat.chat;
    final backLater = later.topics.firstWhere(
      (t) => t.tag.toLowerCase().contains('back'),
    );
    expect(backLater.domain, HealthDomain.pain);
    expect(later.conditionLinks['body:back'], 'POTS');
  });

  test('"strained my back again" is the back', () async {
    final r = await repo.sendMessage(
      content: 'Strained my back again, it aches all day',
      languageCode: 'en',
    );
    expect(
      r.chat.chat.topics.map((t) => t.tag.toLowerCase()),
      contains(contains('back')),
    );
  });

  test('a real injury is still an injury', () async {
    final applied = Conditions.apply([
      const Topic(HealthDomain.injury, 'Back injury'),
    ], 'Fell down the stairs and landed on my back');
    expect(applied.topics.single.domain, HealthDomain.injury);
  });

  test('Insights and the report show what is linked', () {
    final entries = [
      for (final day in [20, 22, 25])
        Chat(
          id: 'e$day',
          title: 'Back',
          createdAt: DateTime(2026, 11, day, 9),
          domainId: 'pain',
          tag: 'Back pain',
          conditionLinks: const {'body:back': 'POTS'},
        ),
    ];
    final lines = PeriodSummary(translate: _english()).localLines(
      PeriodFacts(
        from: DateTime(2026, 11, 19),
        to: DateTime(2026, 11, 26),
        entries: entries,
      ),
    );
    expect(
      lines,
      contains('Linked by the patient to POTS: Back pain (3 days, 3 entries).'),
    );
    final report = ReportBuilder(translate: _english()).build(
      chats: entries,
      checkIns: const [],
      options: ReportOptions(
        from: DateTime(2026, 11, 19),
        to: DateTime(2026, 11, 26),
      ),
      conditions: const ['POTS'],
      fallbackSummaries: const {},
    );
    // In the header, and the complaint counted under the condition.
    expect(report, contains('Entries on 3 of 8 days – conditions noted: POTS'));
    expect(report, matches(RegExp(r'\nPOTS · Back +3 +2 ')));
  });

  group('asking instead of guessing', () {
    test('with POTS noted: is it part of it? then remembered', () async {
      await Conditions.add('POTS');
      final r = await repo.sendMessage(
        content: 'My back aches today and I felt dizzy standing up',
        languageCode: 'en',
      );
      var chat = r.chat.chat;
      var questions = repo.openOld(chat);
      expect(questions.first.kind, ClarifyKind.condition);
      // Part of POTS: linked, and no question how the back came on.
      while (questions.isNotEmpty &&
          questions.first.kind == ClarifyKind.condition) {
        chat = (await repo.answerQuestion(
          chat.id,
          questions.first,
          const ClarifyAnswer.partOf('POTS'),
        )).chat;
        questions = repo.openOld(chat);
      }
      expect(chat.conditionLinks.values, everyElement('POTS'));
      // Next time: linked straight away, nothing asked.
      final next = await repo.sendMessage(
        content: 'Back aches again and dizzy when I stand',
        languageCode: 'en',
      );
      expect(next.chat.chat.conditionLinks['body:back'], 'POTS');
      expect(repo.openOld(next.chat.chat), isEmpty);
    });

    test('a back ache without a cause: asked once, then remembered', () async {
      final r = await repo.sendMessage(
        content: 'My lower back aches today',
        languageCode: 'en',
      );
      final questions = repo.openOld(r.chat.chat);
      expect(questions.single.kind, ClarifyKind.cause);
      final after = await repo.answerQuestion(
        r.chat.chat.id,
        questions.single,
        ClarifyAnswer.byItself,
      );
      expect(after.chat.topics.first.domain, HealthDomain.pain);
      final next = await repo.sendMessage(
        content: 'Lower back aches again',
        languageCode: 'en',
      );
      expect(repo.openOld(next.chat.chat), isEmpty);
    });

    test('only what could belong to the condition is asked about', () async {
      await Conditions.add('Arthritis');
      final r = await repo.sendMessage(
        content: 'Knee aches again, and I have a cold with a sore throat',
        languageCode: 'en',
      );
      final questions = repo.openOld(r.chat.chat);
      // The knee: part of arthritis? Not "did something happen" as well,
      // and nothing about the cold.
      expect(questions.map((q) => (q.kind, q.key)), [
        (ClarifyKind.condition, 'body:knee'),
      ]);
      expect(Clarifier.conditionsFor('respiratory', ['Arthritis']), isEmpty);
      expect(Clarifier.conditionsFor('respiratory', ['Asthma']), ['Asthma']);
      expect(Clarifier.conditionsFor('dizziness', ['POTS']), ['POTS']);
      expect(Clarifier.conditionsFor('dizziness', ['Arthritis']), isEmpty);
      for (final k in ['stress', 'heart', 'sleep']) {
        expect(Clarifier.conditionsFor(k, ['IBS']), isEmpty, reason: k);
      }
      expect(Clarifier.conditionsFor('digestive', ['IBS']), ['IBS']);
    });

    test('a question passed over twice is not asked again', () async {
      await Conditions.add('Arthritis');
      for (var i = 0; i < 2; i++) {
        final r = await repo.sendMessage(
          content: 'My knee aches today',
          languageCode: 'en',
        );
        expect(repo.openOld(r.chat.chat), isNotEmpty);
      }
      final third = await repo.sendMessage(
        content: 'My knee aches today',
        languageCode: 'en',
      );
      expect(
        repo
            .openOld(third.chat.chat)
            .where((q) => q.kind == ClarifyKind.condition),
        isEmpty,
      );
    });

    test(
      'no question when the cause was given or it is the condition',
      () async {
        final r = await repo.sendMessage(
          content: 'my lower back is bare sore from deadlifts yesterday',
          languageCode: 'en',
        );
        expect(
          repo.openOld(r.chat.chat).where((q) => q.kind == ClarifyKind.cause),
          isEmpty,
        );
        await Conditions.add('Migraine');
        final m = await repo.sendMessage(
          content: 'Migraine again since this morning, behind my eye',
          languageCode: 'en',
        );
        expect(
          repo
              .openOld(m.chat.chat)
              .where(
                (q) =>
                    q.kind == ClarifyKind.condition &&
                    q.topic.tag.contains('Migraine'),
              ),
          isEmpty,
        );
      },
    );

    test('heavy work and a scrape say how it came on (Dutch)', () async {
      for (final text in [
        'Rug doet zeer na 8 uur muren stapelen',
        'Zwaar werk gehad, rug en schouder doen pijn',
        'Hand geschraapt aan een steen, doet zeer',
        'Mijn rug doet pijn van de kleine heel den dag te dragen',
        'Legs sore after 18 miles this morning',
        'Nekpijn, verkeerd gelegen denk ik, nieuw kussen',
        'Na de middagwandeling met de hond doet mijn knie zeer',
      ]) {
        final r = await repo.sendMessage(content: text, languageCode: 'nl');
        expect(
          repo.openOld(r.chat.chat).where((q) => q.kind == ClarifyKind.cause),
          isEmpty,
          reason: text,
        );
      }
    });

    test('an update keeps the injury of its episode', () async {
      await repo.sendMessage(
        content: 'went over on my ankle at football, its swollen already',
        languageCode: 'en',
      );
      final update = await repo.sendMessage(
        content: 'ankle is way better today, still a bit puffy though',
        languageCode: 'en',
      );
      final chat = update.chat.chat;
      expect(chat.continuesId, isNotNull);
      final ankle = chat.topics.firstWhere(
        (t) => t.tag.toLowerCase().contains('ankle'),
      );
      expect(ankle.domain, HealthDomain.injury);
      expect(repo.openOld(chat), isEmpty);
    });

    test('an incident is not asked about', () async {
      final r = await repo.sendMessage(
        content: 'Rolled my ankle at football, it is swollen',
        languageCode: 'en',
      );
      expect(repo.openOld(r.chat.chat), isEmpty);
    });
  });

  group('good days count too', () {
    test('good things are found, negated ones are not', () {
      expect(GoodDay.labelFor('Felt calm all day, really nice'), 'Felt calm');
      expect(GoodDay.labelFor('Goede dag vandaag, voel me top'), 'Good day');
      expect(
        GoodDay.labelFor('5 uur aan een stuk geslapen, dat was zalig'),
        'Slept well',
      );
      expect(
        GoodDay.labelFor('new PB on the 5k this morning!'),
        'Personal best',
      );
      expect(GoodDay.labelFor('Not happy today at all'), isNull);
      expect(GoodDay.labelFor('Mint run this morning, felt strong'), isNotNull);
      expect(GoodDay.labelFor('went for a PB at parkrun'), isNull);
      expect(GoodDay.labelFor('Ik ben niet blij met mn knie'), isNull);
    });

    test(
      'a good day with a walk is logged and acknowledged, no advice',
      () async {
        final r = await repo.sendMessage(
          content:
              'Felt calm all day and went for a lovely walk with my sister',
          languageCode: 'en',
        );
        final chat = r.chat.chat;
        expect(chat.domains, containsAll([HealthDomain.wellbeing]));
        expect(chat.topics.any(ComplaintCounts.isComplaint), isFalse);
        // Acknowledged (the walk is in the journal), no advice.
        expect(r.chat.messages.last.content, contains('in your journal'));
        expect(r.chat.messages.last.content, isNot(contains('GP')));
        expect(repo.openOld(chat), isEmpty);
      },
    );

    test('feeling good after the gym and a walk: a good day first', () async {
      // Spoken text: long, without punctuation.
      final r = await repo.sendMessage(
        content:
            "Well I've been feeling pretty good today did lots of exercise "
            'it was the gym this morning for a leg session which took an hour '
            'then walked the dog for 40 minutes or something like that',
        languageCode: 'en',
      );
      final chat = r.chat.chat;
      expect(chat.domain, HealthDomain.wellbeing);
      expect(chat.domains, contains(HealthDomain.fitness));
      expect(chat.topics.any(ComplaintCounts.isComplaint), isFalse);
      // Acknowledged; not asked how it felt after saying it felt good.
      expect(r.chat.messages.last.content, contains('in your journal'));
      expect(r.chat.messages.last.content, isNot(contains('How did it feel')));
    });

    test('"which" and "wanneer" in a plain sentence are not a question', () {
      expect(
        AnswerLibrary.isQuestion('a leg session which took an hour then walked the dog'),
        isFalse,
      );
      expect(
        AnswerLibrary.isQuestion('wanneer ik loop doet het pijn'),
        isFalse,
      );
      expect(AnswerLibrary.isQuestion('which painkiller is best'), isTrue);
      expect(
        AnswerLibrary.isQuestion('wanneer moet ik naar de huisarts'),
        isTrue,
      );
    });

    test('an injury at parkrun is not a good day', () async {
      final r = await repo.sendMessage(
        content:
            'Went for a new PB at parkrun and rolled my ankle, hobbled home',
        languageCode: 'en',
      );
      expect(r.chat.chat.domains, isNot(contains(HealthDomain.wellbeing)));
    });

    test('a good day next to a complaint keeps both', () async {
      final r = await repo.sendMessage(
        content: 'Good mood today even though my knee aches a bit',
        languageCode: 'en',
      );
      expect(
        r.chat.chat.domains,
        containsAll([HealthDomain.pain, HealthDomain.wellbeing]),
      );
    });
  });
}
