// Runs labelled messages through the app's complaint finding (keywords
// only, no models) and writes what it found, for scoring with
// tool/complaints/score.py. Skipped unless SETS is given:
//
//   SETS=a.json,b.json OUT=out.json flutter test test/eval/complaints_eval_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/complaint_finder.dart';
import 'package:advice_log/services/local_classifier.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _topic(Topic t) => {
  'domain': t.domain.id,
  'tag': t.tag,
  'parts': LocalClassifier.bodyPartsIn(t.tag).toList(),
};

void main() {
  final sets = Platform.environment['SETS'];
  test(
    'complaint finding on labelled sets',
    () async {
      final assistant = AssistantService(engine: () => null);
      final finder = ComplaintFinder();
      final out = <Map<String, dynamic>>[];
      for (final path in sets!.split(',')) {
        for (final t
            in (jsonDecode(File(path).readAsStringSync()) as List)
                .cast<Map<String, dynamic>>()) {
          final text = t['text'] as String;
          final c = await assistant.classify(
            text,
            languageCode: t['lang'] as String,
          );
          out.add({
            'set': path.split('/').last,
            'text': text,
            'want': t['complaints'],
            'classify': [
              if (c.domain.id != 'general') _topic(Topic(c.domain, c.tag)),
              for (final o in c.others) _topic(o),
            ],
            'finder': [
              for (final f in await finder.find(text))
                {
                  'domain': f.domain.id,
                  'tag': f.tag,
                  'parts': [?f.part],
                },
            ],
          });
        }
      }
      File(
        Platform.environment['OUT']!,
      ).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(out));
    },
    skip: sets == null ? 'set SETS to run' : false,
  );
}
