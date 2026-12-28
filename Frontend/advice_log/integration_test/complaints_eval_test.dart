// Complaint finding with the on-device understanding model reading the
// clauses no keyword matched, on labelled sets, for scoring with
// tool/complaints/score.py.
//
//   xvfb-run flutter test integration_test/complaints_eval_test.dart -d linux \
//     --dart-define=SETS=/a.json,/b.json --dart-define=OUT=/out.json
import 'dart:convert';
import 'dart:io';

import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/complaint_finder.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/understanding/situation_classifier.dart';
import 'package:advice_log/services/understanding/understanding_model_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _sets = String.fromEnvironment('SETS');
const _out = String.fromEnvironment('OUT');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'complaints with the understanding model',
    (tester) async {
      final dir = await Directory.systemTemp.createTemp('healthlog_complaints');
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
      final understanding = getIt<UnderstandingModelService>();
      await understanding.install();
      expect(understanding.state.value.error, isNull);
      final finder = ComplaintFinder();
      final out = <Map<String, dynamic>>[];
      var asked = 0;
      final timer = Stopwatch();
      for (final path in _sets.split(',')) {
        for (final t
            in (jsonDecode(File(path).readAsStringSync()) as List)
                .cast<Map<String, dynamic>>()) {
          final text = t['text'] as String;
          List<Map<String, dynamic>> rows(List<Complaint> found) => [
            for (final f in found)
              {
                'domain': f.domain.id,
                'tag': f.tag,
                'parts': [?f.part],
              },
          ];
          timer.start();
          final withModel = await finder.find(
            text,
            understood: (clause) {
              asked++;
              return understanding.classify(clause);
            },
          );
          timer.stop();
          out.add({
            'set': path.split('/').last,
            'text': text,
            'want': t['complaints'],
            'classify': rows(await finder.find(text)),
            'finder': rows(withModel),
          });
        }
      }
      // ignore: avoid_print
      print(
        'clauses read by the model: $asked, '
        'time per message ${timer.elapsedMilliseconds ~/ out.length} ms',
      );
      File(_out).writeAsStringSync(jsonEncode(out));
    },
    timeout: const Timeout(Duration(minutes: 30)),
  );
}
