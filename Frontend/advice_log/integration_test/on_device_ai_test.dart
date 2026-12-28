// Runs the real on-device model through the app's own services.
//
//   xvfb-run flutter test integration_test/on_device_ai_test.dart -d linux \
//     --dart-define=TEST_MODEL=qwen-2.5-1.5b
//
// Downloads the model on first run (1.6 GB for Qwen, 2.6 GB for Gemma 4).
import 'dart:io';

import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/llm/ai_engine_router.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/llm/on_device_llm_engine.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:advice_log/services/llm/on_device_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _modelId = String.fromEnvironment(
  'TEST_MODEL',
  defaultValue: 'qwen-2.5-1.5b',
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  final watch = Stopwatch();

  void log(String message) =>
      // ignore: avoid_print
      print(
        '[${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)}s] $message',
      );

  setUpAll(() async {
    watch.start();
    dir = await Directory.systemTemp.createTemp('healthlog_it');
    await Database.initForTesting(dir.path);
    registerServices();
    await getIt<OnDeviceModelService>().initialize();
  });

  testWidgets(
    'download and run the on-device model',
    (tester) async {
      final service = getIt<OnDeviceModelService>();
      final option = OnDeviceModels.byId(_modelId)!;
      expect(service.state.value.status, isNot(OnDeviceStatus.unsupported));

      var lastLogged = -10;
      service.state.addListener(() {
        final s = service.state.value;
        if (s.status == OnDeviceStatus.downloading &&
            s.progress >= lastLogged + 10) {
          lastLogged = s.progress;
          log('download ${s.progress}%');
        }
      });

      log('installing ${option.displayName}');
      await service.install(option);
      log(
        'install finished: ${service.state.value.status} '
        '${service.state.value.error ?? ''}',
      );
      expect(service.state.value.status, OnDeviceStatus.installed);
      expect(getIt<AiEngineRouter>().mode, AiMode.onDevice);

      // Classification with constrained JSON output.
      final assistant = getIt<AssistantService>();
      final c = await assistant.classify(
        'Since yesterday I have a throbbing pain in my lower back after '
        'lifting heavy boxes, about 6 out of 10.',
      );
      log(
        'classification: ${c.domain.id} / ${c.tag} / severity ${c.severity} '
        '/ ${c.symptoms} / "${c.title}"',
      );
      expect(c.domain, anyOf(HealthDomain.pain, HealthDomain.injury));

      // A full conversational turn through the repository, streamed.
      final repo = getIt<ChatRepository>();
      final partials = <String>[];
      final first = await repo.sendMessage(
        content: 'My lower back hurts since yesterday after lifting boxes.',
        languageCode: 'en',
        onPartial: partials.add,
      );
      final reply = first.chat.messages.last.content;
      log('reply (${partials.length} partial updates): $reply');
      expect(first.mode, AiMode.onDevice);
      expect(reply.trim(), isNotEmpty);
      expect(partials.length, greaterThan(1));

      final second = await repo.sendMessage(
        chatId: first.chat.id,
        content: 'About 6 out of 10. Sitting makes it worse.',
        languageCode: 'en',
      );
      log('follow-up reply: ${second.chat.messages.last.content}');
      expect(second.chat.messages, hasLength(4));
      // The follow-up must not just repeat the first reply.
      expect(
        second.chat.messages.last.content,
        isNot(first.chat.messages.last.content),
      );
      expect(second.chat.chat.severity, isNotNull);

      // Dutch.
      final dutch = await repo.sendMessage(
        content: 'Ik heb al drie dagen hoofdpijn en ben erg moe.',
        languageCode: 'nl',
      );
      log(
        'dutch: ${dutch.chat.chat.domain.id} / ${dutch.chat.chat.tag} -> '
        '${dutch.chat.messages.last.content}',
      );

      final summary = await repo.summarize(first.chat.id, languageCode: 'en');
      log('summary: ${summary.chat.summary}');
      expect(summary.chat.summary, isNotEmpty);

      // App restart: a fresh service restores the installed model from
      // storage and must still generate on the device.
      final restarted = OnDeviceModelService(
        readSelectedId: () => option.id,
        writeSelectedId: (_) async {},
      );
      await restarted.initialize();
      expect(restarted.state.value.isReady, isTrue);
      final afterRestart = await OnDeviceLlmEngine(restarted).chat(
        system: 'You are a helpful assistant. Answer in one short sentence.',
        history: const [LlmTurn(isUser: true, text: 'Say hello.')],
        maxOutputTokens: 40,
      );
      log('after restart: $afterRestart');
      expect(afterRestart.trim(), isNotEmpty);
    },
    timeout: const Timeout(Duration(minutes: 30)),
  );
}
