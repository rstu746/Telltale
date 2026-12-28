import 'package:advice_log/services/days.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_finder.dart';
import 'package:advice_log/services/local_classifier.dart';
import 'package:advice_log/services/stated_duration.dart';
import 'package:advice_log/services/text_utils.dart';

/// How a complaint in an entry relates to the entries before it.
enum Course {
  /// Not in the recent entries: a new complaint.
  fresh,

  /// The same episode going on ("back still sore", a sprain the next day).
  continuing,

  /// Seen recently, but a new episode ("migraine again", a new headache
  /// day).
  recurring,
}

/// One complaint in one entry, placed on the timeline.
class TimelineItem {
  const TimelineItem({
    required this.key,
    required this.topic,
    required this.course,
    required this.episodeStart,
    required this.day,
    this.previousEntryId,
    this.previousAt,
  });

  /// [ComplaintCounts.keyOf] of the complaint.
  final String key;
  final Topic topic;
  final Course course;

  /// When this episode started.
  final DateTime episodeStart;

  /// Day of the episode (1 on the day it started).
  final int day;

  /// The latest earlier entry with the same complaint, and when it was.
  final String? previousEntryId;
  final DateTime? previousAt;
}

/// One episode of one complaint: from its first entry to its last.
class Episode {
  Episode(this.key, this.topic, this.start, this.entryIds, this.end);

  final String key;
  final Topic topic;
  final DateTime start;
  DateTime end;
  final List<String> entryIds;

  int get days => Days.between(start, end) + 1;
}

/// Looks back at the last few entries for every complaint, to tell a
/// complaint that goes on from a new one, the way a person would:
///
/// - "still", "better", "worse", "nog steeds", "beter" about a complaint
///   seen in the last week: the same episode;
/// - "again", "weer", "is back": a new episode of it;
/// - otherwise lasting complaints (pain and injuries, a cold, a rash) seen
///   within two days go on; one-off kinds (a headache, dizziness, a racing
///   heart) are a new episode each day; a stomach, sleep or mood complaint
///   goes on from the day before.
///
/// Computed from the entries themselves, so the journal, Insights and the
/// doctor report always agree.
class ComplaintTimeline {
  /// [textOf] gives what the user wrote first in an entry (the chat
  /// decides on that, so the report must too); [alarmed] marks entries
  /// where urgent help was advised: the complaint it was about
  /// ([ComplaintCounts.alarmTopic]) stands on its own, so a sudden severe
  /// headache is never "a headache that came back".
  ComplaintTimeline(
    Iterable<Chat> entries, {
    String Function(Chat)? textOf,
    bool Function(Chat)? alarmed,
  }) {
    final sorted = entries.toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final last = <String, (Chat, Episode)>{};
    for (final c in sorted) {
      if (!c.isClassified) continue;
      final text = textOf?.call(c);
      final messages = (text ?? '').split(messageBreak);
      // Only the complaint the alarm was about stands apart (the same one
      // the counts mark "urgent-help message shown"); poor sleep mentioned in the
      // same entry goes on as usual.
      final alarmAt = (alarmed?.call(c) ?? false)
          ? ComplaintCounts.alarmTopic(c, text)
          : null;
      final items = <String, TimelineItem>{};
      for (final (i, t) in c.topics.indexed) {
        if (!_counts(t, i)) continue;
        final key = ComplaintCounts.keyOf(t);
        if (items.containsKey(key)) continue;
        final alarm = alarmAt == i;
        final before = alarm ? null : last[key];
        final course = before == null
            ? Course.fresh
            : courseOf(
                key,
                gapDays: _days(before.$1.createdAt, c.createdAt),
                // "Back still sore, head thumping again": the words about
                // this complaint, in the message that first named it (the
                // chat decided then; a later message doesn't change it).
                text: _about(key, _firstNaming(key, t, messages)),
                linked: c.continuesId == before.$1.id,
              );
        final Episode episode;
        if (course == Course.continuing) {
          episode = before!.$2
            ..end = c.createdAt
            ..entryIds.add(c.id);
        } else {
          episode = Episode(key, t, c.createdAt, [c.id], c.createdAt);
          // An entry where urgent help was advised is not an episode of
          // the everyday complaint: a sudden severe headache is not "a
          // headache that came back", and a night in hospital does not
          // make the stomach upset "lasting". The report lists it apart.
          if (!alarm) episodes.add(episode);
        }
        items[key] = TimelineItem(
          key: key,
          topic: t,
          course: course,
          episodeStart: episode.start,
          day: _days(episode.start, c.createdAt) + 1,
          previousEntryId: before?.$1.id,
          previousAt: before?.$1.createdAt,
        );
        if (!alarm) last[key] = (c, episode);
      }
      byEntry[c.id] = items;
    }
  }

  /// Per entry id: its complaints on the timeline.
  final Map<String, Map<String, TimelineItem>> byEntry = {};

  /// Every episode, oldest first.
  final List<Episode> episodes = [];

  /// Between the messages of an entry in the text [textOf] gives.
  static const String messageBreak = '\u2029';

  static final LocalClassifier _classifier = LocalClassifier();

  /// The first of [messages] that names the complaint [key] (a body part,
  /// or a complaint of [t]'s category); else the first message.
  static String _firstNaming(String key, Topic t, List<String> messages) {
    final part = key.startsWith('body:') ? key.substring(5) : null;
    for (final m in messages) {
      final names = part != null
          ? LocalClassifier.bodyPartsIn(m).contains(part)
          : _classifier.domainsIn(m).contains(t.domain);
      if (names) return m;
    }
    return messages.first;
  }

  /// The clauses of [raw] about [key]: for a body part, the clauses that
  /// name it (and those right after, until another part is named); for
  /// other complaints, the clauses that name no body part.
  static String _about(String key, String raw) {
    final clauses = [
      for (final (a, b) in ComplaintFinder.clauses(raw)) raw.substring(a, b),
    ];
    final part = key.startsWith('body:') ? key.substring(5) : null;
    final picked = <String>[];
    var inPart = false;
    for (final clause in clauses) {
      final parts = LocalClassifier.bodyPartsIn(clause);
      if (part == null) {
        if (parts.isEmpty) picked.add(clause);
        continue;
      }
      if (parts.isNotEmpty) inPart = parts.contains(part);
      if (inPart) picked.add(clause);
    }
    return TextUtils.normalize(
      (picked.isEmpty ? raw : picked.join('. ')).replaceAll("'", ' '),
    );
  }

  /// How long the user said the complaint [key] had been going on, in
  /// the words about it in [text] ("it started a week or two ago"), or
  /// null.
  static StatedDuration? statedFor(String key, String text) =>
      StatedDuration.inText(_about(key, text.replaceAll(messageBreak, '\n')));

  static bool _counts(Topic t, int index) =>
      ComplaintCounts.isComplaint(t) ||
      // A run logged on its own is an entry about exercise.
      (index == 0 && t.domain.id == 'fitness');

  static int _days(DateTime a, DateTime b) => Days.between(a, b);

  static final RegExp _goesOn = RegExp(
    r'\b(still|better|worse|improving|improved|easing|eased|same as|'
    r'nog steeds|nog altijd|zeurt nog|nog wat|beter|slechter|erger|minder|hetzelfde|'
    r'zelfde|since (monday|tuesday|wednesday|thursday|friday|saturday|'
    r'sunday|yesterday|last)|sinds (maandag|dinsdag|woensdag|donderdag|'
    r'vrijdag|zaterdag|zondag|gisteren|vorige))\b',
  );
  static final RegExp _again = RegExp(
    r'\b(again|is back|are back|back with|came back|another|opnieuw|'
    r'terug|nieuwe|new)\b|\bweer\b(?! (beter|wat beter|een beetje beter))',
  );

  /// Complaints that last from day to day.
  static bool _lasting(String key) =>
      key.startsWith('body:') || const {'respiratory', 'skin'}.contains(key);

  /// Complaints that come and go: each day is a new episode.
  static bool _oneOff(String key) =>
      const {'headache', 'dizziness', 'heart', 'crisis'}.contains(key);

  /// The course of [key], seen [gapDays] days after its last entry.
  /// [linked]: the entry was saved as an update of that one.
  static Course courseOf(
    String key, {
    required int gapDays,
    String text = '',
    bool linked = false,
  }) {
    if (gapDays > 7) return Course.fresh;
    if (linked) return Course.continuing;
    final again = _again.hasMatch(text);
    // "My back is hurting again" the next day: the same back pain.
    if (again && !_oneOff(key)) {
      final within = _lasting(key) ? 2 : 1;
      return gapDays <= within ? Course.continuing : Course.recurring;
    }
    if (_goesOn.hasMatch(text) && !again) {
      // "Headache still there" the next day goes on; a week later it is
      // another one.
      return _oneOff(key) && gapDays > 1 ? Course.recurring : Course.continuing;
    }
    if (again) return Course.recurring;
    // A headache can last a day or two (a migraine up to three); the next
    // day without "again" is the same one, later it is another.
    if (_oneOff(key)) {
      return gapDays <= 1 ? Course.continuing : Course.recurring;
    }
    if (_lasting(key)) {
      return gapDays <= 2 ? Course.continuing : Course.recurring;
    }
    return gapDays <= 1 ? Course.continuing : Course.recurring;
  }
}
