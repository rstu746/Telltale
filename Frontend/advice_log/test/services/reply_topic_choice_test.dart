import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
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

/// Which complaint a reply is about: hay fever is not a cold, a question
/// about tablets goes to the GP, shin splints are not a fresh injury, and
/// a follow-up is noted for what it is about.
void main() {
  late Directory dir;
  late ChatRepository en;
  late ChatRepository nl;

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
    dir = await Directory.systemTemp.createTemp('reply_topic_choice');
    await Database.initForTesting(dir.path);
    en = repo('en');
    nl = repo('nl');
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('hay fever is hay fever, never tea with honey', () async {
    final guide = JournalGuide(translate: _translator('en'));
    expect(
      guide
          .detect('Hay fever is awful, sneezing and a runny nose')
          .map((s) => s.id),
      ['hay_fever'],
    );
    final r = await en.sendMessage(
      content: 'Hay fever is awful today, sneezing and itchy eyes',
      languageCode: 'en',
    );
    final reply = r.chat.messages.last.content;
    expect(reply, isNot(contains('honey')));
    expect(reply, isNot(contains('http')));
  });

  test('hooikoorts: geen thee met honing', () async {
    final r = await nl.sendMessage(
      content: 'Hooikoorts is erg vandaag, niezen en jeukende ogen',
      languageCode: 'nl',
    );
    final reply = r.chat.messages.last.content;
    expect(reply, isNot(contains('honing')));
  });

  test('a cold still gets the cold tips', () async {
    final guide = JournalGuide(translate: _translator('en'));
    expect(guide.detect('I have a cold and a sore throat').map((s) => s.id), [
      'cold',
    ]);
  });

  test('dizziness with new BP tablets: a question for the GP', () async {
    final first = await en.sendMessage(
      content:
          'Knees bad today. And I came over dizzy when I stood up, I started '
          'new blood pressure tablets last week',
      languageCode: 'en',
    );
    final r = await en.sendMessage(
      chatId: first.chat.chat.id,
      content:
          "Should I be worried about the dizziness wi' my tablets? I'm no' sure "
          'if I should mention it to anybody.',
      languageCode: 'en',
    );
    final reply = r.chat.messages.last.content;

    expect(reply, isNot(contains('side effect')));
    expect(reply, contains(_translator('en')('questions.cant_answer')));
  });

  test('"can I run on shin splints?" is not a fresh injury', () async {
    final r = await en.sendMessage(
      content:
          'Can I run on shin splints? Plan says 6 mile tempo tomorrow and I '
          "don't want to lose fitness 8 weeks out from the marathon",
      languageCode: 'en',
    );
    expect(r.chat.messages.last.content, isNot(contains('You hurt it today')));
  });

  test('low mood: asked how long, not what they did', () async {
    final r = await nl.sendMessage(
      content:
          "Vandaag voel ik mij precies een beetje leeg en triestig. 'k heb "
          'zonder reden zitten wenen in de keuken',
      languageCode: 'nl',
    );
    expect(
      r.chat.messages.last.content,
      contains('Hoe lang voel je je al zo?'),
    );
  });

  test('a racing heart and chest discomfort are two complaints', () {
    expect(
      ComplaintCounts.keyOf(const Topic(HealthDomain.heart, 'Palpitations')),
      isNot(
        ComplaintCounts.keyOf(
          const Topic(HealthDomain.heart, 'Chest discomfort'),
        ),
      ),
    );
  });

  test('"ring in sick?" gets no back-and-sleep answer', () async {
    final first = await en.sendMessage(
      content:
          'Full cold now. Blocked nose, sore throat 4/10, a bit achy, temp '
          '37.8 on the thermometer. Back is easing, maybe 3/10 now.',
      languageCode: 'en',
    );
    final r = await en.sendMessage(
      chatId: first.chat.chat.id,
      content:
          'Due back on nights in two days. Should I go in or ring in sick? '
          "Realistically I'm not infectious-proof on an A&E floor.",
      languageCode: 'en',
    );
    expect(r.chat.messages.last.content, isNot(contains('back pain')));
  });

  test('a dizzy follow-up gets dizziness advice, not the headache tips', () async {
    final first = await en.sendMessage(
      content:
          "Back still sore, 6/10 this morning, plus head is thumping again and I'm "
          'dizzy when I stand up at the end of the night shift. Felt like I might '
          "go grey walking to the car. Probably haven't eaten properly for 12 "
          'hours.',
      languageCode: 'en',
    );
    final r = await en.sendMessage(
      chatId: first.chat.chat.id,
      content:
          'Dizzy for maybe 10 seconds then it settled. Sat in the car with a '
          'banana and water.',
      languageCode: 'en',
    );
    final reply = r.chat.messages.last.content;
    expect(reply, isNot(contains('screens')));
    expect(reply, isNot(contains('paracetamol')));
  });
}
