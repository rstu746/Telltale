import 'dart:convert';
import 'dart:io';

import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/repositories/chat_repository.dart';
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

/// Replies that read the whole entry: an answer to "where is it?" keeps
/// the complaint, a complaint that goes on or is back is not asked about
/// again, and "should I be worried?" or "can I run?" goes to the GP.
void main() {
  late Directory dir;
  late ChatRepository en;
  late ChatRepository nl;
  final enT = _translator('en');
  final nlT = _translator('nl');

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
    dir = await Directory.systemTemp.createTemp('replies_in_context');
    await Database.initForTesting(dir.path);
    en = repo('en');
    nl = repo('nl');
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('nausea in the answer to "where is it?" keeps the migraine', () async {
    final first = await nl.sendMessage(
      content:
          'Hoofdpijn sinds vanochtend, aan één kant, bonkend. Waarschijnlijk '
          'weer zo\'n migraine',
      languageCode: 'nl',
    );
    // Where and what it is like were told: not "waar zit het?".
    final advice = first.chat.messages.last.content;
    expect(advice, isNot(contains('Waar zit het')));
    expect(advice, isNot(contains('http')));
    final r = await nl.sendMessage(
      chatId: first.chat.chat.id,
      content:
          'Ik word ook misselijk en licht is echt vervelend, ik zit nu met '
          'gordijnen dicht op de bank',
      languageCode: 'nl',
    );
    final reply = r.chat.messages.last.content;
    expect(reply, isNot(contains('buikpijn')));
    expect(reply, isNot(contains('kleine, eenvoudige maaltijden')));
  });

  test('hay fever: no link, no cold', () async {
    final r = await en.sendMessage(
      content: 'Hay fever is awful today, sneezing and itchy eyes',
      languageCode: 'en',
    );
    final reply = r.chat.messages.last.content;
    expect(reply, isNot(contains('common-cold')));
    expect(reply, isNot(contains('http')));
  });

  test('a back pain that goes on is not asked about again', () async {
    await en.sendMessage(
      content: 'Lower back pain after lifting a patient at work, 5/10',
      languageCode: 'en',
    );
    final r = await en.sendMessage(
      content:
          'Back still sore, 6/10 this morning, plus head is thumping again and '
          'I am dizzy when I stand up',
      languageCode: 'en',
    );
    expect(
      en.openQuestions(r.chat.chat).where((q) => q.kind == ClarifyKind.cause),
      isEmpty,
    );
  });

  test('"should I be worried?" after the answer says when to get help', () async {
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
    expect(reply, isNot(contains('covered in the answer above')));
    expect(reply, contains('GP'));
  });

  test('a graze is noted, without cleaning advice or a question', () async {
    final r = await nl.sendMessage(
      content: 'met mn hand tegen een steiger geschraapt bloed een beetje',
      languageCode: 'nl',
    );
    final reply = r.chat.messages.last.content;
    expect(reply, isNot(contains('kraan')));
    expect(reply, isNot(contains('?')));
    expect(reply, isNot(contains('http')));
  });

  test('"can my back be why I sleep so badly?" is for the GP', () async {
    final first = await nl.sendMessage(
      content: 'rug weer kut na 8 uur muren stapelen',
      languageCode: 'nl',
    );
    final r = await nl.sendMessage(
      chatId: first.chat.chat.id,
      content: 'kan het door mn rug komen dat ik zo slecht slaap',
      languageCode: 'nl',
    );
    final reply = r.chat.messages.last.content;
    expect(reply, contains(nlT('questions.cant_answer')));
    expect(reply, isNot(contains('kussens onder je knieën')));
  });

  test('a wrist pain that is back again is not asked about', () async {
    await en.sendMessage(content: 'My wrist aches today', languageCode: 'en');
    final r = await en.sendMessage(
      content: 'Wrist pain is back again',
      languageCode: 'en',
    );
    expect(
      en.openQuestions(r.chat.chat).where((q) => q.kind == ClarifyKind.cause),
      isEmpty,
    );
  });

  test('"can I run Sunday?" the day of a sprain is for the GP', () async {
    final first = await en.sendMessage(
      content:
          'Parkrun this morning, went for a PB and rolled my ankle on a tree '
          'root about 3k in. Hobbled home',
      languageCode: 'en',
    );
    final r = await en.sendMessage(
      chatId: first.chat.chat.id,
      content:
          'Also the Achilles on the same leg feels tight again. Should I bin '
          'off the long run on Sunday?',
      languageCode: 'en',
    );
    final reply = r.chat.messages.last.content;
    expect(reply, isNot(contains('hop')));
    expect(reply, contains(enT('questions.cant_answer')));
  });

  test('"can I run?" days later: no hop test, a question for the GP', () async {
    final r = await en.sendMessage(
      content:
          'Can I run on my achilles? It has been sore for a week, 3/10, '
          'tempo planned tomorrow',
      languageCode: 'en',
    );
    expect(r.chat.messages.last.content, isNot(contains('hop')));
    expect(
      r.chat.messages.last.content,
      contains(enT('questions.cant_answer')),
    );
  });

  test('a swollen knee, then a medicine question: for the GP', () async {
    final first = await nl.sendMessage(
      content: 'Mijn knie is dik en doet pijn sinds ik gisteren heb getuinierd',
      languageCode: 'nl',
    );
    final r = await nl.sendMessage(
      chatId: first.chat.chat.id,
      content:
          'Ik gebruik acenocoumarol van de trombosedienst. Kan ik er gewoon '
          'ibuprofen bij nemen voor de zwelling?',
      languageCode: 'nl',
    );
    final reply = r.chat.messages.last.content;
    expect(reply, contains(nlT('questions.cant_answer')));
    expect(reply, isNot(contains('ibuprofen')));
  });

  test('one name per complaint, in the app language', () {
    final nlT = _translator('nl');
    String t(String k) => nlT(k);
    expect(ComplaintCounts.nameFor('sleep', 'Poor sleep', t), 'Slecht slapen');
    expect(
      ComplaintCounts.nameFor('sleep', 'Sleep problems', t),
      'Slecht slapen',
    );
    expect(ComplaintCounts.nameFor('headache', 'Headache', t), 'Hoofdpijn');
    expect(ComplaintCounts.nameFor('headache', 'Migraine', t), 'Migraine');
    expect(ComplaintCounts.nameFor('body:knee', 'Kniepijn', t), isNull);
    // Worry and low mood keep the user's own word.
    expect(ComplaintCounts.nameFor('stress', 'Piekeren', t), isNull);
    expect(ComplaintCounts.nameFor('mood', 'Somber', t), isNull);
  });
}
