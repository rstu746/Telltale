import 'package:advice_log/services/days.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_severity.dart';
import 'package:advice_log/services/levels.dart';

/// How bad one complaint was on average, by the user's own ratings (0-10).
class ComplaintAverage {
  const ComplaintAverage(this.label, this.average, this.ratings);

  /// An average of one or two ratings says little.
  static const int minRatings = 3;

  final String label;
  final double average;
  final int ratings;
}

class InsightsData {
  final int periodDays;
  final int totalEntries;
  final List<MapEntry<HealthDomain, int>> domainCounts;

  /// Entries per long-term condition the user linked complaints to.
  final List<MapEntry<String, int>> conditionCounts;
  final List<MapEntry<String, int>> topTags;

  /// The days each of [topTags] came up on, in the same order: shown with
  /// the entries as "5 days, 6 entries", the way All symptoms, the
  /// appointment list and the report count them ([ComplaintCounts.spans]).
  final List<int> topTagDays;

  /// The average of the user's own ratings, 0-10.
  final List<ComplaintAverage> severities;

  /// Entries with a severity: with one or two there is no average.
  final int ratedEntries;
  final List<CheckIn> checkIns;
  final double? averageMood;
  final double? averageEnergy;
  final int streakDays;

  /// Entries per day for the period, oldest first.
  final List<int> entriesPerDay;

  const InsightsData({
    required this.periodDays,
    required this.totalEntries,
    required this.domainCounts,
    this.conditionCounts = const [],
    required this.topTags,
    this.topTagDays = const [],
    this.severities = const [],
    this.ratedEntries = 0,
    required this.checkIns,
    required this.averageMood,
    required this.averageEnergy,
    required this.streakDays,
    required this.entriesPerDay,
  });

  bool get isEmpty => totalEntries == 0 && checkIns.isEmpty;
}

class InsightsCalculator {
  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// The entries every screen counts: journal entries, not questions about
  /// the app; with [days], only those of the last [days] calendar days up
  /// to today (Today's "this week" is Insights' 7-day period).
  static List<Chat> journalEntries(
    Iterable<Chat> chats, {
    int? days,
    DateTime? now,
  }) {
    final start = days == null
        ? null
        : Days.add(_day(now ?? DateTime.now()), -(days - 1));
    return [
      for (final c in chats)
        if (ComplaintCounts.isJournalEntry(c) &&
            (start == null || !_day(c.createdAt).isBefore(start)))
          c,
    ];
  }

  static InsightsData calculate({
    required List<Chat> chats,
    required List<CheckIn> checkIns,
    required int periodDays,
    DateTime? now,
    String Function(Chat)? textOf,
    String Function(String key)? translate,
    bool Function(Chat)? alarmed,
  }) {
    final today = _day(now ?? DateTime.now());
    final start = today.subtract(Duration(days: periodDays - 1));

    bool inPeriod(DateTime d) => !_day(d).isBefore(start);

    // A question about the app is not a note ("7 notes" counted it).
    final entries = journalEntries(chats, days: periodDays, now: today);
    final periodCheckIns = checkIns.where((c) => inPeriod(c.timestamp)).toList()
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));

    // The user's own ratings, per complaint, on their 0-10 scale: a 6 for a
    // headache and a 2 for a knee have no average together.
    final perEntry = [
      for (final chat in entries)
        ComplaintSeverity.of(
          chat,
          textOf?.call(chat) ?? '',
          label: (t) => t.tag.isEmpty ? t.domain.id : t.tag,
          alarmed: alarmed?.call(chat) ?? false,
          givenOnly: true,
        ),
    ];
    final ratings = <String, List<int>>{};
    for (final e in perEntry.expand((m) => m.entries)) {
      (ratings[e.key] ??= []).add(e.value);
    }
    final ratedEntries = perEntry.where((m) => m.isNotEmpty).length;
    // Counted the same way as "What may help" and the doctor report: once
    // per episode, pain per body part, context (food, coffee) left out.
    final domainCounts = ComplaintCounts.perDomain(entries, textOf: textOf);
    final complaints = ComplaintCounts.of(
      entries,
      label: (t) => t.tag.isEmpty ? t.domain.id : t.tag,
      textOf: textOf,
      translate: translate,
      alarmed: alarmed,
    );
    final spans = ComplaintCounts.spans(
      entries,
      label: (t) => t.tag.isEmpty ? t.domain.id : t.tag,
      textOf: textOf,
      alarmed: alarmed,
    );
    final perDay = List<int>.filled(periodDays, 0);
    for (final chat in entries) {
      final index = Days.between(start, chat.createdAt);
      if (index >= 0 && index < periodDays) perDay[index]++;
    }

    double? avg(Iterable<int> values) =>
        values.isEmpty ? null : values.reduce((a, b) => a + b) / values.length;

    return InsightsData(
      periodDays: periodDays,
      totalEntries: entries.length,
      domainCounts: domainCounts,
      conditionCounts: ComplaintCounts.perCondition(entries),
      topTags: [for (final c in complaints.take(5)) MapEntry(c.label, c.count)],
      topTagDays: [
        for (final c in complaints.take(5)) spans[c.key]?.days ?? c.count,
      ],
      severities: [
        for (final c in complaints)
          if (ratings[c.key] case final r?
              when r.length >= ComplaintAverage.minRatings)
            ComplaintAverage(c.label, avg(r)!, r.length),
      ]..sort((a, b) => b.ratings.compareTo(a.ratings)),
      ratedEntries: ratedEntries,
      checkIns: periodCheckIns,
      averageMood: Levels.average(periodCheckIns.map((c) => c.mood)),
      averageEnergy: Levels.average(periodCheckIns.map((c) => c.energy)),
      streakDays: streak(chats: chats, checkIns: checkIns, now: today),
      entriesPerDay: perDay,
    );
  }

  /// Consecutive days (ending today, or yesterday if nothing logged yet
  /// today) with at least one entry or check-in.
  static int streak({
    required List<Chat> chats,
    required List<CheckIn> checkIns,
    DateTime? now,
  }) => Days.currentRun([
    for (final c in chats) c.createdAt,
    for (final c in checkIns) c.timestamp,
  ], now: now ?? DateTime.now());
}
