import 'dart:io';

import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/llm/ai_engine_router.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

String _t(String key, {Map<String, String>? args}) => key;

void main() {
  late Directory dir;
  late ChatRepository repo;
  late SettingsRepository settings;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_test');
    await Database.initForTesting(dir.path);
    settings = SettingsRepository();
    repo = ChatRepository(
      AssistantService(
        engine: () => null,
        guided: GuidedAssistant(translate: _t),
      ),
      settings,
    );
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('offline turn creates, classifies and answers an entry', () async {
    final result = await repo.sendMessage(
      content: 'My lower back hurts a lot, about 7/10',
      languageCode: 'en',
    );

    expect(result.mode, AiMode.guided);
    expect(result.safety, SafetyLevel.none);
    final chat = result.chat.chat;
    expect(chat.domain, HealthDomain.pain);
    expect(chat.tag, 'Lower back pain');
    // 7/10 is stored as typed.
    expect(chat.severity, 7);
    expect(chat.classificationConfirmed, isFalse);
    expect(result.chat.messages.map((m) => m.isByUser), [true, false]);
    expect(
      result.chat.messages.last.content,
      'guide.pain.ack guide.pain.question',
    );

    final second = await repo.sendMessage(
      chatId: chat.id,
      content: 'Since Monday',
      languageCode: 'en',
    );
    expect(second.chat.messages.length, 4);
    expect(second.chat.chat.severity, 7);
    // Journal first: one question, then no advice, only where to go (the
    // GP, since this is 7/10) and the notes on the Visit tab.
    expect(
      second.chat.messages.last.content,
      'guide.thanks guide.pain.gp guide.visit',
    );
    // Classification happens once.
    expect(second.chat.chat.tag, 'Lower back pain');
  });

  test('confirming and correcting the classification', () async {
    final first = await repo.sendMessage(
      content: 'Feeling down today',
      languageCode: 'en',
    );
    final id = first.chat.id;

    final confirmed = await repo.confirmClassification(id);
    expect(confirmed.chat.classificationConfirmed, isTrue);
    expect(confirmed.chat.domain, first.chat.chat.domain);

    final corrected = await repo.confirmClassification(
      id,
      domain: HealthDomain.mental,
      tag: 'Low mood',
    );
    expect(corrected.chat.domain, HealthDomain.mental);
    expect(corrected.chat.tag, 'Low mood');
  });

  test('related entries, summaries, search and delete', () async {
    final a = await repo.sendMessage(
      content: 'Lower back pain after gardening',
      languageCode: 'en',
    );
    await repo.sendMessage(
      content: 'Slept badly, insomnia',
      languageCode: 'en',
    );
    final c = await repo.sendMessage(
      content: 'My lower back is sore again',
      languageCode: 'en',
    );

    expect(c.related.map((r) => r.chat.id), [a.chat.id]);

    final summarized = await repo.summarize(c.chat.id, languageCode: 'en');
    expect(summarized.chat.summary, 'My lower back is sore again.');

    expect((await repo.searchChats('gardening')).map((x) => x.id), [a.chat.id]);

    await repo.deleteChat(a.chat.id);
    expect((await repo.getAllChats()).length, 2);
    expect(Database.getMessagesForChat(a.chat.id), isEmpty);
  });

  test(
    'emergency wording is flagged and answered with urgent advice',
    () async {
      final result = await repo.sendMessage(
        content: 'Sudden crushing chest pain and I feel faint',
        languageCode: 'en',
      );
      expect(result.safety, SafetyLevel.emergency);
      expect(result.chat.messages.last.content, 'guided.emergency');
    },
  );

  test('profile and check-ins persist', () async {
    await settings.saveProfile(
      const UserProfile(
        name: 'Sam',
        reasons: {UsageReason.fitness},
        onboardingComplete: true,
      ),
    );
    expect(settings.getProfile().name, 'Sam');
    expect(settings.getProfile().reasons, {UsageReason.fitness});

    final checkIns = CheckInRepository();
    await checkIns.saveToday(mood: 2, energy: 3);
    await checkIns.saveToday(mood: 4, energy: 5);
    expect(checkIns.getAll().length, 1);
    // The fourth face of five is level 8 of 10.
    expect(checkIns.getToday()!.mood, 8);

    await settings.clearHealthData();
    expect(checkIns.getAll(), isEmpty);
    expect(settings.getProfile().name, 'Sam');

    await settings.resetAll();
    expect(settings.getProfile().onboardingComplete, isFalse);
  });

  test('training is named by its activity, not "Workout"', () async {
    final run = await repo.sendMessage(
      content: 'Great 10k run this morning, felt strong',
      languageCode: 'en',
    );
    expect(
      run.chat.chat.topics
          .where((t) => t.domain == HealthDomain.fitness)
          .map((t) => t.tag),
      ['Running'],
    );
    final walk = await repo.sendMessage(
      content: 'Knees are sore again after the walk to the shops',
      languageCode: 'en',
    );
    expect(
      walk.chat.chat.topics
          .where((t) => t.domain == HealthDomain.fitness)
          .map((t) => t.tag),
      ['Walking'],
    );
  });
}
