import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/days.dart';

/// How a challenge is going on a day: which day of how many, on how many
/// days it was kept, and the run of kept days up to now.
class ChallengeProgress {
  const ChallengeProgress({
    required this.tracker,
    required this.day,
    required this.total,
    required this.kept,
    required this.streak,
    required this.keptToday,
    required this.over,
  });

  final Tracker tracker;

  /// Day [day] of [total] (1 on the first day; [total] once it is over).
  final int day, total;

  /// Days it was kept, up to today.
  final int kept;

  /// Kept days in a row up to today (or yesterday, before today is noted).
  final int streak;
  final bool keptToday;

  /// Past its last day.
  final bool over;

  static DateTime start(Tracker t) => Days.start(t.added);

  static DateTime end(Tracker t) => DateTime.parse(t.endDay!);

  /// Whether [value] keeps the challenge for a day: a yes, or the goal of
  /// a count or number (any amount when there is no goal).
  static bool keeps(Tracker t, double? value) {
    if (value == null || value <= 0) return false;
    final goal = t.target;
    if (t.kind == TrackerKind.yesNo || goal == null) return true;
    return value >= goal;
  }

  /// Whether challenge [t] has ended by [now].
  static bool isOver(Tracker t, DateTime now) =>
      t.isChallenge && Days.start(now).isAfter(end(t));

  /// Whether [day] is one of challenge [t]'s days.
  static bool covers(Tracker t, DateTime day) {
    if (!t.isChallenge) return false;
    final d = Days.start(day);
    return !d.isBefore(start(t)) && !d.isAfter(end(t));
  }

  /// The progress of challenge [t] on [now], from [values] (its own).
  static ChallengeProgress of(
    Tracker t,
    List<TrackerValue> values,
    DateTime now,
  ) {
    final byDay = {for (final v in values) v.day: v.value};
    return _of(t, (day) => keeps(t, byDay[day]), now);
  }

  /// The progress of a named challenge made of [parts] (one group, one
  /// length): a day counts as kept when every part was kept. [values] are
  /// each part's own, by tracker id.
  static ChallengeProgress ofGroup(
    List<Tracker> parts,
    Map<String, List<TrackerValue>> values,
    DateTime now,
  ) {
    final byDay = {
      for (final t in parts)
        t.id: {
          for (final v in values[t.id] ?? const <TrackerValue>[])
            v.day: v.value,
        },
    };
    return _of(
      parts.first,
      (day) => parts.every((t) => keeps(t, byDay[t.id]![day])),
      now,
    );
  }

  static ChallengeProgress _of(
    Tracker t,
    bool Function(String day) keptOnDay,
    DateTime now,
  ) {
    final first = start(t), last = end(t);
    final today = Days.start(now);
    final total = Days.between(first, last) + 1;
    final over = today.isAfter(last);
    final upTo = over ? last : today;
    bool keptOn(DateTime d) => keptOnDay(CheckIn.dayKey(d));
    var kept = 0;
    for (var d = first; !d.isAfter(upTo); d = Days.add(d, 1)) {
      if (keptOn(d)) kept++;
    }
    final keptToday = !over && keptOn(today);
    // The run ends today, or yesterday while today is still open.
    var d = keptToday || over ? upTo : Days.add(upTo, -1);
    var streak = 0;
    while (!d.isBefore(first) && keptOn(d)) {
      streak++;
      d = Days.add(d, -1);
    }
    final day = over
        ? total
        : (Days.between(first, today) + 1).clamp(1, total).toInt();
    return ChallengeProgress(
      tracker: t,
      day: day,
      total: total,
      kept: kept,
      streak: streak,
      keptToday: keptToday,
      over: over,
    );
  }
}

/// What happened to the challenge offer under each entry, and what the
/// model read in it, so neither is asked again. In the encrypted settings,
/// gone with the entry and with "delete my health data".
class ChallengeOffers {
  ChallengeOffers._();

  static const String key = 'challengeOffers';

  /// Entries remembered; older ones are dropped.
  static const int keep = 80;

  static Map<String, dynamic> _all() => {
    for (final e in (Database.getSetting<Map>(key) ?? const {}).entries)
      '${e.key}': e.value,
  };

  static Future<void> _put(String id, Map<String, dynamic> value) async {
    final all = _all()..remove(id);
    all[id] = value;
    final keys = all.keys.toList();
    for (final k in keys.take((keys.length - keep).clamp(0, keys.length))) {
      all.remove(k);
    }
    await Database.setSetting(key, all);
  }

  static Map<String, dynamic> _of(String id) => switch (_all()[id]) {
    final Map m => {for (final e in m.entries) '${e.key}': e.value},
    _ => {},
  };

  /// "added", "dismissed" or "noted" for the entry [id]; null while open.
  static String? state(String id) => _of(id)['s'] as String?;

  static Future<void> setState(String id, String state) =>
      _put(id, {..._of(id), 's': state});

  /// Whether the model already read the entry [id], and what it found
  /// (null: no challenge).
  static ({bool read, Map<String, dynamic>? idea}) model(String id) {
    final m = _of(id);
    if (!m.containsKey('m')) return (read: false, idea: null);
    return (
      read: true,
      idea: switch (m['m']) {
        final Map i => {for (final e in i.entries) '${e.key}': e.value},
        _ => null,
      },
    );
  }

  static Future<void> setModel(String id, Map<String, dynamic>? idea) =>
      _put(id, {..._of(id), 'm': idea ?? false});

  /// The parts of a running challenge the user said no to under entry [id]
  /// ("Not today"): not asked there again.
  static Set<String> skipped(String id) => {
    for (final p in _of(id)['skip'] as List? ?? const []) '$p',
  };

  static Future<void> skip(String id, String trackerId) => _put(id, {
    ..._of(id),
    'skip': [...skipped(id), trackerId],
  });

  /// Whether the summary of finished challenge [trackerId] was put away.
  static bool summaryDone(String trackerId) =>
      state('finished|$trackerId') != null;

  static Future<void> putSummaryAway(String trackerId) =>
      setState('finished|$trackerId', 'dismissed');
}
