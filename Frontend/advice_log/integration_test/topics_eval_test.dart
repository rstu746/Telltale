// Tags a labelled multi-topic set with the real models and writes what
// each source found, for scoring (tool/understanding/).
//
//   xvfb-run flutter test integration_test/topics_eval_test.dart -d linux \
//     --dart-define=TESTSET=/path/multitopic_set.json --dart-define=OUT=/path/out.json
import 'dart:convert';
import 'dart:io';

import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/llm/ai_engine_router.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:advice_log/services/local_classifier.dart';
import 'package:advice_log/services/understanding/situation_classifier.dart';
import 'package:advice_log/services/understanding/understanding_model_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'candidate_models.dart';

const _testset = String.fromEnvironment('TESTSET');
const _out = String.fromEnvironment('OUT');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('multi-topic tagging', (tester) async {
    final set = (jsonDecode(File(_testset).readAsStringSync()) as List)
        .cast<Map<String, dynamic>>();
    final dir = await Directory.systemTemp.createTemp('healthlog_topics');
    await Database.initForTesting(dir.path);
    await getIt.reset();
    registerServices();
    getIt.unregister<UnderstandingModelService>();
    getIt.registerLazySingleton<UnderstandingModelService>(
      () => UnderstandingModelService(
        models: getIt(),
        readInstalled: () => false,
        writeInstalled: (_) async {},
        loadClassifier: () async =>
            File(SituationClassifier.asset).readAsStringSync(),
      ),
    );
    await getIt<OnDeviceModelService>().initialize();
    await getIt<OnDeviceModelService>().install(testModel);
    await getIt<UnderstandingModelService>().install();
    final withModel = AssistantService(
      engine: () => getIt<AiEngineRouter>().engine,
      understand: getIt<UnderstandingModelService>().classify,
    );
    final noModel = AssistantService(
      engine: () => null,
      understand: getIt<UnderstandingModelService>().classify,
    );
    final guide = JournalGuide();
    final local = LocalClassifier();
    final out = <Map<String, dynamic>>[];
    for (final t in set) {
      final text = t['text'] as String;
      final watch = Stopwatch()..start();
      final full = await withModel.classify(text);
      final ms = watch.elapsedMilliseconds;
      final guided = await noModel.classify(text);
      out.add({
        'keywords': [for (final k in guide.topicsIn(text)) k.domain.id],
        'local': local.classify(text).domain.id,
        'guided': [
          guided.domain.id,
          for (final o in guided.others) o.domain.id,
        ],
        'model': [full.domain.id, for (final o in full.others) o.domain.id],
        'modelTags': [full.tag, for (final o in full.others) o.tag],
        'ms': ms,
      });
      // ignore: avoid_print
      print('${out.length}/${set.length} ${out.last['model']} $ms ms');
    }
    await File(_out).writeAsString(jsonEncode(out));
  }, timeout: const Timeout(Duration(minutes: 40)));
}
