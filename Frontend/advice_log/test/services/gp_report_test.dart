import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/gp_report.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:advice_log/services/report_pdf.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

String Function(String, {Map<String, String>? args}) _translator(String lang) {
  final data = jsonDecode(
    File('assets/translations/$lang.json').readAsStringSync(),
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

/// The report for the GP: page 1 as in the plan, page 2 the weeks and
/// the patient's own words, the default period, and the checks on an
/// optional AI summary.
void main() {
  setUpAll(() => initializeDateFormatting());

  final from = DateTime(2026, 9, 7);
  final to = DateTime(2026, 12, 6, 20);

  Chat entry(
    String id,
    DateTime at,
    String domain,
    String tag, {
    int? severity,
  }) => Chat(
    id: id,
    title: tag,
    createdAt: at,
    domainId: domain,
    tag: tag,
    severity: severity,
    // Tapped on the receipt: a rating the user gave.
    ratings: {
      if (severity != null)
        ComplaintCounts.keyOf(Topic(HealthDomain.fromId(domain), tag)):
            severity,
    },
  );

  // Chloe's three months: migraines around the start of each period, a
  // sore back now and then, and a few migraines in the three months
  // before, to compare with.
  final chloe = <Chat>[
    for (final (i, start) in [
      DateTime(2026, 9, 12),
      DateTime(2026, 10, 10),
      DateTime(2026, 11, 7),
      DateTime(2026, 12, 5),
    ].indexed) ...[
      entry(
        'm$i-a',
        start.add(const Duration(hours: 8)),
        'headache',
        'Migraine',
        severity: 6 + i % 3,
      ),
      entry(
        'm$i-b',
        start.add(const Duration(days: 1, hours: 9)),
        'headache',
        'Migraine',
        severity: 5,
      ),
    ],
    entry('b1', DateTime(2026, 9, 20, 18), 'pain', 'Back pain', severity: 3),
    entry('b2', DateTime(2026, 10, 25, 18), 'pain', 'Back pain'),
    // The period before.
    entry('p1', DateTime(2026, 7, 14, 9), 'headache', 'Migraine'),
    entry('p2', DateTime(2026, 8, 11, 9), 'headache', 'Migraine'),
  ];
  final medicines = [
    MedicineUse(
      medicine: Medicine(
        id: 'pill',
        name: 'Microgynon',
        kind: MedicineKind.scheduled,
        times: const ['08:00'],
        added: DateTime(2026, 1, 1),
      ),
      doses: 80,
      days: 80,
      planned: 90,
      takenPlanned: 88,
      countedFrom: from,
    ),
    MedicineUse(
      medicine: Medicine(
        id: 'suma',
        name: 'Sumatriptan',
        dose: '50 mg',
        kind: MedicineKind.asNeeded,
        added: DateTime(2026, 1, 1),
      ),
      doses: 6,
      days: 5,
    ),
  ];
  final words = {
    'm0-a': 'Migraine again, period started today, stayed in bed',
    'm1-a': 'Throbbing left side, saw zigzag lines first',
  };

  String chloeReport({
    String lang = 'en',
    Set<String> ownWords = const {},
    Map<String, ({String kind, String words})> alarms = const {},
  }) => ReportBuilder(translate: _translator(lang), locale: lang).build(
    chats: chloe,
    checkIns: const [],
    options: ReportOptions(from: from, to: to),
    name: 'Chloe',
    generatedAt: to,
    lastVisit: from,
    conditions: const ['Asthma'],
    medicines: medicines,
    toDiscuss: const [
      'Migraine: on 8 days (8 entries), 12 Sep to 6 Dec.',
      'Last time I wrote: "saw zigzag lines first"',
    ],
    words: words,
    ownWords: ownWords,
    alarms: alarms,
  );

  group('page 1, as in the plan', () {
    test("Chloe's three months", () {
      final text = chloeReport();
      final page2 = text.indexOf('TIMELINE BY WEEK');
      expect(page2, greaterThan(0));
      final lines = text.substring(0, page2).split('\n');
      int at(String start) {
        final i = lines.indexWhere((l) => l.startsWith(start));
        expect(i, isNot(-1), reason: 'no line starting "$start"\n$text');
        return i;
      }

      // The header: name, period since the last visit, coverage and the
      // conditions noted.
      expect(lines.first, 'REPORT FOR THE GP');
      expect(lines, contains('Name: Chloe'));
      expect(
        lines,
        contains('Period: 7 Sep 2026 – 6 Dec 2026 (since the last visit)'),
      );
      expect(
        lines,
        contains('Entries on 10 of 91 days – conditions noted: Asthma'),
      );
      // In the order of the plan.
      final order = [
        at('Name: Chloe'),
        at('Entries on 10 of 91 days'),
        at('TO DISCUSS'),
        at('1. Migraine: on 8 days'),
        at('2. Last time I wrote: "saw zigzag lines first"'),
        at('KEY NUMBERS'),
        at('Complaint'),
        at('MEDICINES'),
        at('- Regular: Microgynon'),
        at('- As needed: Sumatriptan 50 mg: on 5 days'),
        at('READINGS'),
        at('- None'),
      ];
      expect(order, List.of(order)..sort());

      // KEY NUMBERS: days, episodes, worst and the period before, from the
      // shared counts.
      final header = lines[at('Complaint')];
      expect(header.split(RegExp(r'\s{2,}')), [
        'Complaint',
        'Days',
        'Episodes',
        'Worst',
        'vs last period',
      ]);
      // Two days in a row is one episode of migraine.
      final migraine = lines[at('Migraine ')].split(RegExp(r'\s{2,}'));
      expect(migraine, ['Migraine', '8', '4', '8/10', 'up from 2']);
      final back = lines[at('Back pain')].split(RegExp(r'\s{2,}'));
      expect(back, ['Back pain', '2', '2', '3/10', 'new']);

      // Quote marks only around what the patient typed.
      for (final l in lines) {
        if (l.contains('"')) expect(l, contains('I wrote'), reason: l);
      }
      // The footer: not a diagnosis, and the coverage.
      expect(
        text.trimRight(),
        endsWith(
          '—\nSelf-reported journal. Not a diagnosis.\n'
          'Entries on 10 of 91 days',
        ),
      );
    });

    test('readings: none, or the home average labelled self-measured', () {
      final text = chloeReport();
      final readings = text.substring(
        text.indexOf('READINGS\n'),
        text.indexOf('TIMELINE BY WEEK'),
      );
      expect(readings.trim(), 'READINGS\n- None');
    });

    test('in Dutch', () {
      final text = chloeReport(lang: 'nl');
      expect(text, startsWith('VERSLAG VOOR DE HUISARTS\n'));
      expect(text, contains('Periode: 7 sep 2026 – 6 dec 2026'));
      expect(text, contains('(sinds het vorige bezoek)'));
      expect(
        text,
        contains('Notities op 10 van de 91 dagen – aandoeningen genoteerd'),
      );
      expect(text, contains('KERNCIJFERS'));
      expect(text, contains('vs vorige periode'));
      expect(text, contains('meer dan 2'));
      expect(text, contains('- Zo nodig: Sumatriptan 50 mg: op 5 dagen'));
      expect(text, contains('METINGEN\n- Geen'));
      expect(text, contains('VERLOOP PER WEEK'));
      expect(text, contains('Zelf bijgehouden dagboek. Geen diagnose.'));
    });

    test('one line per active pack, only when a pack registers', () {
      PackLines.clear();
      expect(chloeReport(), isNot(contains('TRACKED CLOSELY')));
      PackLines.register((from, to, t) => ['Migraine pack: 4 attacks']);
      addTearDown(PackLines.clear);
      final text = ReportBuilder(translate: _translator('en'), locale: 'en')
          .build(
            chats: chloe,
            checkIns: const [],
            options: ReportOptions(from: from, to: to),
            generatedAt: to,
            packLines: PackLines.of(from, to, _translator('en')),
          );
      expect(text, contains('TRACKED CLOSELY\n- Migraine pack: 4 attacks'));
      expect(
        text.indexOf('TRACKED CLOSELY'),
        lessThan(text.indexOf('MEDICINES')),
      );
    });

    test('the report types: the GP report first, others can register', () {
      expect(ReportType.all.first.id, 'gp');
      expect(ReportType.all.first.needsPlan, isFalse);
      ReportType.register(
        const ReportType(
          id: 'headache',
          titleKey: 'x',
          route: '/r',
          needsPlan: true,
        ),
      );
      expect(ReportType.all.map((t) => t.id), ['gp', 'headache']);
    });
  });

  group('page 2', () {
    test('the weeks, Monday first, with days and the worst rating', () {
      final text = chloeReport();
      expect(text, contains('- Week of 7 Sep: Migraine 2 days (worst 6/10)\n'));
      expect(
        text,
        contains('- Week of 14 Sep: Back pain 1 day (worst 3/10)\n'),
      );
      expect(text, contains('- Week of 21 Sep: no entries\n'));
    });

    test('own words only for the entries the patient chose', () {
      final none = chloeReport();
      expect(none, isNot(contains("IN THE PATIENT'S WORDS")));
      for (final w in words.values) {
        expect(none, isNot(contains(w)));
      }
      final one = chloeReport(ownWords: {'m1-a'});
      expect(one, contains("IN THE PATIENT'S WORDS"));
      expect(
        one,
        contains(
          '- 10 Oct 2026, 08:00: '
          '"Throbbing left side, saw zigzag lines first"',
        ),
      );
      expect(one, isNot(contains(words['m0-a']!)));
    });

    test('the PDF starts page 2 on a new page and reads as the text', () async {
      final builder = ReportBuilder(translate: _translator('en'), locale: 'en');
      final text = builder.build(
        chats: chloe,
        checkIns: const [],
        options: ReportOptions(from: from, to: to),
        generatedAt: to,
        medicines: medicines,
      );
      expect(builder.keyNumbersTable!.header.first, 'Complaint');
      expect(builder.tables.first, builder.keyNumbersTable);
      final pdf = await ReportPdf.build(
        text,
        tables: builder.tables,
        newPageBefore: builder.pageTwoHeading,
      );
      final one = await ReportPdf.build(text, tables: builder.tables);
      expect(pdf, isNotEmpty);
      // A page more than without the break.
      String pages(List<int> b) =>
          RegExp(r'/Count (\d+)').firstMatch(latin1.decode(b))!.group(1)!;
      expect(int.parse(pages(pdf)), int.parse(pages(one)) + 1);
    });
  });

  group('left out of the report', () {
    test('no pattern or What helps lines', () {
      final text = chloeReport();
      expect(text, isNot(contains('PATTERNS')));
      expect(text, isNot(contains('WHAT HELPS')));
      expect(text, isNot(contains('What may help')));
    });

    test('an alarm the patient dismissed is absent, one kept is listed', () {
      // The repository leaves dismissed alarms out of the map it passes.
      final kept = chloeReport(
        alarms: {
          'm2-a': (kind: 'emergency', words: 'Worst headache of my life'),
        },
      );
      expect(kept, contains('URGENT-HELP MESSAGES SHOWN'));
      expect(kept, contains('"Worst headache of my life"'));
      final dismissed = chloeReport();
      expect(dismissed, isNot(contains('URGENT-HELP MESSAGES SHOWN')));
      expect(dismissed, isNot(contains('Worst headache of my life')));
    });
  });

  group('the default period: since the last visit', () {
    final now = DateTime(2026, 12, 7, 15);

    test('from the day of the last visit', () {
      expect(
        GpReport.defaultFrom(
          now: now,
          lastVisit: DateTime(2026, 9, 7, 10),
          firstEntry: DateTime(2025, 1, 1),
        ),
        DateTime(2026, 9, 7),
      );
    });

    test('no visit yet: from the first entry, with no 30-day cap', () {
      expect(
        GpReport.defaultFrom(now: now, firstEntry: DateTime(2026, 5, 1, 9)),
        DateTime(2026, 5, 1),
      );
    });

    test('never more than 12 months back', () {
      expect(
        GpReport.defaultFrom(now: now, lastVisit: DateTime(2024, 3, 1)),
        DateTime(2025, 12, 8),
      );
      expect(
        GpReport.defaultFrom(now: now, firstEntry: DateTime(2020, 1, 1)),
        DateTime(2025, 12, 8),
      );
    });

    test('nothing written: today', () {
      expect(GpReport.defaultFrom(now: now), DateTime(2026, 12, 7));
    });
  });

  group('the choices in the review', () {
    test('remove, put back, quote: only sets, nothing else', () {
      var c = const ReportChoices();
      c = c.remove('a', true);
      expect(c.removed, {'a'});
      c = c.remove('a', false);
      expect(c.removed, isEmpty);
      expect(c.kept, {'a'});
      c = c.removeAlarm('b', true).quote('c', true);
      expect(c.alarmsRemoved, {'b'});
      expect(c.ownWords, {'c'});
      expect(c.quote('c', false).ownWords, isEmpty);
    });
  });

  group('the summary verifier', () {
    final facts = [
      'The report covers 7 Sep 2026 to 6 Dec 2026, with entries on 10 of '
          '91 days.',
      'Headache was written about on 8 days, in 8 episodes, rated 8/10 at '
          'worst.',
      'Back pain was written about on 2 days, in 2 episodes.',
      'Sumatriptan 50 mg was taken as needed on 5 days.',
    ];
    SummaryVerifier verifier([String lang = 'en']) => SummaryVerifier(
      facts: facts,
      knownNames: {'Headache', 'Back pain', 'Sumatriptan', 'Ibuprofen'},
      languageCode: lang,
    );

    test('sentences that cite their facts pass, without the citations', () {
      final out = verifier().check(
        'They wrote about a headache on 8 days, rated 8/10 at worst [2]. '
        'Back pain came up on 2 days [3]. '
        'Sumatriptan 50 mg was taken on 5 days [4].',
      );
      expect(out, [
        'They wrote about a headache on 8 days, rated 8/10 at worst.',
        'Back pain came up on 2 days.',
        'Sumatriptan 50 mg was taken on 5 days.',
      ]);
    });

    test('a citation after the full stop counts for that sentence', () {
      expect(
        verifier().check(
          'Headache came up on 8 days. [2] Back pain on 2 days. [3]',
        ),
        ['Headache came up on 8 days.', 'Back pain on 2 days.'],
      );
    });

    test('a sentence without a citation, or citing no fact, is dropped', () {
      expect(
        verifier().check(
          'Headache came up on 8 days [2]. They had a hard autumn. '
          'Back pain on 2 days [9]. Back pain on 2 days [3].',
        ),
        ['Headache came up on 8 days.', 'Back pain on 2 days.'],
      );
    });

    test('a number not in the cited facts is dropped', () {
      expect(
        verifier().check(
          'Headache came up on 9 days [2]. Back pain on 2 days [3]. '
          'Sumatriptan on 5 days [4].',
        ),
        ['Back pain on 2 days.', 'Sumatriptan on 5 days.'],
      );
      // A true number, but from a fact the sentence does not cite.
      expect(
        verifier().check(
          'Back pain on 5 days [3]. Headache on 8 days [2]. '
          'Sumatriptan on 5 days [4].',
        ),
        ['Headache on 8 days.', 'Sumatriptan on 5 days.'],
      );
    });

    test('a complaint, medicine or month not in the cited facts', () {
      expect(
        verifier().check(
          'Ibuprofen was taken on 5 days [4]. '
          'Headache came up on 8 days in March [2]. '
          'Headache came up on 8 days [2]. Back pain on 2 days [3].',
        ),
        ['Headache came up on 8 days.', 'Back pain on 2 days.'],
      );
    });

    test('no causes, links or advice, in English and Dutch', () {
      for (final bad in [
        'Headache on 8 days, likely because of the period [2].',
        'Back pain on 2 days was caused by lifting [3].',
        'Sumatriptan on 5 days suggests migraine [4].',
        'They should see a neurologist about 8 days of headache [2].',
        'Headache on 8 days probably due to stress [2].',
        'Headache on 8 days is a sign of migraine [2].',
      ]) {
        expect(
          verifier().check('$bad Back pain on 2 days [3].'),
          isNull,
          reason: bad,
        );
      }
      for (final bad in [
        'Hoofdpijn op 8 dagen, waarschijnlijk door de menstruatie [2].',
        'Rugpijn op 2 dagen omdat ze tilde [3].',
        'Hoofdpijn op 8 dagen wijst op migraine [2].',
        'Ze moet naar de neuroloog met 8 dagen hoofdpijn [2].',
        'Rugpijn op 2 dagen veroorzaakt door tillen [3].',
      ]) {
        expect(
          verifier('nl').check('$bad Rugpijn op 2 dagen [3].'),
          isNull,
          reason: bad,
        );
      }
    });

    test('fewer than two sentences left: the template is used', () async {
      expect(verifier().check('Headache came up on 8 days [2].'), isNull);
      String? asked;
      Future<String?> fake(
        String digest, {
        required String languageCode,
        String Function(int)? shorter,
      }) async {
        asked = digest;
        return 'Headache came up on 8 days [2]. It was probably stress [2].';
      }

      expect(
        await writeSummaryDraft(fake, verifier(), languageCode: 'en'),
        isNull,
      );
      // The model saw the numbered facts.
      expect(asked, startsWith('[1] The report covers'));
      expect(asked, contains('\n[4] Sumatriptan 50 mg'));
    });

    test('a good draft comes back for the patient to edit', () async {
      Future<String?> fake(
        String digest, {
        required String languageCode,
        String Function(int)? shorter,
      }) async =>
          'Entries were made on 10 of 91 days [1]. Headache came up on 8 '
          'days, 8/10 at worst [2]. Back pain was noted on 2 days [3].';
      expect(
        await writeSummaryDraft(fake, verifier(), languageCode: 'en'),
        'Entries were made on 10 of 91 days. Headache came up on 8 days, '
        '8/10 at worst. Back pain was noted on 2 days.',
      );
    });

    test('no more than five sentences', () {
      final draft = List.filled(7, 'Back pain on 2 days [3].').join(' ');
      expect(verifier().check(draft), hasLength(5));
    });

    test('the facts of a real report are numbered for the model', () {
      final builder = ReportBuilder(translate: _translator('en'), locale: 'en');
      builder.build(
        chats: chloe,
        checkIns: const [],
        options: ReportOptions(from: from, to: to),
        generatedAt: to,
        medicines: medicines,
      );
      expect(
        builder.summaryFacts.first,
        'The report covers 7 Sep 2026 to 6 Dec 2026, with entries on 10 of '
        '91 days.',
      );
      expect(
        builder.summaryFacts,
        contains(
          'Migraine was written about on 8 days, in 4 episodes, rated 8/10 '
          'at worst. In the period before it was on 2 days.',
        ),
      );
      expect(
        builder.summaryFacts,
        contains('Sumatriptan 50 mg was taken as needed on 5 days.'),
      );
      expect(builder.knownNames, containsAll(['Migraine', 'Sumatriptan']));
    });
  });
}
