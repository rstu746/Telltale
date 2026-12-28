import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/appointment_prep.dart';
import 'package:advice_log/services/backup_service.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_severity.dart';
import 'package:advice_log/services/data_answers.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/entry_pieces.dart';
import 'package:advice_log/services/entry_receipt.dart';
import 'package:advice_log/services/gp_report.dart';
import 'package:advice_log/services/insights_calculator.dart';
import 'package:advice_log/services/packs/migraine.dart';
import 'package:advice_log/services/period_summary.dart';
import 'package:advice_log/services/question_router.dart';
import 'package:advice_log/services/symptom_log.dart';
import 'package:advice_log/services/what_helps.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';

/// "The worst rating the patient gave" is a number the user typed or
/// tapped. "Slightly dizzy" is not one.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  ChatRepository repo() => getIt<ChatRepository>();

  setUpAll(() => initializeDateFormatting('en'));
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('given');
    await Database.initForTesting(dir.path);
    await getIt.reset();
    registerServices();
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<Chat> log(String text, [String lang = 'en']) async =>
      (await repo().sendMessage(content: text, languageCode: lang)).chat.chat;

  List<int?> worst() => [
    for (final k in GpReport.keyNumbers(
      Database.getAllChats(),
      label: (t) => t.tag,
      textOf: repo().userWords,
    ))
      k.worst,
  ];

  const wordsOnly = [
    ('Slightly dizzy today', 'en'),
    ('Bad headache', 'en'),
    ('Terrible back pain', 'en'),
    ('Beetje duizelig', 'nl'),
    ('Vreselijke rugpijn', 'nl'),
  ];

  for (final (text, lang) in wordsOnly) {
    test('"$text" has no rating in the report', () async {
      await log(text, lang);
      expect(worst(), [null]);
      final now = DateTime.now();
      final weeks = GpReport.weeks(
        Database.getAllChats(),
        from: now,
        to: now,
        label: (t) => t.tag,
        textOf: repo().userWords,
      );
      expect(weeks.single.items.single.worst, isNull);
    });
  }

  test('a typed number is the rating, as typed', () async {
    await log('Terrible headache, about 6/10');
    expect(worst(), [6]);
  });

  test('a tapped number is the rating, the app\'s own estimate too', () async {
    final chat = await log('Bad headache');
    await repo().correctItem(
      chat.id,
      ReceiptCorrection(chat.topics.first, severity: chat.severity ?? 8),
    );
    expect(worst(), [chat.severity ?? 8]);
  });

  test('set in the entry\'s details it counts, a new title does not', () async {
    final chat = await log('Bad headache');
    await repo().updateDetails(chat.id, title: 'Made up title');
    expect(worst(), [null]);
    await repo().updateDetails(chat.id, severity: 3);
    expect(worst(), [3]);
    // Also when it is what the app had estimated.
    final same = await log('Terrible back pain');
    await repo().updateDetails(same.id, severity: same.severity);
    expect(repo().givenSeverity(Database.getChatById(same.id)!), same.severity);
  });

  for (final (text, lang, expected) in const [
    ('Headache again, slept badly, about 6/10', 'en', {'headache': 6}),
    ('Weer hoofdpijn, slecht geslapen, ongeveer 6/10', 'nl', {'headache': 6}),
    ('Headache 4/10, slept badly, 7/10', 'en', {'headache': 4, 'sleep': 7}),
    ('Headache. Slept badly, 6/10', 'en', {'sleep': 6}),
    ('Slept badly, 6/10', 'en', {'sleep': 6}),
    ('Slept badly, headache, 6/10', 'en', {'headache': 6}),
  ]) {
    test('"$text" rates $expected', () async {
      final c = await log(text, lang);
      final found = ComplaintSeverity.of(
        Database.getChatById(c.id)!,
        repo().userWords(c),
        label: (t) => t.tag,
        givenOnly: true,
      );
      expect({
        for (final e in found.entries) e.key.split('|').last: e.value,
      }, expected);
    });
  }

  test('a run is not in the table of complaints', () async {
    await log('Ran 5k in 26:50, a new best');
    await log('Headache, 6/10');
    final rows = GpReport.keyNumbers(
      Database.getAllChats(),
      label: (t) => t.tag,
      textOf: repo().userWords,
    );
    expect([for (final r in rows) r.key.split('|').last], ['headache']);
  });

  test('"What may help" compares given ratings only', () async {
    final now = DateTime.now();
    Future<List<HelpLine>> lines(String mild, String bad) async {
      for (final c in Database.getAllChats()) {
        await Database.deleteChat(c.id);
      }
      for (var i = 0; i < 4; i++) {
        for (final (text, day) in [(mild, 2 + i * 4), (bad, 4 + i * 4)]) {
          await repo().sendMessage(
            content: text,
            languageCode: 'en',
            at: DateTime(now.year, now.month, now.day - day, 12),
          );
        }
      }
      return WhatHelps(
        translate: (key, {args}) => '$key $args',
      ).find(Database.getAllChats(), textOf: repo().userWords);
    }

    expect(
      await lines('Slept well. Slight headache', 'Terrible headache'),
      isEmpty,
    );
    expect(
      await lines('Slept well. Slight headache, 3/10', 'Bad headache, 7/10'),
      hasLength(1),
    );
  });

  test('averages, the summary, the appointment list and the headache report '
      'leave estimates out too', () async {
    for (final text in ['Bad headache', 'Terrible migraine', 'Mild headache']) {
      await log(text);
    }
    final chats = Database.getAllChats();
    final now = DateTime.now();
    expect(chats.any((c) => c.severity != null), isTrue);

    final insights = InsightsCalculator.calculate(
      chats: chats,
      checkIns: const [],
      periodDays: 7,
      textOf: repo().userWords,
    );
    expect(insights.ratedEntries, 0);
    expect(insights.severities, isEmpty);

    final keys = <String>[];
    String translate(String key, {Map<String, String>? args}) {
      keys.add(key);
      return key;
    }

    final facts = PeriodFacts(
      from: now.subtract(const Duration(days: 1)),
      to: now,
      entries: chats,
      words: {for (final c in chats) c.id: repo().userWords(c)},
    );
    final summary = PeriodSummary(translate: translate);
    summary.local(facts);
    expect(keys.where((k) => k.contains('sum_severity')), isEmpty);
    expect(summary.digest(facts), isNot(contains('/10')));

    keys.clear();
    AppointmentPreps.suggest(
      chats: chats,
      textOf: repo().userWords,
      since: now.subtract(const Duration(days: 1)),
      alarmOf: (_) => null,
      translate: translate,
    );
    expect(keys.where((k) => k.contains('point_worst')), isEmpty);

    final stats = HeadacheStats.of(
      entries: chats,
      textOf: repo().userWords,
      from: now,
      to: now,
    );
    expect(stats.attacks.single.worst, isNull);
    expect(ComplaintCounts.keyOf(chats.first.topics.first), 'headache');
  });

  SymptomLog symptoms() => SymptomLog(
    Database.getAllChats(),
    from: DateTime.now().subtract(const Duration(days: 29)),
    to: DateTime.now(),
    textOf: repo().userWords,
    translate: (k, {args}) => k,
  );

  for (final (text, lang) in wordsOnly) {
    test('"$text" shows no number on the entry, in All symptoms or in the '
        'spreadsheet', () async {
      final chat = await log(text, lang);
      expect(repo().givenSeverity(chat), isNull);
      expect(symptoms().mentions.single.severities, isEmpty);
      final receipt = repo().receiptFor(chat);
      expect(receipt.complaints.single.severity, isNull);
      // Where the words said how bad it was, that isn't asked again; it can
      // still be added.
      if (chat.severity != null) {
        expect(receipt.followUp, isNull);
        expect(
          repo().piecesFor(chat).complaints.single.addable.map((o) => o.kind),
          contains(PieceKind.severity),
        );
      }
      final row = BackupService().exportCsv()['entries.csv']!.split('\n')[1];
      expect(row.split(',')[6], isEmpty);
    });
  }

  test('a typed or tapped number shows in all of them', () async {
    var chat = await log('Slightly dizzy today');
    await repo().correctItem(
      chat.id,
      ReceiptCorrection(chat.topics.first, severity: 4),
    );
    chat = Database.getChatById(chat.id)!;
    expect(repo().givenSeverity(chat), 4);
    expect(symptoms().mentions.single.severities.values, [4]);
    expect(repo().receiptFor(chat).complaints.single.severity, 4);
    final row = BackupService().exportCsv()['entries.csv']!.split('\n')[1];
    expect(row.split(',')[6], '4');
  });

  test('no "rated worse" or "milder" from words alone', () async {
    final now = DateTime.now();
    const texts = [
      'Mild headache',
      'Slight headache',
      'Terrible headache',
      'Horrible headache',
    ];
    for (final (i, text) in texts.indexed) {
      await repo().sendMessage(
        content: text,
        languageCode: 'en',
        at: DateTime(now.year, now.month, now.day - 28 + i * 8, 12),
      );
    }
    final key = symptoms().complaints.first.key;
    expect(
      symptoms().findings(key: key).map((f) => f.toLowerCase()),
      isNot(anyElement(anyOf(contains('worse'), contains('milder')))),
    );
  });

  test('"how does it compare" gives no severity over different '
      'complaints', () async {
    final now = DateTime.now();
    String compare() =>
        DataAnswers(
          chats: Database.getAllChats(),
          textOf: repo().userWords,
          translate: (k, {args}) => '$k ${args?.values.join(' ')}',
        ).answer(
          DataQuery(
            subject: DataSubject.entries,
            text: '',
            subjectText: '',
            ask: DataAsk.trend,
            from: now.subtract(const Duration(days: 6)),
            to: now.add(const Duration(hours: 1)),
            periodKey: 'last_days',
          ),
        );

    await log('Headache, 8/10');
    expect(compare(), contains('trend_rated'));
    await log('Knee pain, 2/10');
    final both = compare();
    expect(both, contains('questions.trend '));
    expect(both, isNot(contains('trend_rated')));
  });
}
