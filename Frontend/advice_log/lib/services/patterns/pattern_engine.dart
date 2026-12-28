import 'dart:math' as math;

import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/patterns/day_table.dart';
import 'package:advice_log/services/patterns/fisher.dart';

/// When the outcome is looked for, after an exposure day.
enum Lag {
  /// The same day.
  sameDay(0, 0),

  /// The next day.
  nextDay(1, 1),

  /// The next day or the one after.
  within2(1, 2);

  const Lag(this.first, this.last);

  /// Days after the exposure day.
  final int first;
  final int last;
}

/// Whether the outcome came more or less often after the exposure.
enum Direction { more, less }

/// How sure the app is of a finding.
enum FindingLevel {
  /// Passed every check: enough days, a clear difference, in several
  /// different weeks, and not a fluke among everything that was compared.
  pattern,

  /// Seen, but not on enough days yet. Never in a report.
  earlySign,
}

/// What the app counted for one exposure and one outcome.
class PatternCount {
  const PatternCount({
    required this.exposure,
    required this.outcome,
    required this.lag,
    required this.a,
    required this.b,
    required this.c,
    required this.d,
    required this.hitDays,
    required this.exposureDays,
    this.observations = const [],
  });

  final Feature exposure;
  final Feature outcome;
  final Lag lag;

  /// Exposure days followed by the outcome, and not.
  final int a, b;

  /// Other days followed by the outcome, and not.
  final int c, d;

  /// The exposure days the outcome followed, oldest first.
  final List<DateTime> hitDays;

  /// Every exposure day that counted, oldest first.
  final List<DateTime> exposureDays;

  /// Every day (or cycle) that counted, oldest first, for checking that a
  /// link holds in both halves of the period.
  final List<({DateTime day, bool exposed, bool outcome})> observations;

  int get exposed => a + b;
  int get others => c + d;
  double get rateExposed => exposed == 0 ? 0 : a / exposed;
  double get rateOthers => others == 0 ? 0 : c / others;

  Direction get direction =>
      rateExposed >= rateOthers ? Direction.more : Direction.less;

  /// One-sided p in the direction it went.
  double get p => direction == Direction.more
      ? Fisher.greater(a, b, c, d)
      : Fisher.less(a, b, c, d);

  bool get isCycle => exposure.kind == FeatureKind.periodWindow;

  @override
  String toString() =>
      '$exposure -> $outcome (${lag.name}): $a/$exposed vs $c/$others';
}

/// A finding to show: the counts, how sure the app is, and the days
/// behind it, for "tap to see the days".
class PatternFinding {
  const PatternFinding(this.count, this.level, {this.q, this.hunch = false});

  final PatternCount count;
  final FindingLevel level;

  /// The p after the correction for everything compared (null for a hunch,
  /// which was the user's own single question).
  final double? q;

  /// The user asked the app to track this one.
  final bool hunch;

  Direction get direction => count.direction;

  @override
  String toString() => '${level.name} $count q=$q';
}

/// A link the user asked the app to keep counting ("crash after a busy
/// day").
class Hunch {
  const Hunch(this.exposure, this.outcome, this.lag);

  final String exposure;
  final String outcome;
  final Lag lag;

  Map<String, Object> toJson() => {
    'exposure': exposure,
    'outcome': outcome,
    'lag': lag.name,
  };

  static Hunch? fromJson(Object? json) {
    if (json is! Map) return null;
    final e = json['exposure'], o = json['outcome'], l = json['lag'];
    if (e is! String || o is! String || l is! String) return null;
    final lag = Lag.values.where((v) => v.name == l).firstOrNull;
    return lag == null ? null : Hunch(_renamed(e), _renamed(o), lag);
  }

  /// Older versions counted a fixed list of mentions ("m:coffee"); those
  /// are things now ("th:coffee").
  static String _renamed(String id) {
    if (!id.startsWith('m:')) return id;
    final k = id.substring(2);
    return switch (k) {
      'exercise' => 'th:gym',
      'food' => 'th:fast_food',
      _ => 'th:$k',
    };
  }

  @override
  bool operator ==(Object other) =>
      other is Hunch &&
      other.exposure == exposure &&
      other.outcome == outcome &&
      other.lag == lag;

  @override
  int get hashCode => Object.hash(exposure, outcome, lag);
}

/// What the finder found, and whether there was enough to look at.
class PatternReport {
  const PatternReport({
    required this.enoughData,
    required this.loggedDays,
    required this.spanDays,
    required this.tested,
    this.patterns = const [],
    this.earlySigns = const [],
    this.hunches = const [],
    this.features = const [],
  });

  /// At least [PatternEngine.minSpanDays] days with entries on most of
  /// them. Without it nothing is claimed.
  final bool enoughData;
  final int loggedDays;
  final int spanDays;

  /// How many links had enough days to be compared.
  final int tested;

  final List<PatternFinding> patterns;
  final List<PatternFinding> earlySigns;

  /// The user's hunches with their counts so far, whatever they show.
  final List<PatternFinding> hunches;

  /// Everything the table knew about, for picking a hunch to count.
  final List<Feature> features;
}

/// Looks for links over time that are hard to see by eye: what tends to
/// follow what, the same day, the next day or within two days, and what
/// comes around a period start. Plain statistics on the user's own days;
/// no model is involved and nothing leaves the phone.
///
/// Every link between an exposure (a workout, a busy day, a
/// short night, something mentioned, a complaint) and an outcome (a
/// complaint, low energy or mood, a high reading) is counted on the days
/// both are known. A day without an entry is unknown, never "fine".
///
/// A link only becomes a [FindingLevel.pattern] when all of these hold:
///
/// - the period spans [minSpanDays] days with entries on [minCoverage] of
///   them;
/// - at least [minExposed] exposure days, [minOthers] other days and
///   [minOutcome] outcome days;
/// - a clear difference: twice as often (or half as often) and at least
///   [minDifference] apart;
/// - it held in [minWeeks] different weeks ([minCycles] cycles for a
///   period link);
/// - Fisher's exact test, corrected with Benjamini–Hochberg for every link
///   compared, below [falseDiscoveryRate]. Looking at many links at once
///   finds flukes; this is what keeps them out.
///
/// For a lag the outcome must be absent on the exposure day itself, so a
/// complaint that simply carries on is not counted as following anything.
class PatternEngine {
  const PatternEngine();

  static const int minSpanDays = 21;
  static const double minCoverage = 0.6;
  static const int minExposed = 4;
  static const int minOthers = 10;
  static const int minOutcome = 4;
  static const int minHits = 3;
  static const double minDifference = 0.30;
  static const double minRatio = 2;
  static const int minWeeks = 3;
  static const int minCycles = 3;

  /// Stretches of 6 days away from a period start, at least.
  static const int minCycleOthers = 6;
  static const double falseDiscoveryRate = 0.01;

  /// Early signs shown at most, and how strong they must already look.
  static const int maxEarlySigns = 2;
  static const double earlySignP = 0.1;

  /// Patterns shown at most.
  static const int maxPatterns = 8;

  PatternReport find(DayTable table, {List<Hunch> hunches = const []}) {
    final logged = table.rows.where((r) => r.logged).toList();
    final firstLogged = logged.isEmpty ? null : logged.first.day;
    final span = firstLogged == null
        ? 0
        : Days.between(firstLogged, table.rows.last.day) + 1;
    final enough =
        span >= minSpanDays && logged.length >= (span * minCoverage).ceil();

    final hunchFindings = [
      for (final h in hunches)
        if (_hunch(table, h) case final f?) f,
    ];
    if (!enough) {
      return PatternReport(
        enoughData: false,
        loggedDays: logged.length,
        spanDays: span,
        tested: 0,
        hunches: hunchFindings,
        features: table.features.values.toList(),
      );
    }

    // Count every link with enough days to compare.
    final counts = <PatternCount>[];
    for (final e in table.features.values) {
      if (!e.exposure) continue;
      for (final o in table.features.values) {
        if (!o.outcome || e.id == o.id) continue;
        for (final lag in _lagsFor(e, o)) {
          final c = count(table, e, o, lag);
          if (c != null && _testable(c)) counts.add(c);
        }
      }
    }

    // One per exposure, outcome and direction: the lag that shows it best.
    final best = <String, PatternCount>{};
    for (final c in counts) {
      final key = '${c.exposure.id}|${c.outcome.id}|${c.direction.name}';
      final old = best[key];
      if (old == null || c.p < old.p) best[key] = c;
    }
    final family = best.values.toList();
    final q = _benjaminiHochberg([for (final c in family) c.p]);

    final patterns = <PatternFinding>[];
    final early = <PatternFinding>[];
    for (var i = 0; i < family.length; i++) {
      final c = family[i];
      final strong = _clearDifference(c);
      final limit = c.lag == Lag.within2
          ? falseDiscoveryRate / 5
          : falseDiscoveryRate;
      if (strong && _spread(c) && q[i] < limit) {
        patterns.add(PatternFinding(c, FindingLevel.pattern, q: q[i]));
      } else if (strong &&
          c.direction == Direction.more &&
          c.a >= 2 &&
          c.p < earlySignP) {
        early.add(PatternFinding(c, FindingLevel.earlySign, q: q[i]));
      }
    }
    patterns.sort(_strongestFirst);
    early.sort(_strongestFirst);

    return PatternReport(
      enoughData: true,
      loggedDays: logged.length,
      spanDays: span,
      tested: family.length,
      features: table.features.values.toList(),
      patterns: _distinct(patterns).take(maxPatterns).toList(),
      earlySigns: _distinct(early)
          .where(
            (e) => !patterns.any(
              (p) =>
                  p.count.exposure == e.count.exposure &&
                  p.count.outcome == e.count.outcome,
            ),
          )
          .take(maxEarlySigns)
          .toList(),
      hunches: hunchFindings,
    );
  }

  /// The lags worth comparing for [e] then [o].
  static List<Lag> _lagsFor(Feature e, Feature o) {
    // Two complaints on one day are often one problem (a migraine with
    // nausea), not a finding.
    if (e.kind == FeatureKind.complaint && o.kind == FeatureKind.complaint) {
      return const [Lag.nextDay, Lag.within2];
    }
    // The days around a period start are already a window.
    if (e.kind == FeatureKind.periodWindow) return const [Lag.sameDay];
    // Low mood and low energy are written in the same check-in.
    if ({
      e.kind,
      o.kind,
    }.containsAll({FeatureKind.moodLow, FeatureKind.energyLow})) {
      return const [Lag.nextDay, Lag.within2];
    }
    return Lag.values;
  }

  /// Counts [e] then [o] at [lag] over the days both are known.
  ///
  /// An "other day" next to an exposure day is left out when the window
  /// after it overlaps the window after that exposure: a crash two days
  /// after a busy day must not count against the day before it.
  PatternCount? count(DayTable t, Feature e, Feature o, Lag lag) {
    if (e.kind == FeatureKind.periodWindow) return _cycleCount(t, e, o);
    var a = 0, b = 0, c = 0, d = 0;
    final hits = <DateTime>[], exposures = <DateTime>[];
    final obs = <({DateTime day, bool exposed, bool outcome})>[];
    final reach = lag.last - lag.first;
    for (var i = 0; i < t.rows.length; i++) {
      final ev = t.rows[i][e.id];
      if (ev == null) continue;
      if (lag != Lag.sameDay && t.rows[i][o.id] != false) continue;
      if (!ev && reach > 0) {
        var near = false;
        for (var j = i - reach; j <= i + reach; j++) {
          if (j != i &&
              j >= 0 &&
              j < t.rows.length &&
              t.rows[j][e.id] == true) {
            near = true;
          }
        }
        if (near) continue;
      }
      final ov = _window(t, o.id, i, lag);
      if (ov == null) continue;
      obs.add((day: t.rows[i].day, exposed: ev, outcome: ov));
      if (ev) {
        exposures.add(t.rows[i].day);
        if (ov) {
          a++;
          hits.add(t.rows[i].day);
        } else {
          b++;
        }
      } else if (ov) {
        c++;
      } else {
        d++;
      }
    }
    if (a + b == 0) return null;
    return PatternCount(
      exposure: e,
      outcome: o,
      lag: lag,
      a: a,
      b: b,
      c: c,
      d: d,
      hitDays: hits,
      exposureDays: exposures,
      observations: obs,
    );
  }

  /// The days around a period start, counted per cycle: whether [o] was
  /// logged from 2 days before to 3 days after each start, against
  /// stretches of 6 days away from any start.
  PatternCount? _cycleCount(DayTable t, Feature e, Feature o) {
    const before = 2, after = 3, length = before + after + 1;
    const minKnown = 4;
    var a = 0, b = 0, c = 0, d = 0;
    final hits = <DateTime>[], cycles = <DateTime>[];
    final obs = <({DateTime day, bool exposed, bool outcome})>[];
    for (final s in t.periodStarts) {
      var known = 0, hit = false;
      for (var k = -before; k <= after; k++) {
        final v = t.rowOf(Days.add(s, k))?[o.id];
        if (v != null) known++;
        if (v == true) hit = true;
      }
      if (known < minKnown) continue;
      cycles.add(s);
      obs.add((day: s, exposed: true, outcome: hit));
      if (hit) {
        a++;
        hits.add(s);
      } else {
        b++;
      }
    }
    var i = 0;
    while (i + length <= t.rows.length) {
      final block = t.rows.sublist(i, i + length);
      if (block.any((r) => r[e.id] != false)) {
        i++;
        continue;
      }
      final known = block.where((r) => r[o.id] != null).length;
      if (known < minKnown) {
        i++;
        continue;
      }
      final hit = block.any((r) => r[o.id] == true);
      obs.add((day: block.first.day, exposed: false, outcome: hit));
      if (hit) {
        c++;
      } else {
        d++;
      }
      i += length;
    }
    if (a + b == 0) return null;
    return PatternCount(
      exposure: e,
      outcome: o,
      lag: Lag.sameDay,
      a: a,
      b: b,
      c: c,
      d: d,
      hitDays: hits,
      exposureDays: cycles,
      observations: obs,
    );
  }

  /// The outcome in the window after day [i]: true when it was logged on
  /// any day of it, false when every day of it was known without it, null
  /// when that can't be told.
  static bool? _window(DayTable t, String id, int i, Lag lag) {
    var unknown = false;
    for (var k = lag.first; k <= lag.last; k++) {
      final j = i + k;
      if (j >= t.rows.length) return null;
      final v = t.rows[j][id];
      if (v == true) return true;
      if (v == null) unknown = true;
    }
    return unknown ? null : false;
  }

  static bool _testable(PatternCount c) => c.isCycle
      ? c.exposed >= minCycles && c.others >= minCycleOthers
      : c.exposed >= minExposed &&
            c.others >= minOthers &&
            c.a + c.c >= minOutcome;

  /// [c] came clearly more often after the exposure: the counts may be
  /// added to a pattern the AI noticed ("4 of 5 times"). Never decides
  /// whether a pattern is shown.
  static bool confirms(PatternCount c) =>
      c.direction == Direction.more && c.exposed >= 2 && _clearDifference(c);

  static bool _clearDifference(PatternCount c) {
    final r1 = c.rateExposed, r0 = c.rateOthers;
    return switch (c.direction) {
      Direction.more =>
        c.a >= minHits && r1 >= minRatio * r0 && r1 - r0 >= minDifference,
      Direction.less =>
        c.c >= minHits && r0 >= minRatio * r1 && r0 - r1 >= minDifference,
    };
  }

  /// It held in enough different weeks (cycles for a period link), so one
  /// bad week can't make a pattern.
  static bool _spread(PatternCount c) {
    final days = c.direction == Direction.more ? c.hitDays : c.exposureDays;
    if (c.isCycle) {
      // Each run of days near one start counts once.
      var cycles = 0;
      DateTime? last;
      for (final d in days) {
        if (last == null || Days.between(last, d) > 7) cycles++;
        last = d;
      }
      return cycles >= minCycles;
    }
    final weeks = {for (final d in days) _week(d)};
    return weeks.length >= minWeeks && _bothHalves(c);
  }

  /// The difference shows in the earlier and the later half of the days
  /// alike, so it is not one stretch that happened to line up.
  static bool _bothHalves(PatternCount c) {
    final obs = c.observations;
    if (obs.isEmpty) return false;
    final mid = obs.length ~/ 2;
    for (final half in [obs.sublist(0, mid), obs.sublist(mid)]) {
      var a = 0, n1 = 0, cc = 0, n0 = 0;
      for (final o in half) {
        if (o.exposed) {
          n1++;
          if (o.outcome) a++;
        } else {
          n0++;
          if (o.outcome) cc++;
        }
      }
      if (n1 < 2 || n0 < 2) return false;
      final r1 = a / n1, r0 = cc / n0;
      final holds = c.direction == Direction.more ? r1 > r0 : r1 < r0;
      if (!holds) return false;
    }
    return true;
  }

  static int _week(DateTime d) =>
      Days.between(DateTime(2000, 1, 3), d) ~/ 7; // 3 Jan 2000 = a Monday

  static List<double> _benjaminiHochberg(List<double> p) {
    final m = p.length;
    final order = List.generate(m, (i) => i)
      ..sort((x, y) => p[x].compareTo(p[y]));
    final q = List<double>.filled(m, 1);
    var running = 1.0;
    for (var r = m; r >= 1; r--) {
      final i = order[r - 1];
      running = math.min(running, p[i] * m / r);
      q[i] = running;
    }
    return q;
  }

  static int _strongestFirst(PatternFinding x, PatternFinding y) {
    final byP = x.count.p.compareTo(y.count.p);
    if (byP != 0) return byP;
    final byA = y.count.a.compareTo(x.count.a);
    if (byA != 0) return byA;
    // On the same days, the app's own features ("busy days") before a word
    // that came with them ("office").
    int rank(PatternFinding f) =>
        f.count.exposure.kind == FeatureKind.thing ? 1 : 0;
    return rank(x).compareTo(rank(y));
  }

  /// Leaves out a weaker line that says the same thing the other way
  /// round or through a near twin ("a run" and "a long workout" on the
  /// same days).
  static List<PatternFinding> _distinct(List<PatternFinding> list) {
    final out = <PatternFinding>[];
    for (final f in list) {
      final twin = out.any(
        (o) =>
            o.count.outcome == f.count.outcome &&
            o.direction == f.direction &&
            _sameDays(o.count.exposureDays, f.count.exposureDays),
      );
      if (!twin) out.add(f);
    }
    return out;
  }

  static bool _sameDays(List<DateTime> a, List<DateTime> b) {
    final sa = a.toSet(), sb = b.toSet();
    final both = sa.intersection(sb).length;
    return both >= 0.8 * math.max(sa.length, sb.length);
  }

  /// The user's own hunch, counted whatever it shows: a single question
  /// asked in advance needs no correction for many comparisons, but the
  /// same days, difference and spread.
  PatternFinding? _hunch(DayTable t, Hunch h) {
    final e = t.features[h.exposure], o = t.features[h.outcome];
    if (e == null || o == null) return null;
    // Nothing to count yet still shows, so it can be seen and removed.
    final c =
        count(t, e, o, h.lag) ??
        PatternCount(
          exposure: e,
          outcome: o,
          lag: h.lag,
          a: 0,
          b: 0,
          c: 0,
          d: 0,
          hitDays: const [],
          exposureDays: const [],
        );
    final passed =
        _testable(c) &&
        _clearDifference(c) &&
        _spread(c) &&
        c.direction == Direction.more &&
        c.p < 0.05;
    return PatternFinding(
      c,
      passed ? FindingLevel.pattern : FindingLevel.earlySign,
      hunch: true,
    );
  }
}
