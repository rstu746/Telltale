import 'dart:convert';
import 'dart:io';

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

/// "Should I worry?" is a question for the GP: noted, offered for the
/// appointment list, never answered with reassurance.
void main() {
  late Directory dir;
  late ChatRepository en;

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
    dir = await Directory.systemTemp.createTemp('worry_question');
    await Database.initForTesting(dir.path);
    en = repo('en');
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('"should I worry?" about tiredness in a back pain entry', () async {
    final first = await en.sendMessage(
      content: 'lower back sore and my knee keeps clicking',
      languageCode: 'en',
    );
    await en.sendMessage(
      chatId: first.chat.chat.id,
      content: 'dull, from sitting at my desk all day',
      languageCode: 'en',
    );
    final r = await en.sendMessage(
      chatId: first.chat.chat.id,
      content:
          'also tired all day even tho i slept 9 hours. is that normal or '
          'should i worry',
      languageCode: 'en',
    );
    final reply = r.chat.messages.last.content;
    // Noted, and a question for the GP: no reassurance, no links.
    expect(reply, contains(_translator('en')('questions.cant_answer')));
    expect(reply, isNot(contains('http')));
    expect(reply, isNot(contains('normal')));
    expect(en.listQuestions(r.chat.chat), hasLength(1));
  });
}
