import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/services/appointment_prep.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:clock/clock.dart';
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

void main() {
  setUpAll(() => initializeDateFormatting('en'));
  final t = _english();
  final now = DateTime(2026, 12, 4, 12);

  Chat e(String id, DateTime at, String domain, String tag, {int? sev}) => Chat(
    id: id,
    title: tag,
    createdAt: at,
    domainId: domain,
    tag: tag,
    // Written on the old five-point scale; stored doubled, as the one-time
    // migration to 0-10 stores them.
    severity: sev == null ? null : sev * 2,
    // Tapped on the receipt: a rating the user gave.
    ratings: {
      if (sev != null)
        ComplaintCounts.keyOf(Topic(HealthDomain.fromId(domain), tag)): sev * 2,
    },
  );

  final chats = [
    e('old', DateTime(2026, 10, 1, 9), 'headache', 'Headache', sev: 4),
    e('h1', DateTime(2026, 11, 20, 9), 'headache', 'Headache', sev: 2),
    e('h2', DateTime(2026, 11, 25, 9), 'headache', 'Headache', sev: 4),
    e('h3', DateTime(2026, 12, 2, 9), 'headache', 'Headache', sev: 3),
    e('x', DateTime(2026, 11, 28, 22), 'mental', 'Low mood'),
    e('b', DateTime(2026, 11, 30, 8), 'cardiovascular', 'Blood pressure'),
  ];
  final words = {
    'old': 'old headache',
    'h1': 'headache behind my eyes',
    'h2': 'headache again. Should I worry about these headaches?',
    'h3': 'headache, worse when I look at screens',
    'x': 'I do not want to be here anymore',
    'b': 'blood pressure 148/92 this morning',
  };

  List<PrepPoint> suggest({List<MedicineUse> medicines = const []}) =>
      withClock(
        Clock.fixed(now),
        () => AppointmentPreps.suggest(
          chats: chats,
          since: DateTime(2026, 11, 15),
          textOf: (c) => words[c.id] ?? '',
          alarmOf: (c) =>
              c.id == 'x' ? (kind: 'crisis', words: words['x']!) : null,
          translate: t,
          locale: 'en',
          readings: Readings.fromEntries(
            chats.where((c) => c.id == 'b'),
            textOf: (c) => words[c.id] ?? '',
          ),
          medicines: medicines,
        ),
      );

  test('urgent advice first, then complaints in the user\'s words', () {
    final points = suggest();
    expect(points.first.kind, PrepKind.alarm);
    expect(
      points.first.text,
      startsWith('28 Nov: the app showed its urgent-help message.'),
    );
    expect(points.first.text, contains('I do not want to be here anymore'));
    // A crisis point carries the help line.
    expect(points.first.text, contains('A crisis line in your country'));
    final headache = points.firstWhere((p) => p.text.startsWith('Headache'));
    // Days, entries and dates as Insights and the report give them; the
    // worst rating on the user's 0-10 scale.
    expect(
      headache.text,
      'Headache: on 3 days (3 entries), 20 Nov to 2 Dec. At worst 8/10. '
      'Last time I wrote: "Headache, worse when I look at screens"',
    );
    // Before "since": not counted.
    expect(points.any((p) => p.text.contains('old headache')), isFalse);
  });

  test('readings, medicines and the user\'s own questions', () {
    final points = suggest(
      medicines: [
        MedicineUse(
          medicine: Medicine(
            id: 'p',
            name: 'Paracetamol',
            dose: '500 mg',
            kind: MedicineKind.asNeeded,
            added: DateTime(2026, 11),
          ),
          doses: 6,
          days: 4,
        ),
      ],
    );
    expect(
      points.map((p) => p.text),
      containsAll([
        'Blood pressure: 1 reading, average 148/92 mmHg.',
        'Paracetamol 500 mg: taken 6 times on 4 days.',
        'Should I worry about these headaches?',
      ]),
    );
    // Never a diagnosis or a cause.
    for (final p in points) {
      expect(p.text, isNot(matches(RegExp('caused by|you have|diagnos'))));
    }
  });

  test('an update keeps the user\'s own points', () {
    final own = PrepPoint(
      id: 'o',
      text: 'Ask about my knee',
      kind: PrepKind.own,
    );
    final merged = AppointmentPreps.merge([...suggest(), own], suggest());
    expect(merged.last, own);
    expect(merged.where((p) => p.kind == PrepKind.alarm), hasLength(1));
  });

  group('stored', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('prep');
      await Database.initForTesting(dir.path);
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    test(
      'saved, done starts the next list from today, deleted with data',
      () async {
        await AppointmentPreps.save(
          AppointmentPrep(
            since: DateTime(2026, 11, 15),
            appointment: DateTime(2026, 12, 9),
            points: const [
              PrepPoint(id: '1', text: 'Headaches', kind: PrepKind.complaint),
            ],
          ),
        );
        final back = AppointmentPreps.load()!;
        expect(back.points.single.text, 'Headaches');
        expect(back.appointment, DateTime(2026, 12, 9));
        expect(back.inReport, isTrue);
        await withClock(Clock.fixed(now), AppointmentPreps.done);
        expect(AppointmentPreps.load(), isNull);
        expect(AppointmentPreps.defaultSince(), DateTime(2026, 12, 4));
        await Database.clearAllData();
        expect(AppointmentPreps.lastAppointment, isNull);
      },
    );
  });

  test('the doctor report starts with what to discuss', () {
    final text = ReportBuilder(translate: t, locale: 'en').build(
      chats: chats,
      checkIns: const [],
      options: ReportOptions(from: DateTime(2026, 11, 15), to: now),
      fallbackSummaries: const {},
      toDiscuss: const ['Headaches since November', 'Ask about my knee'],
    );
    final discuss = text.indexOf('TO DISCUSS');
    expect(discuss, greaterThan(0));
    expect(text, contains('1. Headaches since November\n2. Ask about my knee'));
    // Right after the header, before the rest.
    expect(text.substring(0, discuss).split('\n').length, lessThan(8));
  });
}
