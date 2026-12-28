import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_edge_ai/flutter_edge_ai.dart';

/// What the classifier recognised, with how sure it is (0..1).
typedef Understood = ({String id, double confidence});

/// Picks the journal situation from an EmbeddingGemma vector with a small
/// linear model (one row of weights per situation), trained on a few
/// hundred labelled example complaints in English and Dutch and measured on
/// separate test sentences (see `tool/understanding/`).
///
/// It answers only when it is clearly sure; otherwise the entry is left to
/// the general assistant, as when no keyword matches. "none" (a rash, a
/// dentist appointment) is a label of its own, so those aren't forced into
/// a situation.
class SituationClassifier {
  SituationClassifier({
    required this.labels,
    required this.weights,
    required this.bias,
    required this.minConfidence,
    required this.minMargin,
    this.taskType = TaskType.sentenceSimilarity,
  }) : assert(weights.length == labels.length && bias.length == labels.length);

  static const String asset = 'assets/understanding/situation_classifier.json';

  final List<String> labels;
  final List<List<double>> weights;
  final List<double> bias;
  final double minConfidence;
  final double minMargin;

  /// The prompt style the training vectors were made with.
  final TaskType taskType;

  factory SituationClassifier.fromJson(String source) {
    final j = jsonDecode(source) as Map<String, dynamic>;
    List<double> doubles(Object? v) => [
      for (final x in v as List) (x as num).toDouble(),
    ];
    return SituationClassifier(
      labels: (j['labels'] as List).cast<String>(),
      weights: [for (final row in j['weights'] as List) doubles(row)],
      bias: doubles(j['bias']),
      minConfidence: (j['minConfidence'] as num).toDouble(),
      minMargin: (j['minMargin'] as num).toDouble(),
      taskType: TaskType.values.byName(j['taskType'] as String),
    );
  }

  /// Probabilities per label for [vector], in [labels] order.
  List<double> probabilities(List<double> vector) {
    final norm = math.sqrt(vector.fold<double>(0, (a, x) => a + x * x));
    final x = norm == 0 ? vector : [for (final v in vector) v / norm];
    final logits = [
      for (var i = 0; i < labels.length; i++) bias[i] + _dot(weights[i], x),
    ];
    final top = logits.reduce(math.max);
    final exps = [for (final l in logits) math.exp(l - top)];
    final sum = exps.fold<double>(0, (a, e) => a + e);
    return [for (final e in exps) e / sum];
  }

  /// The situation, or null for "none" or when it isn't sure enough.
  Understood? classify(List<double> vector) {
    final p = probabilities(vector);
    final order = List.generate(p.length, (i) => i)
      ..sort((a, b) => p[b].compareTo(p[a]));
    final best = order.first;
    final margin = p[best] - (order.length > 1 ? p[order[1]] : 0);
    if (labels[best] == 'none' ||
        p[best] < minConfidence ||
        margin < minMargin) {
      return null;
    }
    return (id: labels[best], confidence: p[best]);
  }

  static double _dot(List<double> a, List<double> b) {
    var s = 0.0;
    final n = math.min(a.length, b.length);
    for (var i = 0; i < n; i++) {
      s += a[i] * b[i];
    }
    return s;
  }
}
