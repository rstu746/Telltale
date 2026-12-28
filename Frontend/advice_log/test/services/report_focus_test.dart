import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/services/appointment_prep.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:advice_log/services/report_focus.dart';
import 'package:advice_log/services/report_pdf.dart';
import 'package:advice_log/services/tracker_stats.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';

String Function(String, {Map<String, String>? args}) _english() {
  final data = jsonDecode(
    File('assets/translations/en.json').readAsStringSync(),
  );
  return (key, {args}) {
    Object? node = data;
    for (final part in key.split('.')) {
      node = (node as Map)[part];
    }
    var text = node is Map ? node['other'] as String : node as String;
    args?.forEach((k, v) => text = text.replaceAll('{$k}', v));
    return text;
  };
}

/// A report for one complaint or one specialist, and the own trackers in
/// the report.
void main() {
  setUpAll(() => initializeDateFormatting('en'));
  final t = _english();
  final from = DateTime(2026, 11, 6);
  final to = DateTime(2026, 12, 5, 20);

  Chat e(
    String id,
    int day,
    String domain,
    String tag, {
    List<Topic> others = const [],
  }) => Chat(
    id: id,
    title: tag,
    createdAt: DateTime(2026, 11, day, 9),
    domainId: domain,
    tag: tag,
  ).copyWith(otherTopics: others);

  final chats = [
    e('b1', 10, 'pain', 'Back pain'),
    e('b2', 14, 'pain', 'Lower back pain'),
    e('s1', 16, 'pain', 'Sciatica in my leg'),
    e('h1', 12, 'headache', 'Headache'),
    e('h2', 20, 'headache', 'Migraine'),
    // A headache entry that also mentions the back: it is about the back.
    e(
      'h3',
      22,
      'headache',
      'Headache',
      others: const [Topic(HealthDomain.pain, 'Back pain')],
    ),
    e('f1', 18, 'nutrition', 'Coffee'),
  ];

  const physio = ReportFocus(
    id: 'p',
    name: 'For the physio',
    keys: ['body:back'],
    labels: ['Back pain'],
  );

  test('the complaints to choose from, each once, most entries first', () {
    final choices = ReportFocuses.choices(chats, label: (t) => t.tag);
    expect(choices.first.key, 'body:back');
    expect(choices.first.name, 'Back pain');
    expect(choices.first.count, 3);
    expect(choices.map((c) => c.key), contains('headache'));
    // Coffee is context, not a complaint.
    expect(choices.map((c) => c.name), isNot(contains('Coffee')));
  });

  test('a focus covers the entries about its complaints', () {
    final covered = [
      for (final c in chats)
        if (physio.coversEntry(c)) c.id,
    ];
    expect(covered, ['b1', 'b2', 'h3']);
  });

  test('medicines stay unless linked to another complaint', () {
    MedicineUse use(String name, String reason) => MedicineUse(
      medicine: Medicine(
        id: name,
        name: name,
        reason: reason,
        added: DateTime(2026, 11, 1),
      ),
      doses: 1,
      days: 1,
    );
    final split = physio.medicines([
      use('Naproxen', 'back pain'),
      use('Sumatriptan', 'migraine'),
      use('Vitamin D', ''),
      use('Amlodipine', 'blood pressure'),
    ]);
    expect(split.kept.map((u) => u.medicine.name), ['Naproxen', 'Vitamin D']);
    expect(split.leftOut, 2);
  });

  test('appointment points that go with the complaints', () {
    PrepPoint p(String text, PrepKind kind) =>
        PrepPoint(id: text, text: text, kind: kind);
    final kept = physio.points(
      [
        p('Back pain on 3 days, worst 4/5.', PrepKind.complaint),
        p('Headache on 2 days.', PrepKind.complaint),
        p('Naproxen 500 mg: 3 doses on 2 days.', PrepKind.medicine),
        p('Sumatriptan: 2 doses on 2 days.', PrepKind.medicine),
        p('Blood pressure: 2 readings.', PrepKind.reading),
        p('Can I keep running?', PrepKind.own),
      ],
      medicines: [
        Medicine(
          id: 'n',
          name: 'Naproxen',
          dose: '500 mg',
          added: DateTime(2026, 11, 1),
        ),
      ],
      hasReadings: false,
    );
    expect(kept.map((x) => x.text), [
      'Back pain on 3 days, worst 4/5.',
      'Naproxen 500 mg: 3 doses on 2 days.',
      'Can I keep running?',
    ]);
  });

  test('the report: its name, what it covers, and only those entries', () {
    final builder = ReportBuilder(translate: t, locale: 'en');
    final text = builder.build(
      chats: chats,
      checkIns: const [],
      options: ReportOptions(from: from, to: to, focus: physio),
      fallbackSummaries: const {},
      generatedAt: to,
      medicines: [
        MedicineUse(
          medicine: Medicine(
            id: 's',
            name: 'Sumatriptan',
            reason: 'migraine',
            added: DateTime(2026, 11, 1),
          ),
          doses: 2,
          days: 2,
        ),
        MedicineUse(
          medicine: Medicine(
            id: 'n',
            name: 'Naproxen',
            reason: 'back pain',
            added: DateTime(2026, 11, 1),
          ),
          doses: 3,
          days: 2,
        ),
      ],
    );
    final head = text.split('\n\n').first;
    expect(head, contains('Report: For the physio'));
    expect(head, contains('Covers: Back pain'));
    // Only the chosen complaint is counted.
    expect(text, matches(RegExp(r'\nBack pain +3 +')));
    expect(text, contains('Entries about other complaints are left out.'));
    expect(text, isNot(contains('Headache')));
    expect(text, isNot(contains('Migraine')));
    expect(text, isNot(contains('Sciatica')));
    expect(text, contains('Naproxen'));
    expect(text, isNot(contains('Sumatriptan')));
    expect(text, contains('Medicines for other complaints left out: 1'));

    // The full report is unchanged by it.
    final full = builder.build(
      chats: chats,
      checkIns: const [],
      options: ReportOptions(from: from, to: to),
      fallbackSummaries: const {},
      generatedAt: to,
    );
    expect(full, isNot(contains('Covers:')));
    expect(full, matches(RegExp(r'\nHeadache +\d')));
  });

  group('own trackers in the report', () {
    TrackerSummary summary(
      String name,
      TrackerKind kind,
      Map<int, double> values, {
      String unit = '',
    }) => TrackerSummary.of(
      Tracker(
        id: name,
        name: name,
        kind: kind,
        unit: unit,
        added: DateTime(2026, 10, 1),
      ),
      [
        for (final e in values.entries)
          TrackerValue(
            trackerId: name,
            day: CheckIn.dayKey(DateTime(2026, 11, e.key)),
            value: e.value,
          ),
      ],
      from: from,
      to: to,
      today: to,
    )!;

    final trackers = [
      summary('Migraine day', TrackerKind.yesNo, {
        for (final d in [7, 9, 12, 20, 21, 30]) d: 1,
      }),
      summary('Painkillers', TrackerKind.count, {
        for (final d in [7, 8, 9, 12, 13, 20, 21, 22, 30]) d: 2,
      }),
      summary('Mood', TrackerKind.score, {10: 5, 11: 6, 12: 7, 13: 5}),
      summary('Weight', TrackerKind.number, {10: 71.4}, unit: 'kg'),
      // Nothing noted in the period: left out.
      summary('Glasses of water', TrackerKind.count, const {}),
    ];

    String build(ReportBuilder b) => b.build(
      chats: chats,
      checkIns: const [],
      options: ReportOptions(from: from, to: to),
      fallbackSummaries: const {},
      generatedAt: to,
      trackers: trackers,
    );

    test('a small table in the text', () {
      final builder = ReportBuilder(translate: t, locale: 'en');
      final text = build(builder);
      expect(text, contains('OWN TRACKERS'));
      expect(text, contains('Noted by the patient once a day'));
      final lines = text.split('\n');
      String row(String name) => lines.firstWhere((l) => l.startsWith(name));
      expect(row('Migraine day'), endsWith('yes on 6 of 30 days'));
      expect(row('Painkillers'), endsWith('on 9 of 30 days, 18 in total'));
      expect(
        row('Mood'),
        endsWith('average 5.8/10 over 4 days (lowest 5, highest 7)'),
      );
      expect(row('Weight (kg)'), endsWith('71.4 kg on 1 day'));
      expect(text, isNot(contains('Glasses of water')));
      // On page 2, after the weeks.
      expect(
        text.indexOf('OWN TRACKERS'),
        greaterThan(text.indexOf('TIMELINE BY WEEK')),
      );

      final table = builder.trackersTable!;
      expect(table.header, ['Tracker', 'This period']);
      expect(table.rows.map((r) => r.first), [
        'Migraine day',
        'Painkillers',
        'Mood',
        'Weight (kg)',
      ]);
      expect(table.boldLastRow, isFalse);
      expect(builder.tables.last, table);
    });

    test('the PDF draws it as a table', () async {
      final builder = ReportBuilder(translate: t, locale: 'en');
      final text = build(builder);
      final bytes = await ReportPdf.build(text, tables: builder.tables);
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    });

    test('also in a focus report', () {
      final text = ReportBuilder(translate: t, locale: 'en').build(
        chats: chats,
        checkIns: const [],
        options: ReportOptions(from: from, to: to, focus: physio),
        fallbackSummaries: const {},
        generatedAt: to,
        trackers: trackers,
      );
      expect(text, contains('OWN TRACKERS'));
    });
  });

  group('saved focus reports', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('report_focus');
      await Database.initForTesting(dir.path);
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    test('saved, changed, picked again and deleted', () async {
      await ReportFocuses.save(physio);
      await ReportFocuses.save(
        const ReportFocus(
          id: 'n',
          name: 'For the neurologist',
          keys: ['headache'],
          labels: ['Headache'],
        ),
      );
      await ReportFocuses.save(
        physio.copyWith(
          keys: ['body:back', 'body:leg'],
          labels: ['Back pain', 'Sciatica'],
        ),
      );
      final all = ReportFocuses.all();
      expect(all.map((f) => f.name), ['For the physio', 'For the neurologist']);
      expect(all.first.labels, ['Back pain', 'Sciatica']);
      await ReportFocuses.delete('p');
      expect(ReportFocuses.all().single.id, 'n');
      // Gone with "delete my health data".
      await Database.clearAllData();
      expect(ReportFocuses.all(), isEmpty);
    });
  });
}
