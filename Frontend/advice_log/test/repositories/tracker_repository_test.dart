import 'dart:io';

import 'package:advice_log/services/access.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/services/backup_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/report_focus.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

/// Own trackers: storage, one-tap logging, backup, export, delete, and
/// what the free version keeps.
void main() {
  late Directory dir;
  final repo = TrackerRepository();
  final now = DateTime(2026, 12, 5, 9);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('trackers');
    await Database.initForTesting(dir.path);
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Tracker tracker(String id, TrackerKind kind, {String unit = ''}) => Tracker(
    id: id,
    name: 'Tracker $id',
    kind: kind,
    icon: 'pill',
    unit: unit,
    added: DateTime(2026, 11, 1),
  );

  test('a tracker is saved, changed and read back', () async {
    await repo.save(tracker('a', TrackerKind.number, unit: 'kg'));
    await repo.save(tracker('b', TrackerKind.yesNo));
    await repo.save(repo.byId('a')!.copyWith(name: 'Weight'));
    final all = repo.all();
    expect(all.map((t) => t.id), ['a', 'b']);
    expect(all.first.name, 'Weight');
    expect(all.first.kind, TrackerKind.number);
    expect(all.first.unit, 'kg');
    expect(all.first.icon, 'pill');
    expect(all.last.kind, TrackerKind.yesNo);
  });

  test('a count goes up and down with one tap, never below 0', () async {
    await withClock(Clock.fixed(now), () async {
      final t = tracker('c', TrackerKind.count);
      await repo.save(t);
      expect(await repo.addCount(t, 1), 1);
      expect(await repo.addCount(t, 1), 2);
      expect(repo.valueOn('c'), 2);
      expect(await repo.addCount(t, -1), 1);
      expect(await repo.addCount(t, -1), 0);
      // Back at 0: the day is not noted at all.
      expect(repo.valueOn('c'), isNull);
      expect(repo.values(trackerId: 'c'), isEmpty);
      expect(await repo.addCount(t, -1), 0);
      // Yesterday is its own day.
      await repo.addCount(t, 3, day: DateTime(2026, 12, 4));
      expect(repo.valueOn('c', day: DateTime(2026, 12, 4, 23)), 3);
      expect(repo.valueOn('c'), isNull);
    });
  });

  test('yes/no toggles; a score replaces the day', () async {
    await withClock(Clock.fixed(now), () async {
      final m = tracker('m', TrackerKind.yesNo);
      expect(await repo.toggle(m), isTrue);
      expect(repo.valueOn('m'), 1);
      expect(await repo.toggle(m), isFalse);
      expect(repo.valueOn('m'), isNull);

      await repo.setValue('s', 6);
      await repo.setValue('s', 8);
      expect(repo.values(trackerId: 's').single.value, 8);
      await repo.setValue('s', null);
      expect(repo.values(trackerId: 's'), isEmpty);
    });
  });

  test('values in a period, oldest first', () async {
    for (final d in [3, 1, 2, 20]) {
      await repo.setValue('x', d.toDouble(), day: DateTime(2026, 11, d));
    }
    final got = repo.valuesIn(
      'x',
      DateTime(2026, 11, 1),
      DateTime(2026, 11, 3),
    );
    expect(got.map((v) => v.day), ['2026-11-01', '2026-11-02', '2026-11-03']);
  });

  test('deleting a tracker deletes what was noted for it', () async {
    await repo.save(tracker('a', TrackerKind.count));
    await repo.save(tracker('b', TrackerKind.count));
    await repo.setValue('a', 2, day: now);
    await repo.setValue('b', 1, day: now);
    await repo.delete('a');
    expect(repo.all().map((t) => t.id), ['b']);
    expect(repo.values().map((v) => v.trackerId), ['b']);
  });

  test('blood pressure, pulse, glucose and temperature are readings', () {
    expect(
      TrackerRepository.readingFor('Blood pressure'),
      ReadingKind.bloodPressure,
    );
    expect(
      TrackerRepository.readingFor('bloeddruk'),
      ReadingKind.bloodPressure,
    );
    expect(TrackerRepository.readingFor('Blood sugar'), ReadingKind.glucose);
    expect(TrackerRepository.readingFor('Hartslag'), ReadingKind.pulse);
    expect(
      TrackerRepository.readingFor('Temperature'),
      ReadingKind.temperature,
    );
    expect(TrackerRepository.readingFor('Coffee'), isNull);
    expect(TrackerRepository.readingFor('Weight'), isNull);
    expect(TrackerRepository.readingFor('Painkillers'), isNull);
  });

  test('backup and restore keep trackers and focus reports', () async {
    await repo.save(tracker('a', TrackerKind.score));
    await repo.setValue('a', 7, day: now);
    await ReportFocuses.save(
      const ReportFocus(
        id: 'f',
        name: 'For the physio',
        keys: ['body:back'],
        labels: ['Back pain'],
      ),
    );
    final backups = BackupService(iterations: 1000);
    final bytes = await backups.createBackup('secret');
    await Database.clearAllData();
    expect(repo.all(), isEmpty);
    expect(repo.values(), isEmpty);
    expect(ReportFocuses.all(), isEmpty);

    await backups.restore(bytes, 'secret');
    expect(repo.byId('a')!.kind, TrackerKind.score);
    expect(repo.valueOn('a', day: now), 7);
    expect(ReportFocuses.all().single.name, 'For the physio');
  });

  test('the CSV export has the trackers, only when there are some', () async {
    final backups = BackupService(iterations: 1000);
    expect(backups.exportCsv().keys, isNot(contains('trackers.csv')));
    await repo.save(
      Tracker(
        id: 'm',
        name: 'Migraine day',
        kind: TrackerKind.yesNo,
        added: DateTime(2026, 11, 1),
      ),
    );
    await repo.save(
      Tracker(
        id: 'w',
        name: 'Weight',
        kind: TrackerKind.number,
        unit: 'kg',
        added: DateTime(2026, 11, 1),
      ),
    );
    await repo.setValue('m', 1, day: DateTime(2026, 12, 1));
    await repo.setValue('w', 71.5, day: DateTime(2026, 12, 2));
    final lines = backups.exportCsv()['trackers.csv']!.trim().split('\r\n');
    expect(lines, [
      'date,tracker,kind,value,unit',
      '2026-12-01,Migraine day,yes/no,yes,',
      '2026-12-02,Weight,number,71.5,kg',
    ]);
  });

  group('access', () {
    tearDown(() async {
      if (getIt.isRegistered<PlusService>()) {
        await getIt.unregister<PlusService>();
      }
    });

    void access(bool has) {
      if (getIt.isRegistered<PlusService>()) getIt.unregister<PlusService>();
      getIt.registerSingleton(PlusService(_NoStore(), forced: has));
    }

    test('no tracker limit; after the trial the trackers stay readable and '
        'exportable', () async {
      access(true);
      for (var i = 0; i < 5; i++) {
        await repo.save(tracker('t$i', TrackerKind.yesNo));
      }
      await repo.setValue('t0', 1, day: DateTime(2026, 12, 1));
      expect(repo.all(), hasLength(5));
      access(false);
      expect(Access.has, isFalse);
      expect(repo.all(), hasLength(5));
      expect(
        BackupService(iterations: 1000).exportCsv().containsKey('trackers.csv'),
        isTrue,
      );
    });
  });
}

class _NoStore implements StoreGateway {
  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<List<PlusOffer>> offers() async => const [];

  @override
  Future<void> buy(PlusOffer offer) async {}

  @override
  Future<void> restore() async {}

  @override
  Stream<List<StoreEvent>> get events => const Stream.empty();
}
