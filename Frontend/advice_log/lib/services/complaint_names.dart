import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';

/// The one name of each complaint, on every screen: the journal and Today
/// chips, Insights, All symptoms, the doctor report and the appointment
/// list. Testers found "Slecht slapen" next to "Slechte slaap", "Shin pain"
/// next to "Shin injury" and "Nausea" in the journal next to "Stomach
/// upset" in All symptoms: each screen named a complaint by the labels it
/// happened to see. Now every screen asks [of] or [forKey].
///
/// The name of a complaint ([ComplaintCounts.keyOf]) is:
/// - a fixed name for sleep, tiredness, headache, dizziness and side
///   effects (`complaints.names.*`), a migraine staying a migraine;
/// - else the label the user's whole journal uses most for it ([learn]),
///   so it is the same in a 7-day and a 30-day view; for pain and injuries
///   a plain "Knee pain" / "Ankle injury" wins over a one-off "Ankle
///   soreness";
/// - else the label it was logged with.
class ComplaintNames {
  ComplaintNames._();

  /// Complaint key to the labels used for it in the whole journal.
  static Map<String, Map<String, int>> _labels = const {};

  /// Learns the labels of every complaint in [chats] (the whole journal).
  /// Called whenever the journal is read, so the names follow the entries.
  static void learn(Iterable<Chat> chats) {
    final labels = <String, Map<String, int>>{};
    for (final c in chats) {
      if (!c.isClassified) continue;
      for (final t in c.topics) {
        if (!ComplaintCounts.isComplaint(t) || t.tag.trim().isEmpty) continue;
        final l = labels[ComplaintCounts.keyOf(t)] ??= {};
        l[t.tag.trim()] = (l[t.tag.trim()] ?? 0) + 1;
      }
    }
    _labels = labels;
  }

  /// Forgets what [learn] saw (a new database, a test).
  static void forget() => _labels = const {};

  static final RegExp _plainBody = RegExp(
    r'^\S+( \S+)? (pain|injury)$|^\S+(pijn|blessure)$',
    caseSensitive: false,
  );

  /// The label the journal uses most for [key], or null when not learned.
  static String? learned(String key) {
    final l = _labels[key];
    if (l == null || l.isEmpty) return null;
    var names = l.keys.toList();
    // "Ankle injury" over "Ankle soreness" and "Ankle sprain".
    if (key.startsWith('body:')) {
      final plain = names.where(_plainBody.hasMatch).toList();
      if (plain.isNotEmpty) names = plain;
    }
    names.sort((a, b) {
      final byCount = l[b]!.compareTo(l[a]!);
      return byCount != 0 ? byCount : a.compareTo(b);
    });
    return names.first;
  }

  /// The one name of complaint [key] ([ComplaintCounts.keyOf]; without
  /// "alarm|" or "condition:…|"), logged here as [logged].
  static String forKey(
    String key,
    String logged,
    String Function(String key) translate,
  ) {
    final usual = learned(key) ?? logged;
    return ComplaintCounts.nameFor(key, usual, translate) ?? usual;
  }

  /// The name of topic [t] on every screen; context (food, a workout, a
  /// question about the app) keeps its own label.
  static String of(Topic t, String Function(String key) translate) {
    final label = t.label(translate);
    if (!ComplaintCounts.isComplaint(t)) return label;
    return forKey(ComplaintCounts.keyOf(t), label, translate);
  }

  /// [of] for a chip that may have no tag ([DomainBadge]).
  static String ofTag(
    HealthDomain domain,
    String? tag,
    String Function(String key) translate,
  ) => of(Topic(domain, tag ?? ''), translate);
}
