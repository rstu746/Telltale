import 'dart:convert';
import 'dart:io';

import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/understanding/situation_classifier.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Two-dimensional toy model: x points to sleep, y to stress.
  final toy = SituationClassifier(
    labels: ['none', 'sleep', 'stress'],
    weights: [
      [0, 0],
      [8, 0],
      [0, 8],
    ],
    bias: [1, 0, 0],
    minConfidence: 0.6,
    minMargin: 0.2,
  );

  test('answers only when clearly sure', () {
    expect(toy.classify([1, 0])?.id, 'sleep');
    expect(toy.classify([0, 3])?.id, 'stress', reason: 'length is ignored');
    // Halfway between: not sure enough.
    expect(toy.classify([1, 1]), isNull);
    // Nothing points anywhere: "none".
    expect(toy.classify([0, 0]), isNull);
  });

  test('the shipped classifier loads and covers every guide situation', () {
    final c = SituationClassifier.fromJson(
      File(SituationClassifier.asset).readAsStringSync(),
    );
    expect(c.labels, contains('none'));
    // A cut or graze and hay fever are found by their words only
    // ("grazed", "snee", "hooikoorts").
    for (final s in JournalGuide.situations.where(
      (s) => s.id != 'wound' && s.id != 'hay_fever',
    )) {
      expect(c.labels, contains(s.id));
    }
    expect(c.weights.first, hasLength(768));
    final meta =
        jsonDecode(File(SituationClassifier.asset).readAsStringSync()) as Map;
    expect(meta['model'], 'embeddinggemma-2-text-270m');
  });

  group('the guide uses what was understood', () {
    final guide = JournalGuide();

    test('only when no keyword matches', () {
      final d = guide.decide(
        turns: [(true, 'Voel me als een leeggelopen ballon')],
        understood: 'fatigue',
      )!;
      expect(d.primary.id, 'fatigue');
      expect(
        guide.decide(turns: [(true, 'Voel me als een leeggelopen ballon')]),
        isNull,
      );
      // A keyword still wins.
      expect(
        guide
            .decide(turns: [(true, 'Bad headache today')], understood: 'sleep')!
            .primary
            .id,
        'headache',
      );
    });

    test('safety rules never depend on the model', () {
      final d = guide.decide(
        turns: [
          (
            true,
            'Iets in mijn kuit voelde knappen bij het sprinten, nu kan ik '
                'amper lopen',
          ),
        ],
      )!;
      expect(d.primary.id, 'injury');
      expect(d.urgentNote, isNotNull);
    });

    test('"slapen" can be the temples', () {
      expect(
        guide.detect("Drukkend gevoel bij m'n slapen en voorhoofd").first.id,
        'headache',
      );
    });
  });
}
