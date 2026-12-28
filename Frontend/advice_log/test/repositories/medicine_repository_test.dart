import 'dart:io';

import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';

String _t(String key, {Map<String, String>? args}) => args == null
    ? key
    : '$key(${args.entries.map((e) => '${e.key}=${e.value}').join(',')})';

void main() {
  late Directory dir;
  final repo = MedicineRepository();
  final now = DateTime(2026, 12, 4, 21);

  setUpAll(() => initializeDateFormatting('en'));
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('medicines');
    await Database.initForTesting(dir.path);
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Medicine med(
    String id,
    String name, {
    MedicineKind kind = MedicineKind.asNeeded,
    List<String> times = const [],
    DateTime? added,
  }) => Medicine(
    id: id,
    name: name,
    dose: '500 mg',
    kind: kind,
    times: times,
    added: added ?? DateTime(2026, 11, 1),
  );

  test('logging doses never warns or counts against a limit', () async {
    await withClock(Clock.fixed(now), () async {
      final para = med('p', 'Paracetamol');
      await repo.save(para);
      for (final h in [20, 14, 9, 5, 1]) {
        await repo.take(para, at: now.subtract(Duration(hours: h)));
      }
      // Five doses logged as they were: a journal, not a dose check.
      expect(repo.doses().where((d) => d.medicineId == 'p'), hasLength(5));
    });
  });

  test('planned doses today, and taken against planned', () async {
    await withClock(Clock.fixed(now), () async {
      final aml = med(
        'a',
        'Amlodipine',
        kind: MedicineKind.scheduled,
        times: const ['08:00'],
        added: DateTime(2026, 12, 1),
      );
      await repo.save(aml);
      for (final day in [1, 2, 4]) {
        await repo.take(aml, slot: '08:00', at: DateTime(2026, 12, day, 8, 5));
      }
      final today = repo.planned();
      expect(today.single.taken, isNotNull);
      final use = repo.use(DateTime(2026, 11, 20), now).single;
      expect(use.planned, 4);
      expect(use.takenPlanned, 3);

      final text = ReportBuilder(translate: _t, locale: 'en').build(
        chats: const [],
        checkIns: const [],
        options: ReportOptions(from: DateTime(2026, 11, 20), to: now),
        fallbackSummaries: const {},
        generatedAt: now,
        medicines: repo.use(DateTime(2026, 11, 20), now),
      );
      expect(text, contains('GP.MEDICINES'));
      expect(
        text,
        contains(
          '- gp.regular: Amlodipine 500 mg: '
          'medicines.report_every_day(times=08:00), '
          'medicines.report_taken(taken=3,planned=4,date=1 Dec 2026)',
        ),
      );
    });
  });

  test(
    'counted from the day it was added, not the start of the period',
    () async {
      await withClock(Clock.fixed(now), () async {
        // Added three days ago: 3 planned mornings, not 30.
        final aml = med(
          'a',
          'Amlodipine',
          kind: MedicineKind.scheduled,
          times: const ['08:00'],
          added: DateTime(2026, 12, 2, 15),
        );
        await repo.save(aml);
        await repo.take(aml, slot: '08:00', at: DateTime(2026, 12, 3, 8, 10));
        final use = repo.use(DateTime(2026, 11, 5), now).single;
        expect(use.countedFrom, DateTime(2026, 12, 2));
        expect(use.planned, 3);
        expect(use.takenPlanned, 1);
      });
    },
  );

  test('a planned dose past its window is not marked; marked late', () async {
    await withClock(Clock.fixed(now), () async {
      final aml = med(
        'a',
        'Amlodipine',
        kind: MedicineKind.scheduled,
        times: const ['08:00', '20:00'],
        added: DateTime(2026, 12, 1),
      );
      await repo.save(aml);
      // 21:00: the evening dose is within its 3-hour window, the morning
      // dose is past it.
      final today = repo.planned();
      expect(today.first.notMarked(now), isTrue);
      expect(today.last.notMarked(now), isFalse);
      expect(
        today.last.notMarked(now.add(MedicineRepository.doseWindow)),
        isTrue,
      );
      final missed = repo.notMarked(DateTime(2026, 12, 1), now, now: now);
      // 1-3 Dec both doses, 4 Dec the morning only; newest first.
      expect(missed.length, 7);
      expect(missed.first.on(missed.first.day!), DateTime(2026, 12, 4, 8));
      // Never before the medicine was added.
      expect(
        repo.notMarked(
          DateTime(2026, 11, 20),
          DateTime(2026, 11, 30),
          now: now,
        ),
        isEmpty,
      );

      final late = await repo.takeLate(missed.last);
      expect(late.at, DateTime(2026, 12, 1, 8));
      expect(late.slot, '08:00');
      expect(repo.notMarked(DateTime(2026, 12, 1), now, now: now).length, 6);
    });
  });

  test('last dose of a when-needed medicine', () async {
    await withClock(Clock.fixed(now), () async {
      final para = med('p', 'Paracetamol');
      final lemsip = med('l', 'Lemsip Max');
      for (final m in [para, lemsip]) {
        await repo.save(m);
      }
      expect(repo.recentUse(para, now: now), isNull);
      await repo.take(para, at: now.subtract(const Duration(hours: 10)));
      await repo.take(para, at: now.subtract(const Duration(hours: 2)));
      await repo.take(lemsip, at: now.subtract(const Duration(hours: 1)));
      // Only this medicine's own doses.
      expect(
        repo.recentUse(para, now: now)!.last,
        now.subtract(const Duration(hours: 2)),
      );
    });
  });

  test('deleted with the health data', () async {
    await repo.save(med('p', 'Paracetamol'));
    await repo.take(repo.all().single);
    await Database.clearAllData();
    expect(repo.all(), isEmpty);
    expect(repo.doses(), isEmpty);
  });
}
