import 'dart:io';

import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/backup_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

/// Entries and check-ins stored on 1-5 move to 0-10 once; a rating stays
/// with its own entry; levels typed in the chat land in the check-in.
void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_scale');
    await Database.initForTesting(dir.path);
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<void> reopen() async {
    await Hive.close();
    await Database.initForTesting(dir.path);
  }

  Future<String> seedOld() async {
    final chat = await Database.createChat(
      title: 'Back',
      createdAt: DateTime(2026, 11, 20, 9),
    );
    await Database.updateChat(
      chat.copyWith(domainId: 'pain', tag: 'Back pain', severity: 3),
    );
    await Database.saveCheckIn(
      CheckIn(
        day: '2026-11-20',
        mood: 2,
        energy: 3,
        timestamp: DateTime(2026, 11, 20, 21),
      ),
    );
    return chat.id;
  }

  test('1-5 data is doubled once, as every screen showed it', () async {
    final id = await seedOld();
    // Data from before the change: the flag is not there yet.
    await Database.setSetting('scaleVersion', null);
    await reopen();
    expect(Database.getChatById(id)!.severity, 6);
    final checkIn = Database.getCheckInForDay(DateTime(2026, 11, 20))!;
    expect((checkIn.mood, checkIn.energy), (4, 6));

    // Opening the app again changes nothing.
    await reopen();
    expect(Database.getChatById(id)!.severity, 6);
    expect(Database.getCheckInForDay(DateTime(2026, 11, 20))!.mood, 4);
  });

  test('new data is never doubled, also after clearing everything', () async {
    await Database.clearAllData(includeSettings: true);
    final id = await seedOld();
    await reopen();
    expect(Database.getChatById(id)!.severity, 3);
    expect(Database.getCheckInForDay(DateTime(2026, 11, 20))!.mood, 2);
  });

  test('a backup keeps ratings and levels as they are', () async {
    final id = await seedOld();
    await Database.saveCheckIn(
      CheckIn(
        day: '2026-11-21',
        mood: 7,
        energy: 1,
        sleep: 5,
        timestamp: DateTime(2026, 11, 21, 21),
      ),
    );
    final backups = BackupService(iterations: 1000);
    final bytes = await backups.createBackup('pw');
    await Database.clearAllData();
    await backups.restore(bytes, 'pw');
    expect(Database.getChatById(id)!.severity, 3);
    final c = Database.getCheckInForDay(DateTime(2026, 11, 21))!;
    expect((c.mood, c.energy, c.sleep), (7, 1, 5));
  });

  group('in the chat', () {
    late ChatRepository repo;
    setUp(() {
      repo = ChatRepository(
        AssistantService(engine: () => null),
        SettingsRepository(),
      );
    });

    test('"energie 1/10" is today\'s energy, not a severity', () async {
      final r = await repo.sendMessage(
        content: 'energie 1/10, hoofdpijn 6/10',
        languageCode: 'nl',
      );
      expect(r.chat.chat.severity, 6);
      final today = CheckInRepository().getToday()!;
      expect(today.energy, 1);
      expect(today.mood, isNull);

      await repo.sendMessage(content: 'Mood 7/10 now', languageCode: 'en');
      final later = CheckInRepository().getToday()!;
      // The energy of earlier today stays.
      expect((later.energy, later.mood), (1, 7));
    });

    test('a rating in an update is never copied to the earlier day', () async {
      final first = await repo.sendMessage(
        content: 'Lower back pain, 3/10',
        languageCode: 'en',
      );
      expect(first.chat.chat.severity, 3);
      final chat = Database.getChatById(first.chat.chat.id)!;
      await Database.updateChat(
        chat.copyWith(
          createdAt: DateTime.now().subtract(const Duration(days: 1)),
        ),
      );
      final update = await repo.sendMessage(
        content: 'lower back still sore today, 4/10',
        languageCode: 'en',
      );
      expect(update.chat.chat.continuesId, chat.id);
      // Dev's 3/10 stays 3/10: shown as 4/10 before.
      expect(Database.getChatById(chat.id)!.severity, 3);
    });
  });
}
