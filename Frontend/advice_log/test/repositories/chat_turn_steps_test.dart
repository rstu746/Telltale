import 'dart:io';

import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

String _t(String key, {Map<String, String>? args}) => key;

/// Each step of a chat turn on its own, with what it leaves for the next.
void main() {
  late Directory dir;
  late ChatRepository repo;
  late AssistantService assistant;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('turn_steps');
    await Database.initForTesting(dir.path);
    assistant = AssistantService(
      engine: () => null,
      guided: GuidedAssistant(translate: _t),
    );
    repo = ChatRepository(assistant, SettingsRepository());
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  /// A turn for [content], stored in a new entry or in [chatId].
  Future<ChatTurn> turnFor(String content, {String? chatId}) async {
    final chat = chatId == null
        ? await repo.addChat('New entry')
        : Database.getChatById(chatId)!;
    final message = await repo.addMessage(chat.id, content);
    return ChatTurn(
      chat: chat,
      userMessage: message,
      languageCode: 'en',
      isNewEntry: chatId == null,
    );
  }

  test('the steps run in this order', () {
    expect(repo.turnSteps, [
      'classify',
      'learn',
      'safety',
      'reply',
      'timeline',
      'persist',
    ]);
  });

  group('classify', () {
    test('a first message classifies the entry and stores it', () async {
      final turn = await turnFor('My lower back hurts a lot, about 7/10');
      await repo.runTurnStep('classify', turn);
      expect(turn.chat.domain, HealthDomain.pain);
      expect(turn.chat.tag, 'Lower back pain');
      expect(Database.getChatById(turn.chat.id)!.tag, 'Lower back pain');
      // No reply yet.
      expect(Database.getMessagesForChat(turn.chat.id).length, 1);
    });

    test('a later message adds a complaint', () async {
      final first = await repo.sendMessage(
        content: 'My lower back hurts a lot',
        languageCode: 'en',
      );
      final id = first.chat.chat.id;
      final turn = await turnFor('and now my head hurts too', chatId: id);
      await repo.runTurnStep('classify', turn);
      expect(turn.chat.otherTopics.map((t) => t.domain), [
        HealthDomain.headache,
      ]);
      expect(Database.getChatById(id)!.otherTopics, turn.chat.otherTopics);
    });

    Future<int?> severityAfter(String question) async {
      final first = await repo.sendMessage(
        content: 'My lower back hurts',
        languageCode: 'en',
      );
      final id = first.chat.chat.id;
      await repo.addAIResponse(id, question, inResponseToId: '');
      final turn = await turnFor('8', chatId: id);
      await repo.runTurnStep('classify', turn);
      return turn.chat.severity;
    }

    test('a bare number answers a scale question', () async {
      final rated = assistant.ratedSeverity('8', askedScale: true);
      expect(rated, isNotNull);
      expect(
        await severityAfter('On a scale from 1 to 10, how bad is it?'),
        rated,
      );
    });

    test('a bare number after any other "10" is not a rating', () async {
      final before = (await repo.sendMessage(
        content: 'My lower back hurts',
        languageCode: 'en',
      )).chat.chat.severity;
      expect(
        await severityAfter('Did it start more than 10 minutes ago?'),
        before,
      );
    });
  });

  group('safety', () {
    test('an alarm covers the entry and this message', () async {
      final turn = await turnFor('Crushing chest pain spreading to my arm');
      await repo.runTurnStep('safety', turn);
      expect(turn.history.length, 1);
      expect(turn.safety, SafetyLevel.emergency);
      expect(turn.alarmNow, SafetyLevel.emergency);
    });

    test('a calm message raises nothing', () async {
      final turn = await turnFor('Slept badly, a bit tired');
      await repo.runTurnStep('safety', turn);
      expect(turn.safety, SafetyLevel.none);
      expect(turn.alarmNow, SafetyLevel.none);
    });
  });

  test('reply answers without storing anything', () async {
    final turn = await turnFor('My lower back hurts a lot, about 7/10');
    for (final step in ['classify', 'learn', 'safety', 'reply']) {
      await repo.runTurnStep(step, turn);
    }
    expect(turn.reply!.text, 'guide.pain.ack guide.pain.question');
    expect(turn.reply!.guided, isTrue);
    expect(Database.getMessagesForChat(turn.chat.id).length, 1);
  });

  test('timeline confirms readings, not on an alarm', () async {
    final calm = await turnFor('Bloeddruk 148/92 vanochtend');
    await repo.runTurnStep('safety', calm);
    await repo.runTurnStep('timeline', calm);
    expect(calm.readingsNote, isNotNull);

    final alarm = await turnFor(
      'Crushing chest pain spreading to my arm, blood pressure 190/120',
    );
    await repo.runTurnStep('safety', alarm);
    await repo.runTurnStep('timeline', alarm);
    expect(alarm.readingsNote, isNull);
    expect(alarm.courseNote, isNull);
  });

  test('persist stores the reply with its notes, in order', () async {
    final turn = await turnFor('My lower back hurts');
    turn
      ..reply = const AssistantReply('The reply.')
      ..courseNote = 'Back again.';
    await repo.runTurnStep('persist', turn);
    final messages = Database.getMessagesForChat(turn.chat.id);
    expect(messages.map((m) => m.isByUser), [true, false]);
    expect(messages.last.content, 'Back again.\n\nThe reply.');
  });

  test('asksForScale finds a real scale question only', () {
    for (final q in [
      'On a scale from 1 to 10, how bad is it?',
      'How bad is it, out of 10?',
      'Op een schaal van 1 tot 10, hoe erg is het?',
      'Hoeveel pijn, van 1 tot 10?',
      'How bad is it (1-10)?',
    ]) {
      expect(ChatRepository.asksForScale(q), isTrue, reason: q);
    }
    for (final q in [
      'Did it start more than 10 minutes ago?',
      'Was that in 2010?',
      'Rest for 10 days and see how it goes.',
      '',
    ]) {
      expect(ChatRepository.asksForScale(q), isFalse, reason: q);
    }
  });
}
