import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/services/tracker_stats.dart';
import 'package:flutter_test/flutter_test.dart';

String _t(String key, {Map<String, String>? args}) => args == null
    ? key
    : '$key(${args.entries.map((e) => '${e.key}=${e.value}').join(',')})';

/// What a tracker shows over a period, and complaints on days with and
/// without it. Counts only.
void main() {
  final today = DateTime(2026, 12, 5, 20);
  final from = DateTime(2026, 11, 6);

  Tracker tracker(TrackerKind kind, {DateTime? added, String unit = ''}) =>
      Tracker(
        id: 't',
        name: switch (kind) {
          TrackerKind.yesNo => 'Migraine day',
          TrackerKind.count => 'Coffee',
          TrackerKind.score => 'Mood',
          TrackerKind.number => 'Weight',
        },
        kind: kind,
        unit: unit,
        added: added ?? DateTime(2026, 10, 1),
      );

  TrackerValue v(int day, double value, {int month = 11}) => TrackerValue(
    trackerId: 't',
    day: CheckIn.dayKey(DateTime(2026, month, day)),
    value: value,
  );

  test('yes/no: yes on 6 of the 30 days of the period', () {
    final s = TrackerSummary.of(
      tracker(TrackerKind.yesNo),
      [
        for (final d in [7, 9, 12, 20, 21, 30]) v(d, 1),
      ],
      from: from,
      to: today,
      today: today,
    )!;
    expect(s.spanDays, 30);
    expect(s.activeDays, 6);
    expect(s.describe(_t), 'trackers.sum_yes_no(yes=6,days=30)');
  });

  test('a tracker made during the period counts from that day', () {
    final s = TrackerSummary.of(
      tracker(TrackerKind.yesNo, added: DateTime(2026, 11, 26, 15)),
      [v(27, 1), v(5, 1)],
      from: from,
      to: today,
      today: today,
    )!;
    expect(s.start, DateTime(2026, 11, 26));
    expect(s.spanDays, 10);
    expect(s.activeDays, 1);
    // Made after the period: nothing to say.
    expect(
      TrackerSummary.of(
        tracker(TrackerKind.yesNo, added: DateTime(2026, 12, 6)),
        const [],
        from: from,
        to: today,
        today: today,
      ),
      isNull,
    );
  });

  test('count: days with any, and the total', () {
    final s = TrackerSummary.of(
      tracker(TrackerKind.count),
      [v(10, 2), v(11, 1), v(12, 3)],
      from: from,
      to: today,
      today: today,
    )!;
    expect(s.activeDays, 3);
    expect(s.total, 6);
    expect(s.describe(_t), 'trackers.sum_count(days=3,span=30,total=6)');
  });

  test('score: the average, lowest and highest, in the locale', () {
    final s = TrackerSummary.of(
      tracker(TrackerKind.score),
      [v(10, 5), v(11, 6), v(12, 7), v(13, 5)],
      from: from,
      to: today,
      today: today,
    )!;
    expect(s.loggedDays, 4);
    expect(s.average, closeTo(5.75, 0.001));
    expect(
      s.describe(_t, locale: 'en'),
      'trackers.sum_score(average=5.8,days=4,low=5,high=7)',
    );
    expect(s.describe(_t, locale: 'nl'), contains('average=5,8'));
  });

  test('number: with its unit; nothing noted says so', () {
    final t = tracker(TrackerKind.number, unit: 'kg');
    final s = TrackerSummary.of(
      t,
      [v(10, 71.4), v(20, 70.6)],
      from: from,
      to: today,
      today: today,
    )!;
    expect(s.describe(_t), contains('unit=kg'));
    expect(s.describe(_t), contains('average=71'));
    final none = TrackerSummary.of(
      t,
      const [],
      from: from,
      to: today,
      today: today,
    )!;
    expect(none.isEmpty, isTrue);
    expect(none.describe(_t), 'trackers.sum_none');
  });

  group('next to complaints', () {
    Chat entry(String id, int day, String domain, String tag) => Chat(
      id: id,
      title: tag,
      createdAt: DateTime(2026, 11, day, 10),
      domainId: domain,
      tag: tag,
    );

    // Coffee on days 10–19; headaches on 10, 12, 14, 15 and 25, 28.
    final coffee = TrackerSummary.of(
      tracker(TrackerKind.count),
      [for (var d = 10; d < 20; d++) v(d, 2)],
      from: from,
      to: today,
      today: today,
    )!;
    final entries = [
      for (final d in [10, 12, 14, 15, 25, 28])
        entry('h$d', d, 'headache', 'Headache'),
      entry('b1', 11, 'pain', 'Back pain'),
      entry('b2', 22, 'pain', 'Back pain'),
    ];

    test('the days each complaint came up on', () {
      final days = TrackerStats.complaintDays(entries, translate: _t);
      expect(days.first.key, 'headache');
      expect(days.first.days, hasLength(6));
      expect(days.last.days, hasLength(2));
    });

    test('days with and without, only with enough days of each', () {
      final complaints = TrackerStats.complaintDays(entries, translate: _t);
      final lines = TrackerStats.compare(coffee, complaints);
      // Back pain came up on 2 days: too few to compare.
      final c = lines.single;
      expect(c.withHits, 4);
      expect(c.withDays, 10);
      expect(c.withoutHits, 2);
      expect(c.withoutDays, 20);
      expect(c.describe(_t, 'Coffee'), contains('a=4,n=10,b=2,m=20'));
    });

    test('scores are not compared, nor a tracker named like the complaint', () {
      final complaints = TrackerStats.complaintDays(entries, translate: _t);
      final mood = TrackerSummary.of(
        tracker(TrackerKind.score),
        [for (var d = 10; d < 20; d++) v(d, 5)],
        from: from,
        to: today,
        today: today,
      )!;
      expect(TrackerStats.compare(mood, complaints), isEmpty);
      final headacheDays = TrackerSummary.of(
        Tracker(
          id: 't',
          name: 'Headache day',
          kind: TrackerKind.yesNo,
          added: DateTime(2026, 10, 1),
        ),
        [for (var d = 10; d < 20; d++) v(d, 1)],
        from: from,
        to: today,
        today: today,
      )!;
      expect(TrackerStats.compare(headacheDays, complaints), isEmpty);
    });

    test('urgent-help entries are not one of the usual days', () {
      final days = TrackerStats.complaintDays(
        entries,
        translate: _t,
        alarmed: (c) => c.id == 'h10' || c.id == 'h12',
      );
      expect(days.first.days, hasLength(4));
    });
  });
}
