import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_names.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:advice_log/services/translator.dart';
import 'package:intl/intl.dart';

/// One tracker over a period: how often, how much, and a value per day for
/// the chart. Counts only; nothing is read into them.
class TrackerSummary {
  const TrackerSummary({
    required this.tracker,
    required this.start,
    required this.perDay,
  });

  final Tracker tracker;

  /// The first day counted: the period's start, or the day the tracker was
  /// made if that is later.
  final DateTime start;

  /// One slot per day from [start] to the period's end, oldest first; null
  /// when nothing was noted.
  final List<double?> perDay;

  /// The days the tracker was kept in the period.
  int get spanDays => perDay.length;

  /// Days with a value.
  int get loggedDays => perDay.nonNulls.length;

  /// Days with a yes, or a count above 0.
  int get activeDays => perDay.where((v) => v != null && v > 0).length;

  /// For a count: everything added up.
  double get total => perDay.nonNulls.fold(0, (a, b) => a + b);

  /// For a score or number: the mean of the days with a value.
  double? get average => loggedDays == 0
      ? null
      : perDay.nonNulls.fold(0.0, (a, b) => a + b) / loggedDays;

  double? get lowest =>
      loggedDays == 0 ? null : perDay.nonNulls.reduce((a, b) => a < b ? a : b);

  double? get highest =>
      loggedDays == 0 ? null : perDay.nonNulls.reduce((a, b) => a > b ? a : b);

  bool get isEmpty => loggedDays == 0;

  /// Whether [day] counts as a day "with" the tracker (yes, or a count).
  bool activeOn(DateTime day) {
    final i = Days.between(start, day);
    if (i < 0 || i >= perDay.length) return false;
    final v = perDay[i];
    return v != null && v > 0;
  }

  /// [tracker] from [from] to [to] (inclusive days, never past [today]).
  static TrackerSummary? of(
    Tracker tracker,
    Iterable<TrackerValue> values, {
    required DateTime from,
    required DateTime to,
    required DateTime today,
  }) {
    final added = Days.start(tracker.added);
    var start = Days.start(from);
    if (added.isAfter(start)) start = added;
    final end = Days.start(to.isAfter(today) ? today : to);
    if (start.isAfter(end)) return null;
    final byDay = {
      for (final v in values)
        if (v.trackerId == tracker.id) v.day: v.value,
    };
    final n = Days.between(start, end) + 1;
    return TrackerSummary(
      tracker: tracker,
      start: start,
      perDay: [
        for (var i = 0; i < n; i++) byDay[CheckIn.dayKey(Days.add(start, i))],
      ],
    );
  }

  /// A number the way the app writes it: "6", "5.8" ("5,8" in Dutch).
  static String number(double v, String? locale) =>
      NumberFormat('#,##0.#', locale).format(v);

  /// What the period shows, in one phrase: "yes on 6 of 30 days",
  /// "on 9 of 30 days, 14 in total", "average 5.8/10 on 20 days (lowest 2,
  /// highest 9)".
  String describe(Translate t, {String? locale}) {
    String n(double v) => number(v, locale);
    if (isEmpty && tracker.kind != TrackerKind.yesNo) {
      return t('trackers.sum_none');
    }
    // "on 1 day", not "on 1 days".
    String one(int days) => days == 1 ? '_one' : '';
    return switch (tracker.kind) {
      TrackerKind.yesNo => t(
        'trackers.sum_yes_no${one(spanDays)}',
        args: {'yes': '$activeDays', 'days': '$spanDays'},
      ),
      TrackerKind.count => t(
        'trackers.sum_count${one(spanDays)}',
        args: {'days': '$activeDays', 'span': '$spanDays', 'total': n(total)},
      ),
      TrackerKind.score => t(
        'trackers.sum_score${one(loggedDays)}',
        args: {
          'average': n(average!),
          'days': '$loggedDays',
          'low': n(lowest!),
          'high': n(highest!),
        },
      ),
      TrackerKind.number => t(
        'trackers.sum_number${one(loggedDays)}',
        args: {
          'average': n(average!),
          'unit': tracker.unit,
          'days': '$loggedDays',
          'low': n(lowest!),
          'high': n(highest!),
        },
      ).replaceAll('  ', ' ').trim(),
    };
  }
}

/// A complaint and the days it came up on.
class ComplaintDays {
  const ComplaintDays(this.key, this.name, this.days);

  final String key;
  final String name;
  final Set<DateTime> days;
}

/// How often a complaint came up on days with a tracker and days without:
/// "Headache: on 4 of 6 days with coffee, on 3 of 24 days without".
class TrackerComparison {
  const TrackerComparison({
    required this.complaint,
    required this.withHits,
    required this.withDays,
    required this.withoutHits,
    required this.withoutDays,
  });

  final String complaint;
  final int withHits;
  final int withDays;
  final int withoutHits;
  final int withoutDays;

  String describe(Translate t, String tracker) => t(
    'trackers.compare',
    args: {
      'complaint': complaint,
      'tracker': tracker,
      'a': '$withHits',
      'n': '$withDays',
      'b': '$withoutHits',
      'm': '$withoutDays',
    },
  );
}

/// Trackers next to the complaints in the journal. Descriptive only: what
/// happened on which days, never why.
class TrackerStats {
  TrackerStats._();

  /// Days with and without a tracker needed before they are compared.
  static const int minDays = 3;

  /// Complaints compared per tracker at most.
  static const int maxComplaints = 3;

  /// The days each complaint came up on in [entries], most days first.
  /// Counted like the rest of the app ([ComplaintCounts]); urgent-help
  /// entries are left out (they are not one of the usual days).
  static List<ComplaintDays> complaintDays(
    Iterable<Chat> entries, {
    required Translate translate,
    String Function(Chat)? textOf,
    bool Function(Chat)? alarmed,
  }) {
    String label(Topic t) => ComplaintNames.of(t, (k) => translate(k));
    final kept = [
      for (final c in entries)
        if (!(alarmed?.call(c) ?? false)) c,
    ];
    final names = {
      for (final c in ComplaintCounts.of(
        kept,
        label: label,
        textOf: textOf,
        translate: (k) => translate(k),
      ))
        if (c.domain != HealthDomain.fitness) c.key: c.label,
    };
    final days = <String, Set<DateTime>>{};
    for (final c in kept) {
      for (final k in ComplaintCounts.entryKeys(
        c,
        label: label,
        text: textOf?.call(c),
      )) {
        if (!names.containsKey(k.key)) continue;
        (days[k.key] ??= {}).add(Days.start(c.createdAt));
      }
    }
    return [
      for (final e in days.entries)
        ComplaintDays(e.key, names[e.key]!, e.value),
    ]..sort((a, b) => b.days.length.compareTo(a.days.length));
  }

  /// For a yes/no or count tracker: each complaint on days with it and on
  /// the other days it was kept. Only when there are at least [minDays] of
  /// each, and of the complaint; a complaint the tracker itself names
  /// ("Migraine day" and migraine) is skipped.
  static List<TrackerComparison> compare(
    TrackerSummary summary,
    List<ComplaintDays> complaints,
  ) {
    final kind = summary.tracker.kind;
    if (kind != TrackerKind.yesNo && kind != TrackerKind.count) {
      return const [];
    }
    final withDays = summary.activeDays;
    final withoutDays = summary.spanDays - withDays;
    if (withDays < minDays || withoutDays < minDays) return const [];
    final own = TextUtils.normalize(summary.tracker.name).split(' ').toSet();
    final out = <TrackerComparison>[];
    for (final c in complaints) {
      final inSpan = [
        for (var i = 0; i < summary.spanDays; i++)
          if (c.days.contains(Days.add(summary.start, i)))
            Days.add(summary.start, i),
      ];
      if (inSpan.length < minDays) continue;
      final words = TextUtils.normalize(c.name).split(' ');
      if (words.any((w) => w.length > 3 && own.contains(w))) continue;
      final hits = inSpan.where(summary.activeOn).length;
      out.add(
        TrackerComparison(
          complaint: c.name,
          withHits: hits,
          withDays: withDays,
          withoutHits: inSpan.length - hits,
          withoutDays: withoutDays,
        ),
      );
      if (out.length == maxComplaints) break;
    }
    return out;
  }
}
