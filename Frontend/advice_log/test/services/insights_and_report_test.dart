import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/insights_calculator.dart';
import 'package:advice_log/services/levels.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

String _t(String key, {Map<String, String>? args}) => args == null
    ? key
    : '$key(${args.entries.map((e) => '${e.key}=${e.value}').join(',')})';

void main() {
  setUpAll(() => initializeDateFormatting('en'));

  final now = DateTime(2026, 11, 23, 12);
  Chat chat(String id, int daysAgo, String domain, String tag, int? severity) =>
      Chat(
        id: id,
        title: 'Entry $id',
        createdAt: now.subtract(Duration(days: daysAgo)),
        domainId: domain,
        tag: tag,
        // Written on the old five-point scale; stored doubled, as the
        // one-time migration to 0-10 stores them.
        severity: severity == null ? null : severity * 2,
        // Tapped on the receipt: a rating the user gave.
        ratings: {
          if (severity != null)
            ComplaintCounts.keyOf(Topic(HealthDomain.fromId(domain), tag)):
                severity * 2,
        },
      );
  CheckIn checkIn(int daysAgo, int mood, int energy) {
    final t = now.subtract(Duration(days: daysAgo));
    return CheckIn(
      day: CheckIn.dayKey(t),
      // The five faces, stored as levels 0-10.
      mood: Levels.fromFiveStep(mood),
      energy: Levels.fromFiveStep(energy),
      timestamp: t,
    );
  }

  final chats = [
    chat('a', 0, 'pain', 'Back pain', 4),
    chat('b', 1, 'pain', 'Back pain', 2),
    chat('c', 2, 'sleep', 'Insomnia', null),
    chat('d', 40, 'mental', 'Stress', 3),
  ];
  final checkIns = [checkIn(0, 4, 3), checkIn(3, 2, 1)];

  test('insights for the last 7 days', () {
    final data = InsightsCalculator.calculate(
      chats: chats,
      checkIns: checkIns,
      periodDays: 7,
      now: now,
    );
    expect(data.totalEntries, 3);
    // Logs per category: two back pain entries.
    expect(
      {for (final e in data.domainCounts) e.key: e.value},
      {HealthDomain.pain: 2, HealthDomain.sleep: 1},
    );
    expect(data.topTags.first.key, 'Back pain');
    // Two ratings: too few for an average.
    expect(data.severities, isEmpty);
    expect(data.averageMood, 6);
    expect(data.entriesPerDay.length, 7);
    expect(data.entriesPerDay.last, 1);
    expect(data.streakDays, 4); // today, -1, -2 (entries), -3 (check-in)
  });

  test('severity is averaged per complaint, never together', () {
    Chat rated(String id, int ago, String domain, String tag, int n) =>
        chat(id, ago, domain, tag, null).copyWith(
          ratings: {
            ComplaintCounts.keyOf(Topic(HealthDomain.fromId(domain), tag)): n,
          },
        );
    final data = InsightsCalculator.calculate(
      chats: [
        rated('a', 0, 'headache', 'Headache', 8),
        rated('b', 1, 'headache', 'Headache', 6),
        rated('c', 2, 'headache', 'Headache', 7),
        rated('d', 3, 'pain', 'Knee pain', 1),
        rated('e', 4, 'pain', 'Knee pain', 2),
      ],
      checkIns: const [],
      periodDays: 7,
      now: now,
    );
    final only = data.severities.single;
    expect((only.label, only.average, only.ratings), ('Headache', 7.0, 3));
    expect(data.ratedEntries, 5);
  });

  test('streak counts from yesterday when nothing logged today', () {
    expect(
      InsightsCalculator.streak(
        chats: [
          chat('x', 1, 'pain', 'x', null),
          chat('y', 2, 'pain', 'y', null),
        ],
        checkIns: const [],
        now: now,
      ),
      2,
    );
  });

  test('report includes overview and filters by domain and period', () {
    final builder = ReportBuilder(translate: _t, locale: 'en');
    final options = ReportOptions(
      from: now.subtract(const Duration(days: 6)),
      to: now,
      domains: {HealthDomain.pain},
    );
    final text = builder.build(
      chats: chats,
      checkIns: checkIns,
      options: options,
      fallbackSummaries: {'a': 'Lower back hurts when bending.'},
      name: 'Sam',
      generatedAt: now,
    );

    expect(text, contains('report.doc_name: Sam'));
    // Back pain on two days, worst 8/10 on the patient's own scale; the
    // sleep entry is outside the chosen category.
    expect(text, matches(RegExp(r'\nBack pain +2 +\d+ +8/10')));
    expect(text, isNot(contains('Insomnia')));
    expect(text, isNot(contains('Stress')));
    // The entries themselves are quoted only when the patient opts in.
    expect(text, isNot(contains('Lower back hurts when bending.')));
    expect(text, contains('report.doc_checkins(count=2,mood=6.0,energy=4.0)'));
  });

  test('the report for the GP has no pattern lines', () {
    final text = ReportBuilder(translate: _t, locale: 'en').build(
      chats: chats,
      checkIns: checkIns,
      options: ReportOptions(
        from: now.subtract(const Duration(days: 6)),
        to: now,
      ),
      generatedAt: now,
    );
    expect(text, isNot(contains('PATTERNS.REPORT')));
    expect(text, isNot(contains('patterns.report_note')));
    expect(text, isNot(contains('HELPS.REPORT')));
  });

  test('report adds device averages for the period only', () {
    final builder = ReportBuilder(translate: _t, locale: 'en');
    final metrics = [
      DailyMetrics(day: '2026-11-01', steps: 20000), // outside the period
      DailyMetrics(
        day: '2026-11-21',
        steps: 6000,
        sleepMinutes: 420,
        restingHeartRate: 58,
        systolic: 128,
        diastolic: 82,
        weightKg: 80.2,
        workouts: const ['RUNNING:30'],
      ),
      DailyMetrics(
        day: '2026-11-22',
        steps: 8000,
        sleepMinutes: 380,
        restingHeartRate: 62,
        weightKg: 79.8,
      ),
    ];
    final options = ReportOptions(
      from: now.subtract(const Duration(days: 6)),
      to: now,
    );
    String build(ReportOptions o) => builder.build(
      chats: chats,
      checkIns: checkIns,
      options: o,
      fallbackSummaries: const {},
      metrics: metrics,
      deviceSource: 'Apple Health',
      generatedAt: now,
    );

    final text = build(options);
    expect(text, contains('REPORT.DOC_DEVICE_HEADER(SOURCE=APPLE HEALTH)'));
    expect(
      text,
      contains(
        'report.doc_device_steps: 7,000 (report.doc_device_days.other(count=2))',
      ),
    );
    expect(
      text,
      contains('report.doc_device_sleep: health.hours_minutes(h=6,m=40)'),
    );
    expect(text, contains('report.doc_device_rhr: 60 bpm'));
    expect(text, contains('report.doc_device_bp: 128/82 mmHg'));
    expect(text, contains('report.doc_device_weight: 80.2 kg'));
    expect(text, contains('→ 79.8 kg'));
    expect(text, contains('report.doc_device_workouts(count=1)'));

    final without = build(options.copyWith(includeDeviceData: false));
    expect(without, isNot(contains('DEVICE_HEADER')));
  });
}
