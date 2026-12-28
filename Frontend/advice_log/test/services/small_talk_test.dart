import 'dart:convert';
import 'dart:io';

import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/conditions.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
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

/// "Give me a tiramisu recipe" was once "added to today's
/// log", and "Hello?" got the sleep advice again.
void main() {
  late Directory dir;
  late ChatRepository repo;
  final en = _english();

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_smalltalk');
    await Database.initForTesting(dir.path);
    repo = ChatRepository(
      AssistantService(
        engine: () => null,
        guided: GuidedAssistant(translate: en),
        guide: JournalGuide(translate: en),
      ),
      SettingsRepository(),
    );
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('no repeated advice, a greeting, and no recipes', () async {
    final first = await repo.sendMessage(
      content: 'I slept badly',
      languageCode: 'en',
    );
    final id = first.chat.chat.id;
    final advice = first.chat.messages.last.content;

    final recipe = await repo.sendMessage(
      chatId: id,
      content: 'Give me a tiramisu recipe',
      languageCode: 'en',
    );
    expect(recipe.chat.messages.last.content, en('guided.off_topic'));

    final hello = await repo.sendMessage(
      chatId: id,
      content: 'Hello?',
      languageCode: 'en',
    );
    expect(hello.chat.messages.last.content, en('guided.hello'));
    expect(hello.chat.messages.last.content, isNot(advice));

    final thanks = await repo.sendMessage(
      chatId: id,
      content: 'thanks!',
      languageCode: 'en',
    );
    expect(thanks.chat.messages.last.content, en('guided.thanks'));
  });

  test('health talk with "weather" or Dutch "weer" is not off topic', () async {
    for (final (text, lang) in [
      ("Is it the damp weather do you think? It's been dreich all week.", 'en'),
      (
        'Ik ben vandaag ff goed, maar wel weer koffie gedronken om 10 uur.',
        'nl',
      ),
    ]) {
      final r = await repo.sendMessage(content: text, languageCode: lang);
      expect(r.chat.messages.last.content, isNot(en('guided.off_topic')));
    }
  });

  test('a recipe for a health reason is not off topic', () async {
    final r = await repo.sendMessage(
      content: 'My stomach hurts, any recipe ideas that are gentle?',
      languageCode: 'en',
    );
    expect(r.chat.messages.last.content, isNot(en('guided.off_topic')));
  });

  test('a dizzy follow-up after a headache gets no headache tips', () async {
    final first = await repo.sendMessage(
      content: 'Headache behind my eyes after a night shift',
      languageCode: 'en',
    );
    final r = await repo.sendMessage(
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

  test('a 7/10 given after the first reply brings the GP', () async {
    final first = await repo.sendMessage(
      content: 'rug weer kut na 8 uur muren stapelen',
      languageCode: 'nl',
    );
    final id = first.chat.chat.id;
    await repo.sendMessage(
      chatId: id,
      content: 'onderin links en kan nie goed bukken',
      languageCode: 'nl',
    );
    final r = await repo.sendMessage(
      chatId: id,
      content: 'ja 7 van de 10 denk ik',
      languageCode: 'nl',
    );
    final reply = r.chat.messages.last.content;
    expect(reply, contains(en('guide.pain.gp')));
    expect(reply.toLowerCase(), isNot(contains('paracetamol')));
  });

  test('diabetes noted: still no medicine note, only where to go', () async {
    await Conditions.add('Diabetes type 2');
    final r = await repo.sendMessage(
      content: 'Right knee is swollen and hurts, 7 out of 10',
      languageCode: 'en',
    );
    final reply = r.chat.messages.last.content;
    expect(reply, isNot(contains('buprofen')));
    expect(reply, contains('GP or a physio'));
  });

  test('the same advice twice becomes "it still applies"', () async {
    final first = await repo.sendMessage(
      content: 'I slept badly',
      languageCode: 'en',
    );
    final again = await repo.sendMessage(
      chatId: first.chat.chat.id,
      content: 'still tired',
      languageCode: 'en',
    );
    expect(
      again.chat.messages.last.content,
      isNot(first.chat.messages.last.content),
    );
  });
}
