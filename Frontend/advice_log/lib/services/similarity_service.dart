import 'package:advice_log/models/chat.dart';
import 'package:advice_log/services/complaint_counts.dart';

class RelatedEntry {
  final Chat chat;

  /// Share of the complaints the two entries have in common (0–1).
  final double score;

  const RelatedEntry(this.chat, this.score);
}

/// Finds earlier entries about the same complaint as the current one.
///
/// Two entries are alike when they share a classified complaint, counted
/// the same way as everywhere else in the app ([ComplaintCounts.keyOf]):
/// "Back pain" and "Lower back pain" are one complaint, a sore throat and a
/// good breakfast are not, however many words they have in common. An
/// entry without a complaint (a good day, a meal, a workout) has nothing
/// to compare.
class SimilarityService {
  /// [documents] maps chat id to what the user wrote in that entry; it
  /// decides whether a topic counts as a complaint there (a blood pressure
  /// question without a reading is not one).
  List<RelatedEntry> findRelated({
    required Chat current,
    required String currentText,
    required List<Chat> candidates,
    required Map<String, String> documents,
    int limit = 3,
  }) {
    final mine = _complaints(current, currentText);
    if (mine.isEmpty) return const [];

    final results = <RelatedEntry>[];
    for (final other in candidates) {
      if (other.id == current.id) continue;
      final theirs = _complaints(other, documents[other.id]);
      final shared = mine.intersection(theirs).length;
      if (shared == 0) continue;
      final larger = mine.length > theirs.length ? mine.length : theirs.length;
      results.add(RelatedEntry(other, shared / larger));
    }

    // Most in common first, then the most recent.
    results.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      return byScore != 0
          ? byScore
          : b.chat.createdAt.compareTo(a.chat.createdAt);
    });
    return results.take(limit).toList();
  }

  static Set<String> _complaints(Chat c, String? text) => {
    for (final t in c.topics)
      if (ComplaintCounts.countsIn(t, text)) ComplaintCounts.keyOf(t),
  };
}
