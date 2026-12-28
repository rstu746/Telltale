// Measures how well a small embedding model (EmbeddingGemma 2, 270M)
// recognises journal situations, against the keyword rules. Embeds the
// example phrases and a labelled test set and writes the vectors, timings
// and keyword picks to OUT for scoring.
//
//   xvfb-run flutter test integration_test/classifier_eval_test.dart -d linux \
//     --dart-define=PROTOTYPES=/path/prototypes.json \
//     --dart-define=TESTSET=/path/testset.json --dart-define=OUT=/path/out.json
import 'dart:convert';
import 'dart:io';

import 'package:advice_log/services/journal_guide.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_edge_ai_litertlm/flutter_edge_ai_litertlm.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _prototypes = String.fromEnvironment('PROTOTYPES');
const _testset = String.fromEnvironment('TESTSET');
const _out = String.fromEnvironment('OUT');
const _revision = '9be6e8b90982095dc05c2bd162e4b954ee4dbac7';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'embedding classifier evaluation',
    (tester) async {
      final prototypes =
          (jsonDecode(File(_prototypes).readAsStringSync()) as Map)
              .cast<String, List<dynamic>>();
      final testset = (jsonDecode(File(_testset).readAsStringSync()) as List)
          .cast<Map<String, dynamic>>();

      await FlutterEdgeAi.initialize(
        embeddingBackends: const [LiteRtEmbeddingBackend()],
      );
      final install = Stopwatch()..start();
      await FlutterEdgeAi.installEmbedder()
          .modelFromNetwork(
            'https://huggingface.co/litert-community/'
            'embeddinggemma-2-text-270m-litert-lm/resolve/$_revision/'
            'embeddinggemma-2-text-270m.litertlm',
          )
          .install();
      final load = Stopwatch()..start();
      final embedder = await FlutterEdgeAi.getActiveEmbedder();
      final loadMs = load.elapsedMilliseconds;
      // ignore: avoid_print
      print('installed in ${install.elapsed}, loaded in $loadMs ms');

      final timings = <int>[];
      Future<List<double>> embed(String text, TaskType type) async {
        final w = Stopwatch()..start();
        final v = await embedder.embed(
          EmbeddingInput.text(text),
          taskType: type,
        );
        timings.add(w.elapsedMicroseconds);
        return v;
      }

      final guide = JournalGuide();
      final out = <String, dynamic>{'loadMs': loadMs};
      for (final type in [
        TaskType.classification,
        TaskType.sentenceSimilarity,
      ]) {
        out['prototypes_${type.name}'] = {
          for (final e in prototypes.entries)
            e.key: [for (final t in e.value) await embed(t as String, type)],
        };
        out['test_${type.name}'] = [
          for (final t in testset) await embed(t['text'] as String, type),
        ];
      }
      out['keyword'] = [
        for (final t in testset)
          guide.detect(t['text'] as String).firstOrNull?.id ?? 'none',
      ];
      timings.sort();
      out['embedMicros'] = {
        'median': timings[timings.length ~/ 2],
        'p95': timings[(timings.length * 0.95).floor()],
        'count': timings.length,
      };
      await embedder.close();
      await File(_out).writeAsString(jsonEncode(out));
      // ignore: avoid_print
      print('embed median ${out['embedMicros']}');
    },
    timeout: const Timeout(Duration(minutes: 30)),
  );
}
