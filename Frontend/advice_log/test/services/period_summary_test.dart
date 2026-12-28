import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/message.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/health/health_patterns.dart';
import 'package:advice_log/services/period_summary.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

String Function(String, {Map<String, String>? args}) english() {
  final data = jsonDecode(
    File('assets/translations/en.json').readAsStringSync(),
  );
  return (key, {args}) {
    Object? node = data;
    for (final part in key.split('.')) {
      node = (node as Map)[part];
    }
    var text = node as String;
    args?.forEach((k, v) => text = text.replaceAll('{$k}', v));
    return text;
  };
}

void main() {
  setUpAll(() => initializeDateFormatting('en'));
  final t = english();
  final summary = PeriodSummary(translate: t, locale: 'en');

  Chat entry(String id, int day, String domain, String tag, int? severity) =>
      Chat(
        id: id,
        title: 'Entry $id',
        createdAt: DateTime(2026, 11, day, 9),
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

  final entries = [
    entry('a', 2, 'headache', 'Headache', 3),
    entry('b', 4, 'headache', 'Headache', 4),
    entry('c', 6, 'sleep', 'Poor sleep', 2),
    entry('d', 9, 'headache', 'Headache', 2),
    entry('e', 12, 'respiratory', 'Common cold', 3),
    entry('f', 25, 'headache', 'Headache', 2),
  ];
  final facts = PeriodFacts(
    from: DateTime(2026, 11, 1),
    to: DateTime(2026, 11, 30),
    entries: entries,
    texts: {'b': 'Throbbing headache after a short night, 4/5.'},
    followUps: {
      'a': FollowUpOutcome.better,
      'b': FollowUpOutcome.better,
      'e': FollowUpOutcome.same,
    },
    checkIns: [
      CheckIn(
        day: '2026-11-02',
        mood: 4,
        energy: 4,
        timestamp: DateTime(2026, 11, 2),
      ),
      CheckIn(
        day: '2026-11-03',
        mood: 8,
        energy: 6,
        timestamp: DateTime(2026, 11, 3),
      ),
    ],
    patterns: const [
      HealthPattern(
        domain: HealthDomain.headache,
        metric: PatternMetric.sleep,
        entryAverage: 365,
        otherAverage: 440,
        entryDays: 4,
      ),
    ],
  );

  test('the app writes a factual summary of the whole period', () {
    expect(
      summary.local(facts),
      '6 entries were logged between 2 Nov and 25 Nov. '
      'Most often: Headache (4 days, 4 entries), Common cold (1 day, 1 entry), '
      'Poor sleep (1 day, 1 entry). '
      // Days, entries and dates as the appointment list gives them.
      'On more than one day: Headache 2 Nov to 25 Nov (on 4 days, 4 entries). '
      // Four separate headache days, not one long headache: back three
      // times after the first.
      'Came back: Headache (3 times). '
      // Per complaint, on the 0-10 scale ("4/5" written counts as 8/10).
      'Headache was rated 5.5/10 on average (4 ratings), highest 8/10 on '
      '4 Nov. '
      'Entries became less frequent in the second half of the period. '
      'How it was the next day: 2 better, 1 about the same, 0 worse. '
      'Over 2 daily check-ins, mood averaged 6.0/10 and energy 5.0/10 '
      '(10 is best). '
      'On days with headache entries, sleep averaged 6 h 05 min, against '
      '7 h 20 min on other days.',
    );
    expect(
      summary.local(
        PeriodFacts(from: facts.from, to: facts.to, entries: const []),
      ),
      'No entries in this period.',
    );
  });

  test('no average over different complaints', () {
    final text = summary.local(
      PeriodFacts(
        from: facts.from,
        to: facts.to,
        entries: [
          entry('a', 2, 'headache', 'Headache', 3),
          entry('b', 4, 'sleep', 'Poor sleep', 2),
          entry('c', 6, 'respiratory', 'Common cold', 4),
        ],
      ),
    );
    expect(text, isNot(contains('average')));
    expect(
      text,
      contains(
        'A severity was given for 3 of 3 entries; the highest was 8/10 on '
        '6 Nov (Common cold).',
      ),
    );
  });

  test('related labels are counted together', () {
    final text = summary.local(
      PeriodFacts(
        from: facts.from,
        to: facts.to,
        entries: [
          entry('a', 2, 'headache', 'Headache', 3),
          entry('b', 4, 'headache', 'Migraine', 4),
          entry('c', 9, 'headache', 'Headache', 2),
          entry('d', 12, 'injury', 'Sprained ankle', 3),
        ],
      ),
    );
    expect(
      text,
      contains(
        'Most often: Headache (3 days, 3 entries), Sprained ankle (1 day, 1 entry).',
      ),
    );
  });

  test('"came back" uses the same name as "most often"', () {
    final text = summary.local(
      PeriodFacts(
        from: facts.from,
        to: facts.to,
        entries: [
          entry('a', 2, 'sleep', 'Slept badly', 3),
          entry('b', 9, 'sleep', 'Sleep problems', 3),
        ],
      ),
    );
    expect(text, contains('Most often: Poor sleep (2 days, 2 entries).'));
    expect(text, contains('Came back: Poor sleep'));
    expect(text, isNot(contains('Slept badly')));
  });

  test('the headache sent to urgent care is counted apart', () {
    final text = summary.local(
      PeriodFacts(
        from: facts.from,
        to: facts.to,
        entries: [
          entry('a', 2, 'headache', 'Headache', 3),
          entry('b', 4, 'headache', 'Headache', 5),
        ],
        alarmIds: {'b'},
      ),
    );
    expect(text, contains('Headache (1 day, 1 entry)'));
    expect(
      text,
      contains('Headache (urgent-help message shown) (1 day, 1 entry)'),
    );
  });

  test('the model gets one compact line per entry', () {
    final digest = summary.digest(facts);
    expect(
      digest,
      contains(
        'Period: 2026-11-01 to 2026-11-30 (30 days). 6 journal entries.',
      ),
    );
    expect(
      digest,
      contains(
        'Entries per complaint: Headache 4, Common cold 1, Poor sleep 1.',
      ),
    );
    expect(
      digest,
      contains(
        '- 2026-11-04: Headache, severity 8/10: Throbbing headache after a '
        'short night, 4/5. [next day: better]',
      ),
    );
    expect(
      digest,
      contains(
        'Daily check-ins: 2, average mood 6.0/10, energy 5.0/10 (10 is best).',
      ),
    );
    expect(
      digest,
      contains(
        'Pattern: on days with headache entries, 6 h 05 min of sleep on average, against 7 h 20 min of sleep on other days.',
      ),
    );
  });

  test('follow-up notes are read from the entry', () {
    Message m(String text) => Message(
      chatId: 'x',
      content: text,
      timestamp: DateTime(2026),
      isByUser: true,
    );
    expect(
      PeriodFacts.outcomeOf([
        m('Headache'),
        m('Update: feeling better today.'),
      ]),
      FollowUpOutcome.better,
    );
    expect(
      PeriodFacts.outcomeOf([m('Update: vandaag slechter.')]),
      FollowUpOutcome.worse,
    );
    expect(
      PeriodFacts.outcomeOf([m('Update: about the same today.')]),
      FollowUpOutcome.same,
    );
    expect(PeriodFacts.outcomeOf([m('Feeling better')]), isNull);
  });

  test('a typed update with "not better" is not counted as better', () {
    Message m(String text) => Message(
      chatId: 'x',
      content: text,
      timestamp: DateTime(2026),
      isByUser: true,
    );
    String note(String words) => '${PeriodFacts.noteMarker}Update: $words';
    FollowUpOutcome? of(String words) =>
        PeriodFacts.outcomeOf([m('Knee pain'), m(note(words))]);
    expect(of('not better, actually worse'), FollowUpOutcome.worse);
    expect(of('no better today'), FollowUpOutcome.same);
    expect(of("isn't any better"), FollowUpOutcome.same);
    expect(of('niet beter'), FollowUpOutcome.same);
    expect(of('geen verbetering, eerder erger'), FollowUpOutcome.worse);
    expect(of('not worse, a bit better'), FollowUpOutcome.better);
    expect(of('a lot better'), FollowUpOutcome.better);
    // The marked copy is a note even as the only message.
    expect(PeriodFacts.outcomeOf([m(note('worse'))]), FollowUpOutcome.worse);
  });

  test('an entry the user starts with "Update:" keeps its words', () {
    Message m(String text, {bool user = true}) => Message(
      chatId: 'x',
      content: text,
      timestamp: DateTime(2026),
      isByUser: user,
    );
    final own = PeriodFacts.ownMessages([
      m('Update: my knee is swollen again'),
      m('Sorry to hear that.', user: false),
      m('${PeriodFacts.noteMarker}Update: better'),
      m('Update: feeling better today.'),
    ]);
    expect(own.map((x) => x.content), ['Update: my knee is swollen again']);
    expect(
      PeriodFacts.outcomeOf([m('Update: my knee is swollen again')]),
      isNull,
    );
  });

  test('the summary is on page 1, marked as drafted and reviewed', () {
    final text = ReportBuilder(translate: t, locale: 'en').build(
      chats: entries,
      checkIns: const [],
      options: ReportOptions(from: facts.from, to: facts.to),
      fallbackSummaries: const {},
      summary: 'They logged mostly headaches.',
      summaryByAi: true,
      generatedAt: DateTime(2026, 11, 30),
    );
    final summaryAt = text.indexOf('SUMMARY\nThey logged mostly headaches.');
    expect(summaryAt, greaterThan(0));
    expect(
      text,
      contains(
        '(Drafted on the phone from the numbers above and reviewed by the '
        'patient.)',
      ),
    );
    expect(summaryAt, lessThan(text.indexOf('TIMELINE BY WEEK')));
  });
}
