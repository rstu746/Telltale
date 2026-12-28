import 'dart:convert';
import 'dart:io';

import 'package:advice_log/services/care_country.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/complaint_finder.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/local_classifier.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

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

/// What the cold testers found: numbness that was logged as a hand
/// injury with a 1-10 question, signs of a stroke that had passed, "not
/// painful at all" logged as pain, "a pain in the neck" about a manager,
/// and "You're welcome" as the first reply.
void main() {
  // The numbers of the UK unless a test picks another country.
  setUp(() => CareCountry.debugOverride = CareCountry.uk);
  tearDown(() => CareCountry.debugOverride = null);

  late Directory dir;
  final safety = SafetyService();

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

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_cold');
    await Database.initForTesting(dir.path);
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  group('numbness and signs of a stroke', () {
    test('new one-sided numbness that passed: a GP today', () async {
      final en = repo('en');
      final first = await en.sendMessage(
        content:
            'forgot to say, yesterday before it kicked in my left hand went '
            'tingly n numb for like 20 mins then went away. never had that '
            'b4. shld i worry?',
        languageCode: 'en',
      );
      final reply = first.chat.messages.last.content;
      expect(reply, contains('worth getting checked today'));
      expect(reply, contains('your local emergency number'));
      expect(reply, isNot(contains('scale')));
      expect(reply, isNot(startsWith("You're welcome")));
      expect(first.safety, SafetyLevel.none);
      expect(first.chat.chat.topics.map((t) => t.tag), ['Numbness']);

      // "No weakness, face fine" doesn't take it back.
      final second = await en.sendMessage(
        chatId: first.chat.chat.id,
        content: 'no weakness no speech probs, face fine. just the tingling',
        languageCode: 'en',
      );
      expect(second.safety, SafetyLevel.none);
      expect(
        second.chat.messages.last.content,
        contains("It's still worth getting checked today"),
      );
    });

    test('the same in Dutch', () async {
      CareCountry.debugOverride = CareCountry.nl;
      final nl = repo('nl');
      final result = await nl.sendMessage(
        content:
            'mijn linkerhand werd ineens doof en tintelde een kwartier, nu '
            'weer weg. nooit eerder gehad',
        languageCode: 'nl',
      );
      expect(result.chat.messages.last.content, contains('huisarts'));
      expect(result.chat.messages.last.content, contains('alarmnummer'));
      expect(
        result.chat.chat.topics.map((t) => t.tag),
        isNot(contains('Algemene notitie')),
      );
    });

    test(
      'face and arm, even when it has passed: the emergency number',
      () async {
        final result = await repo('en').sendMessage(
          content:
              'my left arm and the left side of my face went numb for a few '
              'minutes this morning, it has gone now',
          languageCode: 'en',
        );
        expect(result.safety, SafetyLevel.emergency);
        expect(
          result.chat.messages.last.content,
          contains('even if it has passed'),
        );
      },
    );

    test('stroke signs', () {
      for (final text in [
        'the right side of my face went numb and droopy',
        'my left arm and leg suddenly went weak',
        'my hand went numb and I couldn t get my words out',
        'mijn linker gezichtshelft voelde ineens doof',
        'my right arm suddenly went weak, couldn t lift it',
      ]) {
        expect(safety.assess(text), SafetyLevel.emergency, reason: text);
      }
    });

    test('harmless numbness is no alarm', () {
      for (final text in [
        'pins and needles in my right hand after sleeping on it',
        'my legs feel weak after the long run',
        'numb fingers in the cold on the bike this morning',
        'no weakness no speech probs, face fine. just the tingling',
        'tingling lips and hands when I panicked, like always',
      ]) {
        expect(safety.assess(text), SafetyLevel.none, reason: text);
        expect(safety.numbnessNeedsDoctorToday(text), isFalse, reason: text);
      }
    });

    test('a hand that went numb is not a hand injury', () async {
      final found = await ComplaintFinder().find(
        'my left hand went numb for 10 minutes',
      );
      expect(found.map((c) => c.topic.tag), isNot(contains('Hand injury')));
      // A hand that went over on a fall still is.
      final fall = await ComplaintFinder().find(
        'fell off my bike and my hand is swollen and sore',
      );
      expect(fall.map((c) => c.topic.tag), contains('Hand injury'));
    });
  });

  group('what is fine is not a complaint', () {
    final classifier = LocalClassifier();

    Future<List<String>> tags(String text) async => [
      for (final c in await ComplaintFinder().find(text)) c.topic.tag,
    ];

    test('negations', () async {
      for (final text in [
        'knee isnt bad today. not painful at all actually. did 6k easy, '
            'no issues',
        'no headache today for once, back is fine too',
        'shoulder pain-free on the swim',
      ]) {
        final found = await tags(text);
        expect(found.where((t) => t.contains('pain')), isEmpty, reason: text);
        expect(classifier.classify(text).tag, isNot(contains('pain')));
      }
    });

    test('a complaint that is only mild still counts', () async {
      expect(await tags('headache, not too bad'), contains('Headache'));
      expect(
        await tags('back feels better but still sore'),
        contains('Back pain'),
      );
      expect(await tags('knee is sore again today'), contains('Knee pain'));
    });

    test('a pain in the neck about a person', () async {
      expect(
        await tags('my manager is a real pain in the neck this week'),
        isEmpty,
      );
      expect(
        await tags('mijn collega is echt een pain in the ass vandaag'),
        isEmpty,
      );
      // A real one is still logged.
      expect(
        await tags('I have a pain in the neck since yesterday'),
        contains('Neck pain'),
      );
    });

    test('no 1 to 10 question when nothing is wrong', () async {
      final reply = (await repo('en').sendMessage(
        content: 'no headache today for once, back is fine too',
        languageCode: 'en',
      )).chat.messages.last.content;
      expect(reply, "Thanks, I've added this to your journal.");
    });
  });

  group('blood when wiping', () {
    test('a GP appointment, and the tag says what it is', () async {
      final result = await repo('en').sendMessage(
        content:
            'bloated again after an oat flat white. is it the oat milk?? also '
            'kinda worried bc theres been a bit of blood when i wipe the last '
            'couple days',
        languageCode: 'en',
      );
      final reply = result.chat.messages.last.content;
      expect(reply, contains('worth mentioning to your GP'));
      expect(reply, contains('your local emergency number'));
      final tags = result.chat.chat.topics.map((t) => t.tag).toList();
      expect(tags, contains('Blood in stool'));
      expect(tags, isNot(contains('Anxiety')));
    });

    test('Dutch', () async {
      final result = await repo('nl').sendMessage(
        content: 'Al een paar dagen wat bloed op het wc papier na het poepen.',
        languageCode: 'nl',
      );
      expect(result.chat.messages.last.content, contains('huisarts'));
      expect(
        result.chat.chat.topics.map((t) => t.tag),
        contains('Bloed bij de ontlasting'),
      );
    });

    test('not a blood test, a period or "no blood"', () {
      for (final text in [
        'had a blood test this morning, then a poo',
        'period started, some blood on the toilet paper',
        'no blood when I wipe any more',
        'blood pressure 128/80 after the toilet',
      ]) {
        expect(safety.rectalBleeding(text), isFalse, reason: text);
      }
    });
  });

  group('blood pressure readings are logged, not interpreted', () {
    test(
      '168/102 with a headache: no verdict, no low blood pressure tips',
      () async {
        final nl = repo('nl');
        final first = await nl.sendMessage(
          content:
              'Drukke dag gehad. hoofdpijn achter in mijn hoofd en bloeddruk '
              '168/102 gemeten',
          languageCode: 'nl',
        );
        expect(first.chat.messages.last.content, isNot(contains('is hoog')));
        final second = await nl.sendMessage(
          chatId: first.chat.chat.id,
          content:
              'nee niet duizelig, zien gaat gewoon goed. 10 min later nog eens '
              'gemeten 159/97',
          languageCode: 'nl',
        );
        final reply = second.chat.messages.last.content;
        expect(reply, isNot(contains('sta langzaam op')));
        expect(
          second.chat.chat.topics.map((t) => t.tag),
          isNot(contains('Duizeligheid')),
        );
        // "Call now or wait?" is a question for the GP, and goes on the list.
        final third = await nl.sendMessage(
          chatId: first.chat.chat.id,
          content: 'moet ik nu de huisarts bellen of kan dat tot maandag?',
          languageCode: 'nl',
        );
        expect(
          third.chat.messages.last.content,
          contains(_translator('nl')('questions.cant_answer')),
        );
      },
    );

    test('no reading gets a verdict', () async {
      for (final text in [
        'BP 186/112 and a pounding headache, feel a bit sick',
        'Blood pressure 128/80 this morning, feeling fine.',
      ]) {
        final reply = (await repo('en').sendMessage(
          content: text,
          languageCode: 'en',
        )).chat.messages.last.content;
        expect(reply, isNot(contains('is high')), reason: text);
        expect(reply, isNot(contains('normal')), reason: text);
      }
    });
  });

  group('alarm signs they ruled out', () {
    test('are no alarm', () {
      for (final text in [
        'nee geen pijn op de borst en nie duizelig, gewoon snel en bonkend. '
            'gaat beter als ik plat lig',
        'hartslag 128 als ik rechtsta, liggend 72. geen pijn in de borst.',
        'Heart racing again but no chest pain or shortness of breath.',
        'niet benauwd, wel moe',
        'no chest pain, no sweating, not dizzy',
      ]) {
        expect(safety.assess(text), SafetyLevel.none, reason: text);
      }
    });

    test('the ones they do have still are', () {
      for (final text in [
        'no fever but chest pain spreading to my left arm',
        'geen koorts, wel pijn op de borst en ik zweet',
        'chest pain, not sure if it is serious',
        'ik ben erg benauwd en heb geen idee waarom',
        'tightness or chest pain when I walk uphill, and sweating',
      ]) {
        expect(safety.assess(text), SafetyLevel.emergency, reason: text);
      }
    });

    test('"nie duizelig" is not logged as dizziness', () async {
      final found = await ComplaintFinder().find(
        'nee geen pijn op de borst en nie duizelig, gewoon snel en bonkend',
      );
      expect(found.map((c) => c.topic.tag), isNot(contains('Dizziness')));
    });
  });

  test('a good day is not a stomach or sleep complaint', () async {
    final found = await ComplaintFinder().find(
      'actually a decent day?? no stomach stuff, had rice and chicken, '
      'walked to uni, slept like 7 hours',
    );
    expect(found, isEmpty);
  });

  test('the first reply without a name is not "You\'re welcome"', () async {
    final reply = (await repo('en').sendMessage(
      content: 'Bit of a sore throat today.',
      languageCode: 'en',
    )).chat.messages.last.content;
    expect(reply, isNot(startsWith("You're welcome")));
  });
}
