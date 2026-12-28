import 'dart:convert';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/patterns/day_table.dart';
import 'package:advice_log/services/patterns/link_reactions.dart';
import 'package:advice_log/services/patterns/pattern_reader.dart';
import 'package:advice_log/services/patterns/pattern_words.dart';
import 'package:advice_log/services/patterns/quick_things.dart';
import 'package:advice_log/services/patterns/thing_reader.dart';
import 'package:clock/clock.dart';

/// A link one day short of being shown: a complaint and a thing that came
/// together on one day only, or that the model read but whose days didn't
/// hold. On the next entry with the complaint, the app asks about the
/// thing ([DayQuestion]).
class Suspicion {
  const Suspicion({
    required this.complaintId,
    required this.question,
    this.lastAsked,
    this.skips = 0,
  });

  /// "cx:headache".
  final String complaintId;

  /// The [DayQuestion] id: "water".
  final String question;
  final DateTime? lastAsked;
  final int skips;

  Map<String, Object> toJson() => {
    'c': complaintId,
    'q': question,
    if (lastAsked != null) 'at': lastAsked!.millisecondsSinceEpoch,
    if (skips > 0) 'skips': skips,
  };

  static Suspicion? fromJson(Object? j) {
    if (j is! Map) return null;
    final c = j['c'], q = j['q'], at = j['at'], skips = j['skips'];
    if (c is! String || q is! String) return null;
    return Suspicion(
      complaintId: c,
      question: q,
      lastAsked: at is int ? DateTime.fromMillisecondsSinceEpoch(at) : null,
      skips: skips is int ? skips : 0,
    );
  }

  Suspicion copyWith({DateTime? lastAsked, int? skips}) => Suspicion(
    complaintId: complaintId,
    question: question,
    lastAsked: lastAsked ?? this.lastAsked,
    skips: skips ?? this.skips,
  );
}

/// The links one day short, kept small (encrypted, backed up, wiped with
/// the data): which complaint, which question, when it was last asked and
/// how often it was skipped.
abstract final class Suspicions {
  static const String key = 'patternSuspicions';

  /// Not asked again about the same thing within this time.
  static const Duration askAgainAfter = Duration(days: 7);

  /// Skipped this often: not asked again.
  static const int maxSkips = 2;

  /// Kept at most (the newest).
  static const int max = 12;

  static List<Suspicion> all() {
    final text = Database.getSetting<String>(key);
    if (text == null) return const [];
    Object? raw;
    try {
      raw = jsonDecode(text);
    } on FormatException {
      return const [];
    }
    if (raw is! List) return const [];
    return [
      for (final j in raw)
        if (Suspicion.fromJson(j) case final s?) s,
    ];
  }

  static Future<void> _save(List<Suspicion> list) => Database.setSetting(
    key,
    jsonEncode([
      for (final s in list.skip(list.length > max ? list.length - max : 0))
        s.toJson(),
    ]),
  );

  /// [complaintId] and [thingId] (pattern features) are one day short.
  /// Only complaints the user logged, and things there is a question for.
  static Future<void> note(String complaintId, String thingId) async {
    if (!complaintId.startsWith('cx:')) return;
    final q = QuickThings.questionAbout(thingId);
    if (q == null) return;
    if (LinkReactions.isHidden('$thingId>$complaintId')) return;
    final now = all();
    if (now.any((s) => s.complaintId == complaintId && s.question == q.id)) {
      return;
    }
    await _save([...now, Suspicion(complaintId: complaintId, question: q.id)]);
  }

  /// The days in the last [PatternReader.windowDays] on which
  /// [complaintId] was logged with [thingId] that day or the day before;
  /// a thing mentioned on one day only counts too.
  static int together(DayTable t, String complaintId, String thingId) {
    if (t.rows.isEmpty) return 0;
    final from = Days.add(t.rows.last.day, -(PatternReader.windowDays - 1));
    final once = thingId.startsWith('th:')
        ? t.onceThings[thingId.substring(3)] ?? const <DateTime>{}
        : const <DateTime>{};
    bool on(DateTime d) => t.rowOf(d)?[thingId] == true || once.contains(d);
    // Each day of the thing counts once, as for a link
    // ([PatternReader.separateTimes]).
    final used = <DateTime>{};
    for (final r in t.rows) {
      if (r.day.isBefore(from) || r[complaintId] != true) continue;
      for (final day in [Days.add(r.day, -1), r.day]) {
        if (!used.contains(day) && on(day)) {
          used.add(day);
          break;
        }
      }
    }
    return used.length;
  }

  /// After the days were counted again: the app's own rules' pairs that
  /// came together on one day short of [PatternReader.minRuleDays] are noted,
  /// and the ones that now rest on enough days (shown as a link) are
  /// dropped.
  static Future<void> update(DayTable t, PatternWords w) async {
    final before = all();
    final kept = [
      for (final s in before)
        if (QuickThings.question(s.question) case final q?
            when together(t, s.complaintId, q.about.first) <
                PatternReader.minRuleDays)
          s,
    ];
    final hidden = LinkReactions.hiddenIds();
    final added = <Suspicion>[];
    for (final (things, complaintWords, _) in PatternReader.builtIn) {
      for (final o in t.features.values) {
        if (o.kind != FeatureKind.complaint) continue;
        final name = '${o.ref} ${w.featureName(o)} ${o.id}'.toLowerCase();
        if (!complaintWords.hasMatch(name)) continue;
        for (final thingId in things) {
          final q = QuickThings.questionAbout(thingId);
          if (q == null || hidden.contains('$thingId>${o.id}')) continue;
          if ([
            ...kept,
            ...added,
          ].any((s) => s.complaintId == o.id && s.question == q.id)) {
            continue;
          }
          if (together(t, o.id, thingId) == PatternReader.minRuleDays - 1) {
            added.add(Suspicion(complaintId: o.id, question: q.id));
          }
        }
      }
    }
    if (added.isEmpty && kept.length == before.length) return;
    await _save([...kept, ...added]);
  }

  /// The one question to ask on [chat] (whose user wrote [words]): about
  /// a thing one day short of a link with one of its complaints. Not when
  /// asked about in the last [askAgainAfter], skipped [maxSkips] times,
  /// said in the words already, or tapped for the day on the Write sheet.
  static ({Suspicion suspicion, DayQuestion question, String key})? forEntry(
    Chat chat,
    String words,
  ) {
    final list = all();
    if (list.isEmpty) return null;
    final keys = {
      for (final t in chat.topics)
        if (ComplaintCounts.isComplaint(t)) ComplaintCounts.keyOf(t),
    };
    if (keys.isEmpty) return null;
    final now = clock.now();
    final day = Days.start(chat.createdAt);
    Set<String>? tappedThatDay;
    Set<String> tapped() => tappedThatDay ??= {
      for (final e in EntryThings.allTapped().entries)
        if (e.key == chat.id || _onDay(e.key, day))
          for (final choice in e.value) ?QuickThings.kindOf(choice),
    };
    for (final s in list) {
      if (!s.complaintId.startsWith('cx:')) continue;
      final key = s.complaintId.substring(3);
      if (!keys.contains(key)) continue;
      // Asked or skipped about the same thing with another complaint
      // counts too.
      final same = list.where((x) => x.question == s.question);
      if (same.any((x) => x.skips >= maxSkips)) continue;
      if (same.any(
        (x) =>
            x.lastAsked != null && now.difference(x.lastAsked!) < askAgainAfter,
      )) {
        continue;
      }
      final q = QuickThings.question(s.question);
      if (q == null) continue;
      if (QuickThings.saidIn(q, words) || tapped().contains(q.id)) continue;
      return (suspicion: s, question: q, key: key);
    }
    return null;
  }

  static bool _onDay(String chatId, DateTime day) {
    final c = Database.getChatById(chatId);
    return c != null && Days.start(c.createdAt) == day;
  }

  /// The question about [question] was answered, or skipped: not asked
  /// again for a week, whatever complaint it came with, and not at all
  /// once skipped [maxSkips] times.
  static Future<void> asked(String question, {bool skipped = false}) async {
    final now = clock.now();
    await _save([
      for (final s in all())
        if (s.question == question)
          s.copyWith(lastAsked: now, skips: s.skips + (skipped ? 1 : 0))
        else
          s,
    ]);
  }
}
