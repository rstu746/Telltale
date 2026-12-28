// Runs a realistic day of journaling through the real on-device model and
// prints the conversation, to judge how natural it feels.
//
//   xvfb-run flutter test integration_test/conversation_test.dart -d linux \
//     --dart-define=TEST_MODEL=gemma-4-e2b
import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/llm/ai_engine_router.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:advice_log/services/llm/on_device_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _modelId = String.fromEnvironment(
  'TEST_MODEL',
  defaultValue: 'gemma-4-e2b',
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('healthlog_conv');
    await Database.initForTesting(dir.path);
    registerServices();
    // The app loads texts through easy_localization; here the guide reads
    // the English file directly so the model gets the real wording.
    final texts = jsonDecode(
      File('assets/translations/en.json').readAsStringSync(),
    );
    String t(String key, {Map<String, String>? args}) {
      Object? node = texts;
      for (final part in key.split('.')) {
        node = (node as Map)[part];
      }
      var text = node as String;
      args?.forEach((k, v) => text = text.replaceAll('{$k}', v));
      return text;
    }

    getIt.unregister<AssistantService>();
    getIt.registerLazySingleton<AssistantService>(
      () => AssistantService(
        engine: () => getIt<AiEngineRouter>().engine,
        guided: GuidedAssistant(translate: t),
        guide: JournalGuide(translate: t),
      ),
    );
    await getIt<OnDeviceModelService>().initialize();
  });

  testWidgets('a day with a cold', (tester) async {
    final service = getIt<OnDeviceModelService>();
    await service.install(OnDeviceModels.byId(_modelId)!);
    expect(service.state.value.status, OnDeviceStatus.installed);
    await getIt<SettingsRepository>().saveProfile(
      const UserProfile(name: 'Sam', onboardingComplete: true),
    );

    final repo = getIt<ChatRepository>();
    final transcript = StringBuffer();

    Future<String> say(
      String? chatId,
      String text, {
      String lang = 'en',
    }) async {
      final watch = Stopwatch()..start();
      final result = await repo.sendMessage(
        chatId: chatId,
        content: text,
        languageCode: lang,
      );
      final reply = result.chat.messages.last.content;
      transcript
        ..writeln('USER: $text')
        ..writeln(
          'APP (${result.mode.name}, '
          '${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)}s): $reply',
        )
        ..writeln();
      return result.chat.chat.id;
    }

    transcript.writeln('=== Morning entry ===');
    final morning = await say(
      null,
      "I didn't sleep well, think it's because of my cold",
    );
    await say(morning, 'Kept waking up, blocked nose and a sore throat');
    await say(morning, 'Maybe 5 hours in total');

    // Move the morning entry to 08:10 so the afternoon sees it as earlier.
    final now = DateTime.now();
    final entry = Database.getChatById(morning)!;
    await Database.updateChat(
      entry.copyWith(createdAt: DateTime(now.year, now.month, now.day, 8, 10)),
    );

    transcript.writeln('=== Afternoon entry ===');
    final afternoon = await say(
      null,
      'Ah still feeling tired and a bit dizzy, like my head is full of '
      'cotton wool',
    );
    await say(afternoon, 'Should I still go to the gym tonight?');
    await say(afternoon, 'Could this be something serious?');

    transcript.writeln('=== Dutch ===');
    await say(null, 'Ik heb slecht geslapen en voel me grieperig', lang: 'nl');

    // ignore: avoid_print
    print('\n$transcript');
  }, timeout: const Timeout(Duration(minutes: 30)));
}
