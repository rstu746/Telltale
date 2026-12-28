import 'package:advice_log/services/packs/period.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/local_classifier.dart';

/// Result of classifying a log entry.
class Classification {
  final HealthDomain domain;

  /// Short, specific label, e.g. "Lower back pain".
  final String tag;

  /// Severity from 0 to 10 (10 worst), as typed or from the wording, if
  /// known.
  final int? severity;

  final List<String> symptoms;

  /// Short title for the entry.
  final String? title;

  /// Other topics in the entry besides [domain] / [tag] (at most three).
  final List<Topic> others;

  const Classification({
    required this.domain,
    required this.tag,
    this.severity,
    this.symptoms = const [],
    this.title,
    this.others = const [],
  });

  static const int maxOthers = 4;

  /// The crisis topic in each language.
  static const Set<String> crisisTags = {
    'Suicidal thoughts',
    'Suïcidale gedachten',
  };

  /// [others] without the main topic or duplicates, at most [maxOthers].
  /// Pain and injuries count once per body part ("Back pain" and
  /// "Shoulder pain" are two complaints); other categories once each.
  /// [max] is higher when the user picks the topics themselves.
  static List<Topic> cleanOthers(
    HealthDomain main,
    Iterable<Topic> others, {
    int max = maxOthers,
    String? mainTag,
  }) {
    bool body(HealthDomain d) =>
        d == HealthDomain.pain || d == HealthDomain.injury;
    String? key(HealthDomain d, String tag) {
      // Suicidal thoughts are never folded into another mental topic.
      if (crisisTags.contains(tag)) return 'crisis';
      // "Worrying" and "Low mood", "Poor sleep" and "Fatigue" are
      // different complaints; "Migraine" and "Headache" are one.
      if (!body(d) || Period.isCrampsTag(tag)) {
        return ComplaintCounts.keyOf(Topic(d, tag));
      }
      final parts = LocalClassifier.bodyPartsIn(tag).toList()..sort();
      // No body part: the same as any other pain or injury.
      return parts.isEmpty ? null : 'body:${parts.join('+')}';
    }

    final seen = <String>{HealthDomain.general.id};
    var hasBody = body(main);
    final mainKey = key(main, mainTag ?? '');
    if (mainKey != null) seen.add(mainKey);
    final result = <Topic>[];
    for (final t in others) {
      final k = key(t.domain, t.tag);
      if (k == null) {
        if (hasBody) continue;
        hasBody = true;
        result.add(t);
        continue;
      }
      if (body(t.domain)) hasBody = true;
      if (seen.add(k)) result.add(t);
    }
    // A pain with no body part next to one with a part is the same pain.
    if (result.any((t) => body(t.domain) && key(t.domain, t.tag) != null)) {
      result.removeWhere((t) => body(t.domain) && key(t.domain, t.tag) == null);
    }
    result.sort(
      (a, b) =>
          (crisisTags.contains(b.tag) ? 1 : 0) -
          (crisisTags.contains(a.tag) ? 1 : 0),
    );
    return result.take(max).toList();
  }
}
