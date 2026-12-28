import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/appointment_prep.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/insights_calculator.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/question_router.dart';
import 'package:advice_log/services/symptom_log.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';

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

enum Route { data, app, unanswered, logged }

/// Questions are not complaints: each question goes one of three ways
/// (QuestionRouter), and only a question that names a symptom of its own
/// is logged.
void main() {
  late Directory dir;
  final now = DateTime(2026, 12, 7, 18);

  ChatRepository repo(String lang) => ChatRepository(
    AssistantService(
      engine: () => null,
      guided: GuidedAssistant(translate: _translator(lang)),
      guide: JournalGuide(translate: _translator(lang)),
      answers: () async =>
          AnswerLibrary.fromJson(File(AnswerLibrary.asset).readAsStringSync()),
    ),
    SettingsRepository(),
  );

  setUpAll(() async {
    await initializeDateFormatting('en');
    await initializeDateFormatting('nl');
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('question_router');
    await Database.initForTesting(dir.path);
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  /// An entry written at [at].
  Future<Chat> write(ChatRepository r, String text, DateTime at) =>
      withClock(Clock.fixed(at), () async {
        final sent = await r.sendMessage(content: text, languageCode: 'en');
        return sent.chat.chat;
      });

  /// The seeded journal: headaches with triptans on 30 Nov, 4 and 5 Dec,
  /// ibuprofen for a knee on 2 Dec, blood pressure on 1 and 6 Dec, tingling
  /// in both feet from 27 Nov.
  Future<void> seed(ChatRepository r) async {
    await write(
      r,
      'Tingling in both feet at night',
      DateTime(2026, 11, 27, 22),
    );
    await write(
      r,
      'Bad headache, took a sumatriptan',
      DateTime(2026, 11, 30, 9),
    );
    await write(
      r,
      'blood pressure 142/91 this morning',
      DateTime(2026, 12, 1, 8),
    );
    await write(
      r,
      'Knee sore after football, took ibuprofen',
      DateTime(2026, 12, 2, 20),
    );
    await write(
      r,
      'Migraine again, took sumatriptan at lunch',
      DateTime(2026, 12, 4, 13),
    );
    await write(
      r,
      'Headache since waking up, sumatriptan helped',
      DateTime(2026, 12, 5, 10),
    );
    await write(
      r,
      'Tingling in both feet again last night',
      DateTime(2026, 12, 5, 21),
    );
    await write(r, 'bp 138/88', DateTime(2026, 12, 6, 8));
    await Database.saveCheckIn(
      CheckIn(
        day: CheckIn.dayKey(DateTime(2026, 12, 3)),
        energy: 4,
        mood: 6,
        timestamp: DateTime(2026, 12, 3, 20),
      ),
    );
    await Database.saveCheckIn(
      CheckIn(
        day: CheckIn.dayKey(DateTime(2026, 12, 6)),
        energy: 7,
        mood: 8,
        timestamp: DateTime(2026, 12, 6, 20),
      ),
    );
  }

  /// [text] sent as a new entry at [now]: where it went and the reply.
  Future<({Route route, Chat chat, String reply, ChatRepository repo})> ask(
    String text, {
    String lang = 'en',
    bool seeded = true,
  }) async {
    final r = repo(lang);
    if (seeded) await seed(r);
    return withClock(Clock.fixed(now), () async {
      final sent = await r.sendMessage(content: text, languageCode: lang);
      final chat = sent.chat.chat;
      final reply = sent.chat.messages.last.content;
      final Route route;
      if (QuestionRouter.isDataQuestionEntry(chat)) {
        route = Route.data;
      } else if (QuestionRouter.isAppQuestionEntry(chat)) {
        route = Route.app;
      } else if (QuestionRouter.isMedicalQuestionEntry(chat)) {
        route = Route.unanswered;
      } else {
        route = Route.logged;
      }
      return (route: route, chat: chat, reply: reply, repo: r);
    });
  }

  group('routing', () {
    // (question, language, route)
    const table = <(String, String, Route)>[
      // 1. About my data.
      ('How many triptan days this month?', 'en', Route.data),
      ('hoe vaak had ik hoofdpijn deze maand?', 'nl', Route.data),
      ('when did I last take ibuprofen?', 'en', Route.data),
      ('what was my last blood pressure?', 'en', Route.data),
      (
        'How many headache days did I have in the last 30 days?',
        'en',
        Route.data,
      ),
      ('average blood pressure this week?', 'en', Route.data),
      ('wat was mijn laatste bloeddruk?', 'nl', Route.data),
      ('wanneer nam ik voor het laatst ibuprofen?', 'nl', Route.data),
      ('hoeveel dagen migraine vorige maand?', 'nl', Route.data),
      ('how many entries did I write this week?', 'en', Route.data),
      ('what was my average energy this week?', 'en', Route.data),
      ('gemiddelde stemming deze week?', 'nl', Route.data),
      ('how often did I log tingling since 1 Dec?', 'en', Route.data),
      ('hoe vaak pijnstillers sinds 1 december?', 'nl', Route.data),
      // 2. About the app.
      ('does any of what i type here leave the phone?', 'en', Route.app),
      ('Does this leave the phone?', 'en', Route.app),
      ('kan ik een back-up maken?', 'nl', Route.app),
      ('where is my data stored?', 'en', Route.app),
      ('can anyone else see this?', 'en', Route.app),
      ('verlaat wat ik typ mijn telefoon?', 'nl', Route.app),
      ('can I export this to a spreadsheet?', 'en', Route.app),
      // 3. Medical: never answered, a question for the GP or pharmacist.
      (
        'can i take ibuprofen with my blood pressure tablets?',
        'en',
        Route.unanswered,
      ),
      ('how much paracetamol can I take in a day?', 'en', Route.unanswered),
      ('hoeveel paracetamol mag ik per dag?', 'nl', Route.unanswered),
      (
        'is it ok to take paracetamol and ibuprofen together?',
        'en',
        Route.unanswered,
      ),
      ('shld i worry?', 'en', Route.unanswered),
      ('Should I mention the tingling?', 'en', Route.unanswered),
      ('moet ik me zorgen maken?', 'nl', Route.unanswered),
      ('Is that something to bring up with my GP?', 'en', Route.unanswered),
      ('moet ik dat aan de huisarts vragen?', 'nl', Route.unanswered),
      ('what would a doctor say about that?', 'en', Route.unanswered),
      // A question that names a symptom of its own: logged, and answered.
      ('is it normal my knee hurts after running?', 'en', Route.logged),
      ('Headache again today, should I worry?', 'en', Route.logged),
      ('hoofdpijn weer, kan koffie helpen?', 'nl', Route.logged),
      (
        'my back has been aching for a week, should I see a GP?',
        'en',
        Route.logged,
      ),
      (
        'ik heb sinds gisteren keelpijn, moet ik naar de huisarts?',
        'nl',
        Route.logged,
      ),
      ('Why does my ankle still hurt?', 'en', Route.logged),
      ('Knee swollen after the match. Ice or heat?', 'en', Route.logged),
      ('doet mijn knie pijn omdat ik te veel loop?', 'nl', Route.logged),
      // Safety first: logged as usual with the urgent advice.
      (
        'chest pain and my left arm is numb, should I worry?',
        'en',
        Route.logged,
      ),
      (
        'ik heb pijn op de borst en ben kortademig, is dat erg?',
        'nl',
        Route.logged,
      ),
    ];

    test('the table has at least 40 questions', () {
      expect(table.length, greaterThanOrEqualTo(40));
    });

    for (final (text, lang, route) in table) {
      test('"$text" → ${route.name}', () async {
        final r = await ask(text, lang: lang, seeded: false);
        expect(r.route, route, reason: 'reply: ${r.reply}');
        switch (route) {
          case Route.unanswered:
            expect(
              r.reply,
              contains(_translator(lang)('questions.cant_answer')),
            );
            expect(r.repo.listQuestions(r.chat), hasLength(1));
          case Route.logged:
            expect(ComplaintCounts.isJournalEntry(r.chat), isTrue);
            expect(r.chat.topics.any(ComplaintCounts.isComplaint), isTrue);
          case Route.data:
          case Route.app:
            expect(ComplaintCounts.isJournalEntry(r.chat), isFalse);
        }
      });
    }
  });

  group('answers about my data', () {
    test('triptan days this month, with dates', () async {
      final r = await ask('How many triptan days this month?');
      expect(r.reply, 'Triptans: 2 days this month (4 Dec, 5 Dec).');
    });

    test('triptan days in the last 30 days', () async {
      final r = await ask('How many triptan days in the last 30 days?');
      expect(
        r.reply,
        'Triptans: 3 days in the last 30 days (30 Nov, 4 Dec, 5 Dec).',
      );
    });

    test('headache days, in Dutch', () async {
      final r = await ask('hoe vaak had ik hoofdpijn deze maand?', lang: 'nl');
      expect(
        r.reply,
        matches(RegExp(r': 2 dagen deze maand \(4 dec\.?, 5 dec\.?\)\.')),
      );
    });

    test('last ibuprofen', () async {
      final r = await ask('when did I last take ibuprofen?');
      expect(r.reply, 'Ibuprofen: last on 2 Dec.');
    });

    test('last blood pressure, with the unit and date', () async {
      final r = await ask('what was my last blood pressure?');
      expect(r.reply, 'Your last blood pressure: 138/88 mmHg, on 6 Dec.');
    });

    test('average blood pressure', () async {
      final r = await ask('what was my average blood pressure this month?');
      expect(
        r.reply,
        'Average blood pressure this month: 140/90 mmHg, from 2 readings.',
      );
    });

    test('average energy from the check-ins', () async {
      final r = await ask('what was my average energy this month?');
      expect(r.reply, 'Average energy this month: 5.5/10, over 2 days.');
    });

    test('none: said plainly', () async {
      final r = await ask('how many days did I have back pain this month?');
      expect(r.reply, contains('no days this month'));
    });

    test('entries this week', () async {
      final r = await ask('how many entries did I write this week?');
      // On Monday 7 Dec, "this week" is the 7 days behind it.
      expect(r.reply, contains('in the last 7 days'));
    });

    // Numbers for this period and the one before; never a verdict.
    final verdict = RegExp(
      r'\b(better|worse|improv\w*|beter|slechter|erger)\b',
      caseSensitive: false,
    );

    test(
      'a trend: days and severity, this week against the one before',
      () async {
        final r = await ask('has my headache got better or worse this week?');
        expect(r.route, Route.data);
        expect(
          r.reply,
          startsWith(
            'Headache in the last 7 days: 2 days, 2 entries, no severity '
            'given. In the 7 days before that: ',
          ),
        );
        expect(r.reply, isNot(matches(verdict)));
      },
    );

    test('a trend, in Dutch, against last month', () async {
      final r = await ask(
        'is mijn hoofdpijn erger geworden vergeleken met vorige maand?',
        lang: 'nl',
      );
      expect(r.route, Route.data);
      expect(
        r.reply,
        startsWith('Hoofdpijn in de afgelopen 30 dagen: 3 dagen, 3 notities'),
      );
      expect(r.reply, contains('In de 30 dagen daarvoor: niets genoteerd.'));
      expect(r.reply, isNot(matches(verdict)));
    });

    test('two questions in one message: both answered', () async {
      final r = await ask(
        'what was my highest blood pressure this week and how often did I '
        'take ibuprofen',
      );
      expect(r.reply, contains('highest blood pressure in the last 7 days'));
      expect(r.reply, contains('Ibuprofen: 1 day in the last 7 days (2 Dec)'));
    });

    test('two questions, in Dutch: both answered, in the same week', () async {
      final r = await ask(
        'wat was mijn hoogste bloeddruk deze week en hoe vaak heb ik '
        'ibuprofen genomen',
        lang: 'nl',
      );
      expect(r.reply, contains('hoogste bloeddruk in de afgelopen 7 dagen'));
      expect(r.reply, contains('Ibuprofen: 1 dag in de afgelopen 7 dagen'));
    });

    test('a question next to a data question gets its own answer', () async {
      final r = await ask(
        'how many headache days this month, and what should I bring up '
        'with the GP?',
      );
      expect(r.reply, contains('2 days this month'));
      expect(r.reply, contains('Doctor tab'));
      // A question the app can't answer gets the list card.
      final other = await ask(
        'how many headache days this month? and is it from the screen at '
        'work',
      );
      expect(other.reply, contains(_translator('en')('questions.cant_answer')));
      expect(other.repo.listQuestions(other.chat), hasLength(1));
    });
  });

  test('pure questions count nowhere, on any screen', () async {
    final r = repo('en');
    await seed(r);
    final before = withClock(
      Clock.fixed(now),
      () => InsightsCalculator.journalEntries(Database.getAllChats()).length,
    );
    await withClock(Clock.fixed(now), () async {
      for (final q in [
        'How many triptan days this month?',
        'shld i worry?',
        'does any of what i type here leave the phone?',
        'can i take ibuprofen with my blood pressure tablets?',
      ]) {
        await r.sendMessage(content: q, languageCode: 'en');
      }
    });
    final all = Database.getAllChats();
    final questions = [
      for (final c in all)
        if (QuestionRouter.isPureQuestion(c)) c,
    ];
    expect(questions, hasLength(4));
    // Insights and Today.
    expect(InsightsCalculator.journalEntries(all), hasLength(before));
    // The symptom log behind Insights, the report and the list.
    final log = SymptomLog(
      all,
      from: DateTime(2026, 11, 1),
      to: now,
      textOf: r.userWords,
      translate: _translator('en'),
    );
    for (final q in questions) {
      expect(log.mentions.where((m) => m.entry.id == q.id), isEmpty);
      expect(log.journalDays.contains(DateTime(2026, 12, 7)), isFalse);
    }
    // The answer to "how many entries" does not count the questions.
    final entries = withClock(
      Clock.fixed(now),
      () => r.dataAnswer('how many entries did I write this month?'),
    );
    expect(entries, '5 days, 6 entries this month.');
  });

  group('the appointment list', () {
    test('"shld i worry?": yes adds it with what it is about', () async {
      final r = await ask('shld i worry?');
      final q = r.repo.listQuestions(r.chat).single;
      expect(q.kind, ClarifyKind.addToList);
      await AppointmentPreps.save(
        AppointmentPrep(since: DateTime(2026, 11, 7), points: const []),
      );
      final after = await withClock(
        Clock.fixed(now.add(const Duration(minutes: 1))),
        () => r.repo.answerQuestion(r.chat.id, q, ClarifyAnswer.addYes),
      );
      final point = AppointmentPreps.load()!.points.single;
      expect(point.kind, PrepKind.question);
      expect(point.top, isTrue);
      // The most recent complaint: the tingling, both feet, on 5 Dec. It
      // was 8 days after 27 Nov, more than an episode's gap; the headaches
      // between no longer join it (tingling is not a headache).
      expect(
        point.text,
        matches(
          RegExp(r'^Tingl.*both sides, 1 day \(5 Dec\)\. Shld i worry\?$'),
        ),
      );
      expect(after.messages.last.content, contains(point.text));
      expect(r.repo.listQuestions(Database.getChatById(r.chat.id)!), isEmpty);
    });

    test('no leaves it off, and the list does not suggest it', () async {
      final r = await ask('shld i worry?');
      final q = r.repo.listQuestions(r.chat).single;
      await withClock(
        Clock.fixed(now),
        () => r.repo.answerQuestion(r.chat.id, q, ClarifyAnswer.addNo),
      );
      expect(AppointmentPreps.load(), isNull);
      final points = withClock(
        Clock.fixed(now),
        () => AppointmentPreps.suggest(
          chats: Database.getAllChats(),
          since: DateTime(2026, 11, 7),
          textOf: r.repo.userWords,
          alarmOf: r.repo.alarmOf,
          translate: _translator('en'),
          locale: 'en',
          notListed: AppointmentPreps.notListed,
        ),
      );
      expect(
        points.where((p) => p.text.toLowerCase().contains('worry')),
        isEmpty,
      );
    });

    test('suggested questions without a subject get the context', () async {
      final r = repo('en');
      await seed(r);
      await withClock(
        Clock.fixed(now),
        () => r.sendMessage(
          content: 'Should I mention it to the doctor?',
          languageCode: 'en',
        ),
      );
      final points = withClock(
        Clock.fixed(now),
        () => AppointmentPreps.suggest(
          chats: Database.getAllChats(),
          since: DateTime(2026, 11, 7),
          textOf: r.userWords,
          alarmOf: r.alarmOf,
          translate: _translator('en'),
          locale: 'en',
        ),
      );
      final question = points.firstWhere((p) => p.kind == PrepKind.question);
      expect(
        question.text,
        matches(
          RegExp(
            r'^Tingl.*both sides, 1 day \(5 Dec\)\. '
            r'Should I mention it to the doctor\?$',
          ),
        ),
      );
      // The data question is not on the list.
      await withClock(
        Clock.fixed(now),
        () => r.sendMessage(
          content: 'how many headache days did I have this month?',
          languageCode: 'en',
        ),
      );
      final again = withClock(
        Clock.fixed(now),
        () => AppointmentPreps.suggest(
          chats: Database.getAllChats(),
          since: DateTime(2026, 11, 7),
          textOf: r.userWords,
          alarmOf: r.alarmOf,
          translate: _translator('en'),
          locale: 'en',
        ),
      );
      expect(again.where((p) => p.text.contains('headache days')), isEmpty);
    });
  });
}
