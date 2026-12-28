import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/services/backup_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  late Directory dir;
  // Few rounds keep the tests fast; the app uses 600,000.
  final backups = BackupService(iterations: 1000);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_backup');
    await Database.initForTesting(dir.path);
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<void> seed() async {
    final chat = await Database.createChat(
      title: 'Throbbing headache',
      createdAt: DateTime(2026, 11, 23, 14, 5),
    );
    await Database.updateChat(
      chat.copyWith(
        domainId: 'headache',
        tag: 'Headache',
        severity: 3,
        symptoms: ['throbbing', 'nausea'],
      ),
    );
    await Database.createMessage(
      chatId: chat.id,
      content: 'Headache since lunch, "pounding", 6/10',
      isByUser: true,
      timestamp: DateTime(2026, 11, 23, 14, 5),
    );
    await Database.createMessage(
      chatId: chat.id,
      content: 'Sorry about the headache.',
      isByUser: false,
      timestamp: DateTime(2026, 11, 23, 14, 6),
    );
    await Database.saveCheckIn(
      CheckIn(
        day: '2026-11-23',
        mood: 3,
        energy: 2,
        timestamp: DateTime(2026, 11, 23, 20),
      ),
    );
    await Database.saveDailyMetrics([
      DailyMetrics(
        day: '2026-11-23',
        steps: 6400,
        sleepMinutes: 380,
        restingHeartRate: 58,
        workouts: const ['RUNNING:30'],
        sources: const ['Garmin Connect'],
      ),
    ]);
    await Database.setSetting('profile', {'name': 'Sam'});
    await Database.setSetting('appLockEnabled', true);
  }

  test('a backup restores the whole journal', () async {
    await seed();
    // Exercise and the training plan travel too; the old "things to
    // watch" list does not come back.
    await Database.setSetting('watchList', [
      {'id': 'asthma', 'noted': '2026-11-20T10:00:00.000'},
    ]);
    await Database.setSetting('trainingPlan', [
      {'id': 'g', 'activity': 'run', 'perWeek': 3},
    ]);
    final bytes = await backups.createBackup('correct horse');
    // Nothing readable in the file.
    expect(
      latin1.decode(bytes, allowInvalid: true),
      isNot(contains('Headache')),
    );

    await Database.clearAllData(includeSettings: true);
    expect(Database.getAllChats(), isEmpty);

    final summary = await backups.restore(bytes, 'correct horse');
    expect(Database.getSetting<List>('watchList'), isNull);
    expect(Database.getSetting<List>('trainingPlan'), hasLength(1));
    expect(summary.entries, 1);
    expect(summary.checkIns, 1);
    expect(summary.healthDays, 1);

    final chat = Database.getAllChats().single;
    expect(chat.title, 'Throbbing headache');
    expect(chat.tag, 'Headache');
    expect(chat.severity, 3);
    expect(chat.symptoms, ['throbbing', 'nausea']);
    final messages = Database.getMessagesForChat(chat.id);
    expect(messages.map((m) => m.isByUser), [true, false]);
    expect(messages.first.content, 'Headache since lunch, "pounding", 6/10');
    expect(Database.getAllCheckIns().single.energy, 2);
    final day = Database.getDailyMetrics().single;
    expect(day.steps, 6400);
    expect(day.restingHeartRate, 58);
    expect(day.workouts, ['RUNNING:30']);
    expect(Database.getSetting<Map>('profile')?['name'], 'Sam');
    // Device-specific settings are not carried over.
    expect(Database.getSetting<bool>('appLockEnabled'), isNull);
  });

  test('a wrong password or another file is refused', () async {
    await seed();
    final bytes = await backups.createBackup('correct horse');
    await expectLater(
      backups.inspect(bytes, 'wrong'),
      throwsA(
        isA<BackupException>().having((e) => e.reason, 'reason', 'password'),
      ),
    );
    await expectLater(
      backups.inspect(Uint8List.fromList(utf8.encode('hello world')), 'x'),
      throwsA(
        isA<BackupException>().having((e) => e.reason, 'reason', 'format'),
      ),
    );
    // A failed restore leaves the data alone.
    await expectLater(
      backups.restore(bytes, 'wrong'),
      throwsA(isA<BackupException>()),
    );
    expect(Database.getAllChats(), hasLength(1));
  });

  test('CSV export quotes text and defuses formulas', () async {
    await seed();
    final chat = Database.getAllChats().single;
    await Database.updateChat(chat.copyWith(title: '=HYPERLINK("x")'));
    final files = backups.exportCsv();
    expect(files.keys, ['entries.csv', 'check-ins.csv', 'device-data.csv']);
    final entries = files['entries.csv']!.split('\r\n');
    expect(entries.first, startsWith('date,time,title,category'));
    expect(
      entries[1],
      startsWith(
        '2026-11-23,14:05,"\'=HYPERLINK(""x"")",headache,Headache,,6,',
      ),
    );
    expect(entries[1], contains('"Headache since lunch, ""pounding"", 6/10"'));
    expect(files['device-data.csv'], contains('2026-11-23,6400,'));
  });
}
