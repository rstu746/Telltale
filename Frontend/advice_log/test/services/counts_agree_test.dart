import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/services/appointment_prep.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_names.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/insights_calculator.dart';
import 'package:advice_log/services/period_summary.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:advice_log/services/report_pdf.dart';
import 'package:advice_log/services/symptom_log.dart';
import 'package:advice_log/services/translator.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

Translate _strings(String lang) {
  final data = jsonDecode(
    File('assets/translations/$lang.json').readAsStringSync(),
  );
  return (key, {args}) {
    Object? node = data;
    for (final part in key.split('.')) {
      if (node is! Map || !node.containsKey(part)) return key;
      node = node[part];
    }
    var text = node is Map ? node['other'] as String : node as String;
    args?.forEach((k, v) => text = text.replaceAll('{$k}', v));
    return text;
  };
}

/// One count layer: for a scripted journal, Today, the Journal, Insights,
/// All symptoms, the appointment list and the report (text and PDF) give
/// the same numbers, each with its unit, and one "longest run".
void main() {
  setUpAll(() async {
    await initializeDateFormatting('en');
    await initializeDateFormatting('nl');
  });
  tearDown(ComplaintNames.forget);
  final now = DateTime(2026, 12, 4, 12);
  final from = DateTime(2026, 11, 21);

  Chat e(String id, DateTime at, String domain, String tag) =>
      Chat(id: id, title: tag, createdAt: at, domainId: domain, tag: tag);

  // Back pain on 28, 29 (twice), 30 Nov, 2 and 3 Dec: 5 days, 6 entries,
  // 3 days in a row at most. Headache on 30 Nov and 3 Dec. A question
  // about the app, which no screen counts as an entry.
  for (final (lang, back, head, app, words) in [
    (
      'en',
      'Back pain',
      'Headache',
      'App question',
      [
        'lower back sore after lifting, 5/10',
        'back still sore, 4/10',
        'back worse tonight, 6/10',
        'back a bit better',
        'back pain again, 3/10',
        'back ok-ish, 2/10',
        'headache since lunch',
        'headache again after screens',
        'is this private?',
      ],
    ),
    (
      'nl',
      'Rugpijn',
      'Hoofdpijn',
      'Vraag over de app',
      [
        'onderrug pijn na tillen, 5/10',
        'rug nog steeds pijnlijk, 4/10',
        'rug erger vanavond, 6/10',
        'rug iets beter',
        'weer rugpijn, 3/10',
        'rug gaat wel, 2/10',
        'hoofdpijn sinds de lunch',
        'weer hoofdpijn na het scherm',
        'wordt dit ergens opgeslagen?',
      ],
    ),
  ]) {
    group(lang, () {
      final chats = [
        e('b1', DateTime(2026, 11, 28, 9), 'pain', back),
        e('b2', DateTime(2026, 11, 29, 9), 'pain', back),
        e('b3', DateTime(2026, 11, 29, 20), 'pain', back),
        e('b4', DateTime(2026, 11, 30, 9), 'pain', back),
        e('b5', DateTime(2026, 12, 2, 9), 'pain', back),
        e('b6', DateTime(2026, 12, 3, 9), 'pain', back),
        e('h1', DateTime(2026, 11, 30, 14), 'headache', head),
        e('h2', DateTime(2026, 12, 3, 18), 'headache', head),
        e('q1', DateTime(2026, 12, 4, 8), 'general', app),
      ];
      final text = {for (final (i, c) in chats.indexed) c.id: words[i]};
      String textOf(Chat c) => text[c.id] ?? '';
      final t = _strings(lang);
      String label(c) => c.tag!;
      final backKey = ComplaintCounts.keyOf(chats.first.topics.first);
      final headKey = ComplaintCounts.keyOf(chats[6].topics.first);
      const expected = {
        'back': (days: 5, entries: 6),
        'head': (days: 2, entries: 2),
      };

      test('Today and the Journal count the same entries as Insights', () {
        final insights = InsightsCalculator.calculate(
          chats: chats,
          checkIns: const [],
          periodDays: 14,
          now: now,
          textOf: textOf,
        );
        // Today: "Total entries" and "Entries this week".
        expect(InsightsCalculator.journalEntries(chats).length, 8);
        expect(insights.totalEntries, 8);
        expect(
          InsightsCalculator.journalEntries(chats, days: 7, now: now).length,
          InsightsCalculator.calculate(
            chats: chats,
            checkIns: const [],
            periodDays: 7,
            now: now,
          ).totalEntries,
        );
        // The Journal lists every entry; the same 8 are journal entries.
        expect(chats.where(ComplaintCounts.isJournalEntry).length, 8);
      });

      test('Insights, All symptoms, the appointment list and the report '
          'agree', () {
        // Insights: "5 days, 6 entries".
        final insights = InsightsCalculator.calculate(
          chats: chats,
          checkIns: const [],
          periodDays: 14,
          now: now,
          textOf: textOf,
          translate: (k) => t(k),
        );
        final tags = {
          for (final (i, e) in insights.topTags.indexed)
            e.key: (days: insights.topTagDays[i], entries: e.value),
        };
        expect(tags[back], expected['back']);
        expect(tags[head], expected['head']);
        expect(
          daysAndEntries(t, days: 5, entries: 6),
          lang == 'en' ? '5 days, 6 entries' : '5 dagen, 6 notities',
        );

        // The shared spans, with the one longest run.
        final spans = ComplaintCounts.spans(
          chats,
          label: label,
          textOf: textOf,
        );
        expect((
          days: spans[backKey]!.days,
          entries: spans[backKey]!.entries,
        ), expected['back']);
        expect(spans[backKey]!.longestRun, 3);
        expect(spans[headKey]!.longestRun, 1);

        // All symptoms.
        final log = SymptomLog(
          chats,
          from: from,
          to: now,
          textOf: textOf,
          translate: t,
          locale: lang,
        );
        final counted = {for (final c in log.complaints) c.key: c.count};
        expect(counted[backKey], 6);
        expect(counted[headKey], 2);
        final findings = log.findings(key: backKey);
        final onDays = RegExp(r' (?:on|op) (\d+) (?:of|van)');
        expect(onDays.firstMatch(findings.first)!.group(1), '5');
        final run = RegExp(r': (\d+) (?:days in a row|dagen achter elkaar)');
        expect(
          findings.map(run.firstMatch).nonNulls.single.group(1),
          '${Days.longestRun([for (final c in chats.take(6)) c.createdAt]).days}',
        );

        // The appointment list.
        final points = withClock(
          Clock.fixed(now),
          () => AppointmentPreps.suggest(
            chats: chats,
            since: from,
            textOf: textOf,
            alarmOf: (_) => null,
            translate: t,
            locale: lang,
          ),
        );
        String point(String name) =>
            points.firstWhere((p) => p.text.startsWith('$name:')).text;
        final pointCounts = RegExp(
          r'(?:on|op) (\d+) (?:days|dagen) \((\d+) (?:entries|notities)\)',
        );
        for (final (name, key) in [(back, 'back'), (head, 'head')]) {
          final m = pointCounts.firstMatch(point(name))!;
          expect(
            (days: int.parse(m[1]!), entries: int.parse(m[2]!)),
            expected[key],
            reason: name,
          );
        }

        // The report: its summary, and the PDF drawn from the same text.
        final summary = PeriodSummary(translate: t, locale: lang).local(
          PeriodFacts(
            from: from,
            to: now,
            entries: [
              for (final c in [
                ...chats,
              ]..sort((a, b) => a.createdAt.compareTo(b.createdAt)))
                if (ComplaintCounts.isJournalEntry(c)) c,
            ],
            words: text,
          ),
        );
        final lasting = RegExp(
          '${RegExp.escape(back)} [^(]*\\((?:on|op) (\\d+) (?:days|dagen), '
          '(\\d+) (?:entries|notities)\\)',
        ).firstMatch(summary);
        expect(lasting, isNotNull, reason: summary);
        expect((
          days: int.parse(lasting![1]!),
          entries: int.parse(lasting[2]!),
        ), expected['back']);
        final report = ReportBuilder(translate: t, locale: lang).build(
          chats: chats,
          checkIns: const [],
          options: ReportOptions(from: from, to: now),
          fallbackSummaries: const {},
          words: text,
          summary: summary,
          generatedAt: now,
        );
        expect(report, contains(lasting.group(0)));
        expect(ReportPdf.clean(report), contains(lasting.group(0)));
      });
    });
  }

  test('the longest run is defined once', () {
    expect(Days.longestRun(const []), (days: 0, start: null));
    expect(
      Days.longestRun([
        DateTime(2026, 11, 1, 9),
        DateTime(2026, 11, 1, 20),
        DateTime(2026, 11, 2, 9),
        DateTime(2026, 11, 5, 9),
        DateTime(2026, 11, 6, 9),
        DateTime(2026, 11, 7, 9),
      ]),
      (days: 3, start: DateTime(2026, 11, 5)),
    );
    expect(
      Days.currentRun([
        DateTime(2026, 12, 2, 9),
        DateTime(2026, 12, 3, 9),
      ], now: now),
      2,
    );
  });
}
