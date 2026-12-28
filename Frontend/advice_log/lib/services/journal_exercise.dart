import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/services/entry_corrections.dart';

/// Exercise the user says they did in a journal entry ("afternoon walk with
/// the dog (50 minutes)", "18 miles this morning, longest run so far"), so
/// the Exercise tab can offer to log it with one tap.
///
/// Only what was done counts: questions ("can I run on it?"), plans ("6
/// mile tempo tomorrow", "ga proberen een wandeling"), negations ("skipped
/// my run") and figures of speech ("nose is running", "run to the loo",
/// "walking to the car") are left out.
class JournalExercise {
  const JournalExercise._();

  static final RegExp _sentence = RegExp(r'[^.!?\n\u2029]+[.!?]?');

  static final RegExp _notDone = RegExp(
    r"\b(tomorrow|tonight|later|next week|plan|planned|going to|gonna|will|"
    r"want to|wanna|should|could|might|maybe|hope|try|trying|"
    r"didn'?t|did not|couldn'?t|can'?t|cannot|skipped|skip|no |not |never|"
    r"bin off|instead of|"
    r"morgen|vanavond|straks|volgende week|plan|ga |gaan|wil|wou|zou|"
    r"moet|misschien|hoop|proberen|probeer|niet|geen|nooit|overgeslagen|"
    r"afgezegd|kon )",
    caseSensitive: false,
  );

  /// A sentence about what is still to come, wherever the word is ("long
  /// run of 20 miles tomorrow").
  static final RegExp _future = RegExp(
    r"\b(tomorrow|next (week|time)|this weekend|planned|morgen|"
    r"volgende week|gepland|dit weekend)\b",
    caseSensitive: false,
  );

  static final List<(Activity, RegExp)> _kinds = [
    (
      Activity.run,
      RegExp(
        r"\b(parkrun|long run|longest run|tempo( run)?|recovery (run|jog)|"
        r"intervals?|went for a (run|jog)|did a (run|jog)|"
        r"(good|great|mint|easy|nice|slow|quick|morning|evening|first) (run|jog)|"
        r"ran( \w+)? \d|ran (to|round|around|along)|jogged|"
        r"\d+(?:[.,]\d+)? ?(k|km|miles?|mi)\b|"
        r"hardgelopen|gaan hardlopen geweest|rondje hardlopen|"
        r"(gerend|gejogd)|duurloop|intervaltraining)\b",
        caseSensitive: false,
      ),
    ),
    (
      Activity.walk,
      RegExp(
        // "middagwandeling": the Dutch word can be part of a longer one.
        r"wandeling|gewandeld|ommetje|"
        r"\b(went for a walk|a walk\b|the walk\b|my walk|dog walk|walked|"
        r"walked the dog|walking the dog|took the dog out|"
        r"hike|hiked|hiking|wandelen geweest|"
        r"(ochtend|middag|avond|honden|hond)ronde|"
        r"rondje (met de hond|gelopen|wandelen|lopen)|met de hond (gelopen|"
        r"gewandeld|uit|weg))",
        caseSensitive: false,
      ),
    ),
    (
      Activity.cycle,
      RegExp(
        r"\b(cycled|bike ride|rode (my|the) bike|went cycling|spin class|"
        r"gefietst|fietstocht(je)?|fietsrondje|op de fiets naar|"
        r"op de racefiets|racefiets(tocht|rondje)|spinning)\b",
        caseSensitive: false,
      ),
    ),
    (
      Activity.swim,
      RegExp(
        r"\b(swam|went swimming|swim session|gezwommen|baantjes|"
        r"zwemmen geweest)\b",
        caseSensitive: false,
      ),
    ),
    (
      Activity.strength,
      RegExp(
        r"\b(gym session|went to the gym|at the gym|lifted weights|lifting weights|weights session|"
        r"strength (session|training)|leg day|"
        r"sportschool|krachttraining|gewichten|fitness gedaan)\b",
        caseSensitive: false,
      ),
    ),
    (Activity.yoga, RegExp(r"\b(yoga|pilates)\b", caseSensitive: false)),
    (
      Activity.football,
      RegExp(
        r"\b((played|had|after|at) (football|footie|five-a-side|"
        r"sunday league|5-a-side|a match|the match|a game)|"
        r"(football|footie|voetbal|five-a-side|5-a-side|sunday league) "
        r"(training|match|game|wedstrijd)|voetbald|gevoetbald|"
        r"voetbaltraining gehad|voetbalwedstrijd|wedstrijd gespeeld)\b",
        caseSensitive: false,
      ),
    ),
    (
      Activity.sport,
      RegExp(
        r"\b((played|had|after|at) (tennis|padel|hockey|squash|badminton|"
        r"netball|rugby|basketball|training)|"
        r"(hockey|tennis|padel|rugby|netball) (training|match|game|"
        r"wedstrijd)|getennist|gepadeld|gehockeyd|"
        r"hockeytraining gehad)\b",
        caseSensitive: false,
      ),
    ),
    (
      Activity.work,
      RegExp(
        // Heavy physical work: the hours count as activity for people
        // whose job is their exercise.
        r"\b(gemetseld|metselen|metselwerk|muren (ge)?stapel(d|en)|"
        r"stenen (ge)?sjouw(d|en)|stenen (ge)?stapel(d|en)|zwaar werk|"
        r"op de bouw|op de steiger|gesjouwd|"
        r"laid bricks|laying bricks|bricklaying|building a wall|"
        r"heavy (work|labour|lifting at work)|on site all day|"
        r"labouring|shovell?ing|dug (the|a)|digging)\b",
        caseSensitive: false,
      ),
    ),
  ];

  static final RegExp _minutes = RegExp(
    r"\b(\d{1,3})\s*(min|mins|minutes|minuten|minuutjes)\b",
    caseSensitive: false,
  );
  static final RegExp _hours = RegExp(
    r"\b(\d{1,2}(?:[.,]5)?|an?|een|half an?|een half|anderhalf)\s*"
    r"(hours?|hrs?|uur|u)\b",
    caseSensitive: false,
  );
  static final RegExp _quarter = RegExp(
    r"\b(a quarter of an hour|een kwartier|kwartiertje|kwartier)\b",
    caseSensitive: false,
  );

  /// The exercise in [text], each activity once, with its minutes when they
  /// were given in the same sentence.
  static List<(Activity, int?)> find(String text) {
    final found = <Activity, int?>{};
    for (final m in _sentence.allMatches(text)) {
      final s = m.group(0)!;
      if (s.trim().endsWith('?') || _future.hasMatch(s)) continue;
      for (final (activity, pattern) in _kinds) {
        final hit = pattern.firstMatch(s);
        if (hit == null) continue;
        // A plan or a negation before the activity ("didn't run",
        // "morgen een wandeling"); after it, it's about something else
        // ("walked, couldn't sleep").
        if (_notDone.hasMatch(s.substring(0, hit.start))) continue;
        if (activity == Activity.strength &&
            RegExp(
              r'\b(carry|carrying|tillen|getild|patient|patients|at work|'
              r'shift|op het werk)\b',
            ).hasMatch(s)) {
          continue;
        }
        found[activity] ??= minutesIn(s);
      }
    }
    return [for (final e in found.entries) (e.key, e.value)];
  }

  static final RegExp _distance = RegExp(
    r'\b(?:(\d{1,2}) ?[x×] ?)?(\d{1,3}(?:[.,]\d{1,2})?) ?(k|km|kms|'
    r'kilometers?|kilometres?|kilometer|miles?|mi|m)\b',
    caseSensitive: false,
  );

  /// Words between two distances that make them parts of one session
  /// ("5k jog then 4x1k", "2 km warm-up, 6x800m, 2 km cool-down").
  static final RegExp _joined = RegExp(
    r"(\bthen\b|\+|\bplus\b|followed by|\band\b|\bdaarna\b|"
    r"\ben toen\b|\bgevolgd door\b|\ben\b|,)",
    caseSensitive: false,
  );

  /// A set inside the distance before it ("10k with 6x800m").
  static final RegExp _included = RegExp(
    r"\b(with|including|incl|met|waarvan|inclusief|in which)\b",
    caseSensitive: false,
  );
  static final RegExp _segments = RegExp(
    r"\b(warm[- ]?up|cool[- ]?down|inlopen|uitlopen|reps?|repeats?|"
    r"intervals?|herhalingen)\b",
    caseSensitive: false,
  );

  /// A distance compared with, not done today ("my previous longest was
  /// 16 miles", "vorige week 20 km").
  static final RegExp _comparison = RegExp(
    r"\b(previous|last week|last time|before|than|vorige|vorig|dan\b|"
    r"usually|normaal|gemiddeld)\b",
    caseSensitive: false,
  );

  /// The distance done in [text], in km ("18 miles", "5k", "Easy 5k
  /// then 4x1k" = 9 km, "4x400m" = 1.6 km), or null. Questions, plans and
  /// distances compared with are left out.
  static double? distanceKmIn(String text) {
    for (final m in _sentence.allMatches(text)) {
      final s = m.group(0)!;
      if (s.trim().endsWith('?') || _future.hasMatch(s)) continue;
      final hits = <(int, int, double, bool)>[];
      for (final d in _distance.allMatches(s)) {
        if (_notDone.hasMatch(s.substring(0, d.start))) continue;
        final before = s.substring(0, d.start);
        if (_comparison.hasMatch(before.split(RegExp(r'[,;]')).last)) {
          continue;
        }
        final times = d.group(1) == null ? 1 : int.parse(d.group(1)!);
        final v = double.parse(d.group(2)!.replaceAll(',', '.'));
        final unit = d.group(3)!.toLowerCase();
        // Metres only for a set ("4x400m") or a clear track distance.
        if (unit == 'm' && (d.group(1) == null || v < 50)) continue;
        final km = switch (unit) {
          'm' => v / 1000,
          'mi' || 'mile' || 'miles' => v * DistanceUnit.kmPerMile,
          _ => v,
        };
        if (times < 1 || times > 30) continue;
        hits.add((d.start, d.end, km * times, d.group(1) != null));
      }
      if (hits.isEmpty) continue;
      var total = hits.first.$3;
      final parts = _segments.hasMatch(s) || hits.any((h) => h.$4);
      for (var i = 1; i < hits.length; i++) {
        final between = s.substring(hits[i - 1].$2, hits[i].$1);
        if (_included.hasMatch(between)) break;
        if (parts || _joined.hasMatch(between)) {
          total += hits[i].$3;
        } else {
          break;
        }
      }
      if (total > 0 && total < 400) {
        return double.parse(total.toStringAsFixed(1));
      }
    }
    return null;
  }

  /// Exercise written about in [entries] and counted from the journal
  /// (one per activity per day, newest first): the minutes when given, the
  /// distance on the first distance sport of the entry. Entries where
  /// urgent help was advised are left out.
  static List<ExerciseSession> sessionsFrom(
    Iterable<Chat> entries, {
    required String Function(Chat) textOf,
    bool Function(Chat)? alarmed,
  }) {
    String day(DateTime d) => '${d.year}-${d.month}-${d.day}';
    final seen = <String>{};
    final found = <ExerciseSession>[];
    final sorted = entries.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    for (final c in sorted) {
      if (alarmed?.call(c) ?? false) continue;
      final text = textOf(c);
      var distanceUsed = false;
      // What the user took off or added on the receipt counts too.
      for (final (activity, minutes) in EntryCorrections.activitiesOf(
        c.id,
        find(text),
      )) {
        if (!seen.add('${day(c.createdAt)}|${activity.id}')) continue;
        final km = activity.hasDistance && !distanceUsed
            ? distanceKmIn(text)
            : null;
        if (km != null) distanceUsed = true;
        found.add(
          ExerciseSession(
            id: 'journal-${c.id}-${activity.id}',
            at: c.createdAt,
            activity: activity,
            minutes: minutes ?? 0,
            distanceKm: km,
            fromJournal: true,
          ),
        );
      }
    }
    return found;
  }

  static final RegExp _hoursMinutes = RegExp(
    r'\b(\d)\s*h\s*([0-5]\d)\b',
    caseSensitive: false,
  );

  /// "50 minuten", "an hour", "1,5 uur", "1h50".
  static int? minutesIn(String s) {
    // "18k in 1h50": hours and minutes, as runners write them ("10u30"
    // is a time of day, so only "h" and one digit).
    if (_hoursMinutes.firstMatch(s) case final m?) {
      final v = int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!);
      return v >= 5 && v <= 720 ? v : null;
    }
    if (_minutes.firstMatch(s) case final m?) {
      final v = int.parse(m.group(1)!);
      return v >= 5 && v <= 300 ? v : null;
    }
    if (_hours.firstMatch(s) case final h?) {
      final n = h.group(1)!.toLowerCase();
      // "07.15 u" is a time of day, not a duration.
      if (h.group(2)!.toLowerCase() == 'u' && !RegExp(r'^\d$').hasMatch(n)) {
        return null;
      }
      final hours = switch (n) {
        'a' || 'an' || 'een' => 1.0,
        'half a' || 'half an' || 'een half' => 0.5,
        'anderhalf' => 1.5,
        _ => double.parse(n.replaceAll(',', '.')),
      };
      final minutes = (hours * 60).round();
      return minutes >= 5 && minutes <= 720 ? minutes : null;
    }
    if (_quarter.hasMatch(s)) return 15;
    return null;
  }
}
