import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/packs/period.dart';
import 'package:advice_log/services/levels.dart';
import 'package:advice_log/services/medicine_mentions.dart';
import 'package:advice_log/services/patterns/things.dart';
import 'package:advice_log/services/text_utils.dart';

/// What a feature of a day is.
enum FeatureKind {
  /// A complaint the user logged (its key).
  complaint,

  /// A workout or work day of one kind ([Activity.id]).
  activity,

  /// A workout longer than the user's usual ones.
  activityLong,

  /// More steps than usual (from the health app).
  stepsHigh,

  /// A short night: under 6 hours from the phone's health app, or
  /// 1.5 hours or more under the person's usual night there; or written
  /// ("slept badly").
  sleepShort,

  /// A low mood check-in (1 or 2 of 5).
  moodLow,

  /// A low energy check-in (1 or 2 of 5).
  energyLow,

  /// Something mentioned from a fixed list, in older versions; [thing]
  /// took its place.
  mention,

  /// A busy day, in the user's words ("office day", "drukke dag").
  busy,

  /// Something the entry mentions ([Thing.key]): read by the on-device
  /// model when installed, by the app's own word list otherwise.
  thing,

  /// A tracker marked yes (its id).
  tracker,

  /// A tracker higher than usual (its id).
  trackerHigh,

  /// From 2 days before to 3 days after a period start.
  periodWindow,
}

/// One thing that can be true or false on a day: an exposure (what came
/// first), an outcome (what may follow), or both.
class Feature {
  const Feature(
    this.id,
    this.kind,
    this.ref, {
    required this.exposure,
    required this.outcome,
  });

  /// "cx:headache", "act:run", "busy".
  final String id;
  final FeatureKind kind;

  /// The complaint key, tracker name, activity id or mention
  /// key it is about ('' when none).
  final String ref;

  final bool exposure;
  final bool outcome;

  @override
  String toString() => id;
}

/// One calendar day: whether the user logged it, and the value of each
/// feature on it. A feature missing from [values] is unknown that day: a
/// day without an entry is not a day without symptoms.
class DayRow {
  DayRow(this.day);

  final DateTime day;

  /// The user wrote in the journal or did a check-in.
  bool logged = false;

  final Map<String, bool> values = {};

  /// The features that are true this day because the phone's health app
  /// measured it (a short night, many steps, a long workout), whatever
  /// the entries said too.
  final Set<String> measured = {};

  bool? operator [](String id) => values[id];
}

/// An entry, as the pattern finder needs it.
typedef DayEntry = ({DateTime at, List<String> complaints, String words});

/// What the on-device model read in one entry.
typedef DayThings = ({DateTime at, List<Thing> things});

/// One row per calendar day from [from] to [to], built from everything the
/// user logged: entries (complaints and their words), check-ins,
/// workouts, health app data and trackers. Medicines are left out on
/// purpose: no pattern links a medicine to a complaint.
class DayTable {
  DayTable._(
    this.from,
    this.rows,
    this.features,
    this.periodStarts, {
    this.onceThings = const {},
  });

  final DateTime from;
  final List<DayRow> rows;
  final Map<String, Feature> features;

  /// The days a period started.
  final List<DateTime> periodStarts;

  /// Things mentioned on one day only, so not compared ([minThingDays]):
  /// key → that day. Enough to tell a link is one day short.
  final Map<String, Set<DateTime>> onceThings;

  int get loggedDays => rows.where((r) => r.logged).length;

  /// The row of [day], or null outside the table.
  DayRow? rowOf(DateTime day) {
    final i = Days.between(from, day);
    return i < 0 || i >= rows.length ? null : rows[i];
  }

  /// A busy or full day, in the user's words.
  static final RegExp busyWords = RegExp(
    r"\b(busy (day|week|shift|weekend)|long day|full day|office day|"
    r"day at the office|in the office|went to the office|did too much|"
    r"overdid it|overdo\w*|too much on|party|birthday|wedding|went out|"
    r"night out|errands|drukke? (dag|week|dienst|weekend)|lange dag|"
    r"volle dag|kantoordag|naar kantoor|op kantoor|te ?veel gedaan|"
    r"feest\w*|verjaardag|bruiloft|uitgaan|uitgeweest|boodschappen)\b",
  );

  /// A bad or short night, in the user's words.
  static final RegExp shortSleepWords = RegExp(
    r"\b(slept badly|slept terribly|slept awful(ly)?|bad night|rough night|"
    r"barely slept|hardly slept|didn ?t sleep|couldn ?t sleep|no sleep|"
    r"up all night|awake all night|(only|about|like) [1-5] hours? (of )?"
    r"sleep|slept (only |about |like )?[1-5] hours?|slecht geslapen|"
    r"slechte nacht|nauwelijks geslapen|amper geslapen|niet geslapen|"
    r"kort geslapen|wakker gelegen|(maar|pas) [1-5] uur geslapen)\b",
  );

  static final RegExp _periodComplaint = RegExp(
    r'period|menstru|ongesteld|cycle|cyclus',
    caseSensitive: false,
  );

  /// Entries about a medicine or its side effects.
  static const Set<String> _medicine = {'medicine', 'side-effects'};

  /// Days a thing must be mentioned on to be compared at all.
  static const int minThingDays = 2;

  /// Days between period days for the second to count as a new start.
  static const int _newCycleGap = 10;

  static DayTable build({
    required DateTime from,
    required DateTime to,
    List<DayEntry> entries = const [],
    List<CheckIn> checkIns = const [],
    List<ExerciseSession> sessions = const [],
    List<DailyMetrics> metrics = const [],
    List<Tracker> trackers = const [],
    List<TrackerValue> trackerValues = const [],
    List<DayThings> modelThings = const [],
    List<DayThings> notThings = const [],
  }) {
    final start = Days.start(from);
    final n = Days.between(start, to) + 1;
    final rows = [for (var i = 0; i < n; i++) DayRow(Days.add(start, i))];
    DayRow? row(DateTime d) {
      final i = Days.between(start, d);
      return i < 0 || i >= n ? null : rows[i];
    }

    final features = <String, Feature>{};
    void add(Feature f) => features.putIfAbsent(f.id, () => f);
    void set(DayRow r, String id, bool v) {
      // True wins: one entry that day said so.
      r.values[id] = (r.values[id] ?? false) || v;
    }

    // Which days were logged, and what was written on them.
    final words = <DayRow, StringBuffer>{};
    final complaintsOn = <DayRow, Set<String>>{};
    for (final e in entries) {
      final r = row(e.at);
      if (r == null) continue;
      r.logged = true;
      (words[r] ??= StringBuffer()).write(' ${e.words}');
      final set = complaintsOn[r] ??= {};
      for (final k in e.complaints) {
        if (k.startsWith('alarm|') || _medicine.contains(k.split('|').last)) {
          continue;
        }
        set.add(k);
      }
    }
    final moodOf = <DayRow, CheckIn>{};
    for (final c in checkIns) {
      final r = row(c.timestamp);
      if (r == null) continue;
      r.logged = true;
      moodOf[r] = c;
    }

    // Period days and starts, before the complaints: a period is not a
    // complaint to look for patterns of, it is the clock of the cycle.
    final periodTrackers = {
      for (final t in trackers)
        if (t.kind == TrackerKind.yesNo && _periodComplaint.hasMatch(t.name))
          t.id,
    };
    final periodDays = <DateTime>{};
    for (final r in rows) {
      final text = TextUtils.normalize(words[r]?.toString() ?? '');
      if (Period.mentionsDay(text) ||
          (complaintsOn[r] ?? const {}).any(_periodComplaint.hasMatch)) {
        periodDays.add(r.day);
      }
    }
    for (final v in trackerValues) {
      if (periodTrackers.contains(v.trackerId) && v.value > 0) {
        if (row(v.date) case final r?) periodDays.add(r.day);
      }
    }
    final sortedPeriod = periodDays.toList()..sort();
    final periodStarts = <DateTime>[];
    for (var i = 0; i < sortedPeriod.length; i++) {
      if (i == 0 ||
          Days.between(sortedPeriod[i - 1], sortedPeriod[i]) > _newCycleGap) {
        periodStarts.add(sortedPeriod[i]);
      }
    }

    // Complaints: known on every logged day, true where logged.
    final allComplaints = {
      for (final s in complaintsOn.values)
        for (final k in s)
          if (!_periodComplaint.hasMatch(k)) k,
    };
    for (final k in allComplaints) {
      add(
        Feature(
          'cx:$k',
          FeatureKind.complaint,
          k,
          exposure: true,
          outcome: true,
        ),
      );
    }
    for (final r in rows) {
      if (!r.logged) continue;
      final on = complaintsOn[r] ?? const {};
      for (final k in allComplaints) {
        set(r, 'cx:$k', on.contains(k));
      }
    }

    // What the user wrote about the day: every thing the entries mention,
    // from the model where it read them and the app's own word list.
    final thingsOn = <DayRow, Set<Thing>>{};
    for (final r in rows) {
      if (!r.logged) continue;
      thingsOn[r] = {...BuiltInThings.inText(words[r]?.toString() ?? '')};
    }
    for (final m in modelThings) {
      final r = row(m.at);
      if (r == null || !r.logged) continue;
      (thingsOn[r] ??= {}).addAll([
        for (final t in m.things)
          if (!MedicineMentions.names(t.key)) t,
      ]);
    }
    // What the user took off an entry on the receipt ("I didn't have
    // coffee"): not counted that day, whatever the words say.
    final notOn = <DayRow, Set<String>>{};
    for (final m in notThings) {
      final r = row(m.at);
      if (r == null) continue;
      final keys = {for (final t in m.things) t.key};
      thingsOn[r]?.removeWhere((t) => keys.contains(t.key));
      (notOn[r] ??= {}).addAll(keys);
    }
    // A thing seen on one day only can't show anything.
    final seenDays = <String, int>{};
    final categoryOf = <String, ThingCategory>{};
    for (final s in thingsOn.values) {
      for (final t in s) {
        // A short night tapped is a short night, counted below.
        if (t.key == BuiltInThings.shortNight) continue;
        seenDays[t.key] = (seenDays[t.key] ?? 0) + 1;
        categoryOf[t.key] ??= t.category;
      }
    }
    final thingKeys = [
      for (final e in seenDays.entries)
        if (e.value >= minThingDays) e.key,
    ]..sort();
    for (final k in thingKeys) {
      add(
        Feature('th:$k', FeatureKind.thing, k, exposure: true, outcome: false),
      );
    }
    for (final r in rows) {
      if (!r.logged) continue;
      final text = TextUtils.normalize(words[r]?.toString() ?? '');
      final on = {for (final t in thingsOn[r] ?? const <Thing>{}) t.key};
      for (final k in thingKeys) {
        set(r, 'th:$k', on.contains(k));
      }
      final busy = busyWords.hasMatch(text);
      if (busy) {
        add(
          const Feature(
            'busy',
            FeatureKind.busy,
            '',
            exposure: true,
            outcome: false,
          ),
        );
      }
      set(r, 'busy', busy);
      if ((shortSleepWords.hasMatch(text) &&
              !(notOn[r]?.contains(BuiltInThings.shortNight) ?? false)) ||
          on.contains(BuiltInThings.shortNight)) {
        set(r, 'sleep_short', true);
      }
    }

    // Check-ins: mood and energy are levels 0–10, low at 4 or less. A
    // level not given that day stays unknown.
    for (final e in moodOf.entries) {
      if (Levels.isLow(e.value.mood) case final low?) {
        set(e.key, 'mood_low', low);
      }
      if (Levels.isLow(e.value.energy) case final low?) {
        set(e.key, 'energy_low', low);
      }
    }
    if (moodOf.values.any((c) => Levels.isLow(c.mood) ?? false)) {
      add(
        const Feature(
          'mood_low',
          FeatureKind.moodLow,
          '',
          exposure: true,
          outcome: true,
        ),
      );
    }
    if (moodOf.values.any((c) => Levels.isLow(c.energy) ?? false)) {
      add(
        const Feature(
          'energy_low',
          FeatureKind.energyLow,
          '',
          exposure: true,
          outcome: true,
        ),
      );
    }

    // Workouts and work days. A day with any session or entry is known.
    final longMinutes = DayTable.longMinutes(sessions);
    final kinds = {for (final s in sessions) s.activity.id};
    for (final k in kinds) {
      add(
        Feature(
          'act:$k',
          FeatureKind.activity,
          k,
          exposure: true,
          outcome: false,
        ),
      );
    }
    final sessionsOn = <DayRow, List<ExerciseSession>>{};
    for (final s in sessions) {
      if (row(s.at) case final r?) {
        (sessionsOn[r] ??= []).add(s);
        if (s.fromHealth) r.measured.add('act:${s.activity.id}');
      }
    }
    // Long: longer than the user's usual workouts, far ("18k", "21 km"),
    // or called long in the entry ("long run", "lange duurloop").
    bool isLong(ExerciseSession s) {
      if (!s.activity.isExercise) return false;
      final km = longKm[s.activity.id];
      return s.minutes >= longMinutes ||
          km != null && (s.distanceKm ?? 0) >= km;
    }

    final longOn = <DayRow, Set<String>>{};
    for (final r in rows) {
      final measuredLong = [
        for (final s in sessionsOn[r] ?? const <ExerciseSession>[])
          if (isLong(s)) s,
      ];
      final kinds = {
        for (final s in measuredLong) s.activity.id,
        if (r.logged) ...longIn(words[r]?.toString() ?? ''),
      };
      if (kinds.isNotEmpty) longOn[r] = kinds;
      if (measuredLong.any((s) => s.fromHealth)) r.measured.add('act_long');
    }
    if (longOn.isNotEmpty) {
      // "Long runs" when every long workout was a run; "long workouts"
      // otherwise.
      final all = {for (final k in longOn.values) ...k};
      add(
        Feature(
          'act_long',
          FeatureKind.activityLong,
          all.length == 1 && longKm.containsKey(all.first) ? all.first : '',
          exposure: true,
          outcome: false,
        ),
      );
    }
    for (final r in rows) {
      final list = sessionsOn[r];
      if (!r.logged && list == null) continue;
      for (final k in kinds) {
        set(r, 'act:$k', list?.any((s) => s.activity.id == k) ?? false);
      }
      set(r, 'act_long', longOn.containsKey(r));
    }

    // The phone's health app (only when the user connected it): steps
    // and sleep, each against the person's own usual. What it measured
    // and what the entries say both count: a short night measured stays
    // short whatever the entry says, and one written about counts too.
    final steps = [
      for (final m in metrics)
        if (m.steps case final s?) s,
    ]..sort();
    final highSteps = steps.length >= 10
        ? (steps[steps.length ~/ 2] * 1.4).round()
        : null;
    final shortBelow = shortNightMinutes(metrics);
    for (final m in metrics) {
      final r = row(m.date);
      if (r == null) continue;
      if (highSteps != null && m.steps != null) {
        final high = m.steps! >= highSteps;
        set(r, 'steps_high', high);
        if (high) r.measured.add('steps_high');
      }
      if (m.sleepMinutes case final slept?) {
        final short = slept < shortBelow;
        set(r, 'sleep_short', short);
        if (short) r.measured.add('sleep_short');
      }
    }
    if (rows.any((r) => r['steps_high'] == true)) {
      add(
        const Feature(
          'steps_high',
          FeatureKind.stepsHigh,
          '',
          exposure: true,
          outcome: false,
        ),
      );
    }
    // A short night written about is known only where something was
    // logged; elsewhere it stays unknown.
    for (final r in rows) {
      if (r.logged && !r.values.containsKey('sleep_short')) {
        r.values['sleep_short'] = false;
      }
    }
    if (rows.any((r) => r['sleep_short'] == true)) {
      add(
        const Feature(
          'sleep_short',
          FeatureKind.sleepShort,
          '',
          exposure: true,
          outcome: true,
        ),
      );
    }

    // Trackers: known on the days they have a value.
    final byTracker = <String, List<TrackerValue>>{};
    for (final v in trackerValues) {
      (byTracker[v.trackerId] ??= []).add(v);
    }
    for (final t in trackers) {
      if (periodTrackers.contains(t.id)) continue;
      if (MedicineMentions.names(t.name)) continue;
      final values = byTracker[t.id] ?? const [];
      if (values.isEmpty) continue;
      switch (t.kind) {
        case TrackerKind.yesNo:
          add(
            Feature(
              'trk:${t.id}',
              FeatureKind.tracker,
              t.name,
              exposure: true,
              outcome: true,
            ),
          );
          for (final v in values) {
            if (row(v.date) case final r?) set(r, 'trk:${t.id}', v.value > 0);
          }
        case TrackerKind.score:
          add(
            Feature(
              'trk_high:${t.id}',
              FeatureKind.trackerHigh,
              t.name,
              exposure: true,
              outcome: true,
            ),
          );
          for (final v in values) {
            if (row(v.date) case final r?) {
              set(r, 'trk_high:${t.id}', v.value >= 7);
            }
          }
        case TrackerKind.count || TrackerKind.number:
          if (values.length < 8) continue;
          final sorted = [for (final v in values) v.value]..sort();
          final median = sorted[sorted.length ~/ 2];
          add(
            Feature(
              'trk_high:${t.id}',
              FeatureKind.trackerHigh,
              t.name,
              exposure: true,
              outcome: false,
            ),
          );
          for (final v in values) {
            if (row(v.date) case final r?) {
              set(r, 'trk_high:${t.id}', v.value > median && v.value > 0);
            }
          }
      }
    }

    // The days around a period start, known from 2 days before the first
    // start to 35 days after the last.
    if (periodStarts.isNotEmpty) {
      add(
        const Feature(
          'period_window',
          FeatureKind.periodWindow,
          '',
          exposure: true,
          outcome: false,
        ),
      );
      final first = Days.add(periodStarts.first, -2);
      final last = Days.add(periodStarts.last, 35);
      for (final r in rows) {
        if (r.day.isBefore(first) || r.day.isAfter(last)) continue;
        final near = periodStarts.any((s) {
          final k = Days.between(s, r.day);
          return k >= -2 && k <= 3;
        });
        r.values['period_window'] = near;
      }
    }

    final onceThings = <String, Set<DateTime>>{};
    for (final e in thingsOn.entries) {
      for (final t in e.value) {
        if (seenDays[t.key] == 1) (onceThings[t.key] ??= {}).add(e.key.day);
      }
    }
    return DayTable._(
      start,
      rows,
      features,
      periodStarts,
      onceThings: onceThings,
    );
  }

  /// From how many minutes a workout is a long one: an hour and a half
  /// for anyone, sooner for someone whose workouts are short (half as
  /// long again as their usual one, from [minSessionsForUsual] timed
  /// workouts on), never under an hour. Not "the longest quarter": for
  /// someone who mostly runs long, that line moved with every run, and a
  /// long run fell in and out of "long" from one entry to the next.
  static int longMinutes(Iterable<ExerciseSession> sessions) {
    final minutes = [
      for (final s in sessions)
        // A workout written about without its minutes says nothing here.
        if (s.minutes > 0 && s.activity.isExercise) s.minutes,
    ]..sort();
    if (minutes.length < minSessionsForUsual) return longForAnyone;
    final usual = minutes[minutes.length ~/ 2];
    return (usual * 3 ~/ 2).clamp(60, longForAnyone);
  }

  /// Minutes from which a workout is long for anyone.
  static const int longForAnyone = 90;

  /// Timed workouts needed before the user's usual one counts.
  static const int minSessionsForUsual = 6;

  /// Under 6 hours of sleep is a short night for anyone.
  static const int shortNight = 6 * 60;

  /// A night this much under the person's usual is short for them too.
  static const int shortOfUsual = 90;

  /// Nights measured before the person's usual night counts.
  static const int minNights = 7;

  /// The minutes of sleep under which a night counts as short: 6 hours,
  /// or 1.5 hours under the person's median night when that is more than
  /// 7.5 hours (from [minNights] measured nights on).
  static int shortNightMinutes(Iterable<DailyMetrics> metrics) {
    final nights = [
      for (final m in metrics)
        // A nap alone is not a night.
        if (m.sleepMinutes case final s? when s >= 120) s,
    ]..sort();
    if (nights.length < minNights) return shortNight;
    final median = nights[nights.length ~/ 2];
    // "At or more than 1.5 hours under": under that plus a minute.
    final usual = median - shortOfUsual + 1;
    return usual > shortNight ? usual : shortNight;
  }

  /// How far a workout goes before it counts as a long one, in km.
  static const Map<String, double> longKm = {
    'run': 15,
    'walk': 15,
    'cycle': 60,
    'swim': 3,
  };

  static final List<(String, RegExp)> _longWords = [
    (
      'run',
      RegExp(
        r'\b(long run|long runs|long slow run|half marathon|ran a marathon|'
        r'lange duurloop|duurloop|lange loop|halve marathon)\b',
      ),
    ),
    (
      'cycle',
      RegExp(
        r'\b(long (bike )?ride|long cycle|lange fietstocht|lange rit op de fiets)\b',
      ),
    ),
    (
      'walk',
      RegExp(r'\b(long hike|long walk|lange wandeling|lange wandeltocht)\b'),
    ),
  ];

  static final RegExp _notDone = RegExp(
    r"\b(no|skipped|missed|didn'?t do|did not do|geen|zonder|niet)"
    r'( (my|the|a|de|mijn|mn|m n|een))? $',
  );

  /// The kinds of workout [text] calls long ("long run today", "halve
  /// marathon"), not the ones it says didn't happen ("skipped my long
  /// run").
  static Set<String> longIn(String text) {
    final t = TextUtils.normalize(text);
    return {
      for (final (id, words) in _longWords)
        if (words
            .allMatches(t)
            .any((m) => !_notDone.hasMatch(t.substring(0, m.start))))
          id,
    };
  }
}
