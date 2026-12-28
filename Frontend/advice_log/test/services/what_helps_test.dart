import 'dart:convert';
import 'dart:io';

import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/models/message.dart';
import 'package:advice_log/services/period_summary.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:advice_log/services/report_pdf.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:advice_log/services/what_helps.dart';
import 'package:flutter_test/flutter_test.dart';

String Function(String, {Map<String, String>? args}) _translations(String l) {
  final data = jsonDecode(
    File('assets/translations/$l.json').readAsStringSync(),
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

Chat _e(String id, DateTime at, String domain, String tag, {int? severity}) =>
    Chat(
      id: id,
      title: tag,
      createdAt: at,
      domainId: domain,
      tag: tag,
      severity: severity,
      // Tapped on the receipt: a rating the user gave.
      ratings: {
        ComplaintCounts.keyOf(Topic(HealthDomain.fromId(domain), tag)):
            ?severity,
      },
    );

void main() {
  final en = WhatHelps(translate: _translations('en'), locale: 'en');
  final nl = WhatHelps(translate: _translations('nl'), locale: 'nl');

  final paracetamol = Medicine(
    id: 'p',
    name: 'Paracetamol',
    dose: '500 mg',
    kind: MedicineKind.asNeeded,
    added: DateTime(2026),
  );

  group('reading an update', () {
    test('better or gone, in English and Dutch', () {
      for (final text in [
        'Update: feeling better today.',
        'headache gone now',
        'it went away after lunch',
        'hoofdpijn is weg',
        'vandaag beter',
        'helemaal over',
      ]) {
        expect(WhatHelps.betterOrGone(text), isTrue, reason: text);
      }
    });

    test('the same, worse, or not gone yet', () {
      for (final text in [
        'Update: about the same today.',
        'still pounding',
        "headache isn't gone yet",
        'nog niet weg',
        'niet beter, eerder slechter',
        'gone to bed early, still sore',
      ]) {
        expect(WhatHelps.betterOrGone(text), isFalse, reason: text);
      }
    });

    test('updates are the notes and later words, not quick answers', () {
      final start = DateTime(2026, 11, 2, 9);
      Message m(int minutes, String text, {bool user = true}) => Message(
        chatId: 'h',
        content: text,
        timestamp: start.add(Duration(minutes: minutes)),
        isByUser: user,
      );
      final updates = WhatHelps.updatesIn([
        m(0, 'headache behind my eyes'),
        m(1, 'How bad is it?', user: false),
        // An answer to the question, not an update.
        m(2, 'still bad, about 6'),
        m(150, 'feeling better now'),
        m(200, 'had lunch'),
        m(1500, 'Update: about the same today.'),
      ]);
      expect(
        [for (final u in updates) u.text],
        ['feeling better now', 'about the same today.'],
      );
    });
  });

  group('after a medicine', () {
    // Headaches at 9:00 on four days, paracetamol at 9:30.
    final days = [2, 9, 16, 23];
    final entries = [
      for (final d in days)
        _e('h$d', DateTime(2026, 11, d, 9), 'headache', 'Headache'),
    ];
    final doses = [
      for (final d in days)
        Dose(id: 'd$d', medicineId: 'p', at: DateTime(2026, 11, d, 9, 30)),
    ];
    EntryUpdate at(int day, int hour, String text) =>
        (at: DateTime(2026, 11, day, hour), text: text);

    List<HelpLine> find(
      Map<String, List<EntryUpdate>> updates, {
      WhatHelps? helps,
      List<Dose>? taken,
      Map<String, String> words = const {},
    }) => (helps ?? en).find(
      entries,
      textOf: (c) => words[c.id] ?? 'headache',
      updatesOf: (c) => updates[c.id] ?? const [],
      medicines: [paracetamol],
      doses: taken ?? doses,
    );

    test('better or gone within 4 hours, x of y times', () {
      final lines = find({
        'h2': [at(2, 12, 'headache gone')],
        'h9': [at(9, 11, 'a bit better')],
        'h16': [at(16, 13, 'still there')],
        'h23': [at(23, 12, 'better now')],
      });
      expect(lines, hasLength(1));
      expect(
        lines.single.text,
        'Headache after Paracetamol: better or gone within 4 hours, '
        '3 of 4 times',
      );
      expect(lines.single.medicineId, 'p');
      expect(lines.single.times, 3);
      expect(lines.single.of, 4);
    });

    test('no line with fewer than 3 times to go by', () {
      final lines = find({
        'h2': [at(2, 12, 'headache gone')],
        'h9': [at(9, 11, 'a bit better')],
        // h16 and h23: nothing noted, so they don't count either way.
      });
      expect(lines, isEmpty);
    });

    test('by the next day when the updates came later', () {
      final lines = find({
        'h2': [at(3, 8, 'Update: feeling better today.')],
        'h9': [at(10, 8, 'Update: feeling better today.')],
        'h16': [at(17, 8, 'Update: worse today.')],
      });
      expect(
        lines.single.text,
        'Headache after Paracetamol: better or gone by the next day, '
        '2 of 3 times',
      );
    });

    test('a lower rating later in the same episode reads as better', () {
      final rated = [
        for (final d in [2, 9, 16])
          _e(
            'h$d',
            DateTime(2026, 11, d, 9),
            'headache',
            'Headache',
            severity: 4,
          ),
        for (final d in [2, 9, 16])
          _e(
            'l$d',
            DateTime(2026, 11, d, 12),
            'headache',
            'Headache',
            severity: d == 16 ? 4 : 2,
          ),
      ];
      final lines = en.find(
        rated,
        textOf: (c) => c.id.startsWith('l') ? 'headache still' : 'headache',
        medicines: [paracetamol],
        doses: doses,
      );
      expect(
        lines.single.result,
        'better or gone within 4 hours, 2 of 3 times',
      );
    });

    test('a medicine named in the entry counts as taken then', () {
      final lines = find(
        {
          for (final d in days) 'h$d': [at(d, 11, 'gone')],
        },
        taken: const [],
        words: {
          'h2': 'headache, took paracetamol',
          'h9': 'pounding headache. Paracetamol at 9',
          'h16': 'headache, paracetamol helped last time',
          // Not taken: a question and a negation.
          'h23': "headache, didn't take paracetamol",
        },
      );
      expect(lines.single.of, 3);
    });

    test('a question about a medicine is not a dose', () {
      final lines = find(
        {
          for (final d in days) 'h$d': [at(d, 11, 'gone')],
        },
        taken: const [],
        words: {
          for (final d in days) 'h$d': 'headache. Can I take paracetamol?',
        },
      );
      expect(lines, isEmpty);
    });

    test('urgent entries are left out', () {
      final lines = en.find(
        entries,
        textOf: (_) => 'headache',
        alarmed: (c) => c.id != 'h2',
        updatesOf: (c) => [at(c.createdAt.day, 11, 'gone')],
        medicines: [paracetamol],
        doses: doses,
      );
      expect(lines, isEmpty);
    });

    test('in Dutch', () {
      final lines = find(helps: nl, {
        for (final d in days) 'h$d': [at(d, 12, 'hoofdpijn is weg')],
      });
      expect(
        lines.single.text,
        'Hoofdpijn na Paracetamol: binnen 4 uur beter of weg, 4 van de 4 keer',
      );
    });
  });

  group('after an activity', () {
    // Back pain rated every day for three weeks: milder on the days after
    // a walk.
    final walks = [3, 6, 9, 12, 15, 18];
    final entries = [
      for (var d = 1; d <= 21; d++)
        _e(
          'b$d',
          DateTime(2026, 11, d, 20),
          'pain',
          'Back pain',
          severity: walks.contains(d - 1) ? 2 : 4,
        ),
    ];
    final sessions = [
      for (final d in walks)
        (at: DateTime(2026, 11, d, 8), activity: Activity.walk),
    ];

    test('on days after it, against other days, with the days', () {
      final lines = en.find(
        entries,
        textOf: (_) => 'back pain',
        sessions: sessions,
      );
      expect(
        lines.single.text,
        'Back pain on days after a walk: 2.0/10 on average, 4.0/10 on other '
        'days (6 vs 15 days)',
      );
      expect(lines.single.activityId, 'walk');
    });

    test('in Dutch, with a decimal comma', () {
      final lines = nl.find(
        entries,
        textOf: (_) => 'rugpijn',
        sessions: sessions,
      );
      expect(
        lines.single.text,
        'Back pain op dagen na een wandeling: gemiddeld 2,0/10, op andere '
        'dagen 4,0/10 (6 tegen 15 dagen)',
      );
    });

    test('nothing when it hardly differs', () {
      final even = [
        for (final c in entries)
          c.copyWith(
            ratings: {
              for (final k in c.ratings.keys) k: 3 + (c.createdAt.day % 2),
            },
          ),
      ];
      expect(
        en.find(even, textOf: (_) => 'back pain', sessions: sessions),
        isEmpty,
      );
    });

    test('nothing with fewer than 3 days after it', () {
      expect(
        en.find(
          entries,
          textOf: (_) => 'back pain',
          sessions: sessions.take(2).toList(),
        ),
        isEmpty,
      );
    });

    test('rest and a good night written in the journal count', () {
      // "Slept well" is about the night before the day it was written.
      final slept = {
        for (var d = 1; d <= 21; d++)
          'b$d': walks.contains(d - 1) ? 'Slept well, back pain' : 'back pain',
      };
      final sleep = en.find(entries, textOf: (c) => slept[c.id]!);
      expect(sleep.single.what, "a good night's sleep");
      // Rest counts for the day after.
      final rested = {
        for (var d = 1; d <= 21; d++)
          'b$d': walks.contains(d) ? 'back pain, took it easy' : 'back pain',
      };
      final rest = en.find(entries, textOf: (c) => rested[c.id]!);
      expect(
        rest.single.text,
        'Back pain on days after rest: 2.0/10 on average, 4.0/10 on other '
        'days (6 vs 15 days)',
      );
      // "Couldn't rest" is not rest.
      final not = {
        for (var d = 1; d <= 21; d++)
          'b$d': walks.contains(d)
              ? "back pain, couldn't lay down"
              : 'back pain',
      };
      expect(en.find(entries, textOf: (c) => not[c.id]!), isEmpty);
    });
  });

  test('the words describe, never claim', () {
    for (final l in ['en', 'nl']) {
      final data = jsonDecode(
        File('assets/translations/$l.json').readAsStringSync(),
      );
      for (final text in (data['helps'] as Map).values) {
        expect(
          '$text'.toLowerCase().replaceAll('not what causes what', ''),
          isNot(
            matches(
              RegExp(r'\b(works|worked|causes|caused|werkt|veroorzaakt)\b'),
            ),
          ),
          reason: '$text',
        );
      }
    }
    // The report and the cards say it is not a diagnosis.
    expect(_translations('en')('helps.note'), contains('not a diagnosis'));
    expect(_translations('nl')('helps.note'), contains('geen diagnose'));
  });

  test('a follow-up tap is read the way the summary reads it', () {
    expect(
      PeriodFacts.outcomeOfText('feeling better today'),
      FollowUpOutcome.better,
    );
  });

  group('in the report for the GP', () {
    setUpAll(() => initializeDateFormatting('en'));

    test('no What helps section: counts only, no conclusions', () async {
      final text = ReportBuilder(translate: _translations('en'), locale: 'en')
          .build(
            chats: const [],
            checkIns: const [],
            options: ReportOptions(
              from: DateTime(2026, 11, 1),
              to: DateTime(2026, 11, 30),
            ),
            generatedAt: DateTime(2026, 12, 1),
          );
      expect(text, isNot(contains('WHAT HELPS')));
      expect(text, isNot(contains('not what causes what')));
      // The PDF is made from the same text.
      expect(await ReportPdf.build(text), isNotEmpty);
    });
  });
}
