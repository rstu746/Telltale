import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:advice_log/services/backup_password.dart';
import 'package:advice_log/services/backup_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

/// A backup file in the app's layout around any [json], so tests can make
/// files that decrypt but hold bad content.
Future<Uint8List> seal(
  Object json,
  String password, {
  int rounds = 1000,
}) async {
  final salt = List<int>.generate(16, (i) => i);
  final key = await Pbkdf2.hmacSha256(
    iterations: rounds,
    bits: 256,
  ).deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);
  final box = await AesGcm.with256bits().encrypt(
    gzip.encode(utf8.encode(jsonEncode(json))),
    secretKey: key,
  );
  return Uint8List.fromList([
    ...'HLBK'.codeUnits,
    1,
    ...(ByteData(4)..setUint32(0, rounds)).buffer.asUint8List(),
    ...salt,
    ...box.nonce,
    ...box.mac.bytes,
    ...box.cipherText,
  ]);
}

Matcher refused(String reason) =>
    throwsA(isA<BackupException>().having((e) => e.reason, 'reason', reason));

void main() {
  group('restore', () {
    late Directory dir;
    final backups = BackupService(iterations: 1000);

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('healthlog_hardening');
      await Database.initForTesting(dir.path);
      final chat = await Database.createChat(
        title: 'Sore knee',
        createdAt: DateTime(2026, 12, 1, 9),
      );
      await Database.createMessage(
        chatId: chat.id,
        content: 'Knee sore after the run',
        isByUser: true,
        timestamp: DateTime(2026, 12, 1, 9),
      );
      await Database.setSetting('profile', {'name': 'Sam'});
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    void expectJournalUntouched() {
      final chats = Database.getAllChats();
      expect(chats.map((c) => c.title), ['Sore knee']);
      expect(
        Database.getMessagesForChat(chats.single.id).map((m) => m.content),
        ['Knee sore after the run'],
      );
      expect(Database.getSetting<Map>('profile'), {'name': 'Sam'});
    }

    test(
      'a file that decrypts but holds a bad entry changes nothing',
      () async {
        // One good chat and one with a bad date: nothing may be written.
        Map<String, Object?> journal({required bool broken}) => {
          'app': 'Health Log',
          'version': 1,
          'scale': Database.scaleVersion,
          'created': '2026-12-13T09:00:00.000',
          'chats': [
            {
              'id': 'new-1',
              'title': 'From the backup',
              'createdAt': '2026-12-10T09:00:00.000',
              'messages': [
                {
                  'content': 'fine',
                  'isByUser': true,
                  'timestamp': '2026-12-10T09:00:00.000',
                },
              ],
            },
            if (broken)
              {
                'id': 'new-2',
                'title': 'Broken',
                'createdAt': '2026-12-11T09:00:00.000',
                'messages': [
                  {
                    'content': 'bad',
                    'isByUser': true,
                    'timestamp': 'not-a-date',
                  },
                ],
              },
          ],
          'checkIns': <Object>[],
          'dailyMetrics': <Object>[],
          'preferences': {
            'profile': {'name': 'Someone else'},
          },
        };

        await expectLater(
          backups.restore(
            await seal(journal(broken: true), 'correct horse'),
            'correct horse',
          ),
          refused('format'),
        );
        expectJournalUntouched();

        // Without the bad entry the same file restores: the refusal above
        // came from the entry, not from the file itself.
        await backups.restore(
          await seal(journal(broken: false), 'correct horse'),
          'correct horse',
        );
        expect(Database.getAllChats().map((c) => c.title), ['From the backup']);
      },
    );

    test(
      'a file with missing sections or wrong types changes nothing',
      () async {
        for (final json in <Object>[
          {'chats': 'not a list'},
          {'chats': <Object>[], 'checkIns': <Object>[]},
          [1, 2, 3],
          'just text',
        ]) {
          await expectLater(
            backups.restore(await seal(json, 'pw'), 'pw'),
            refused('format'),
          );
        }
        expectJournalUntouched();
      },
    );

    test('a real backup still restores after the checks', () async {
      final file = await backups.createBackup('correct horse');
      await Database.clearAllData();
      final summary = await backups.restore(file, 'correct horse');
      expect(summary.entries, 1);
      expectJournalUntouched();
    });
  });

  group('file header', () {
    // The app's own settings: 600,000 rounds, at least 100,000 accepted.
    final app = BackupService();

    test('new backups use 600,000 rounds', () {
      expect(BackupService.defaultIterations, 600000);
      expect(app.iterations, 600000);
    });

    test(
      'a round count outside 100,000–5,000,000 is refused at once',
      () async {
        for (final rounds in [0, 1000, 99999, 5000001, 0xFFFFFFFF]) {
          final header = Uint8List(53 + 16);
          header.setAll(0, 'HLBK'.codeUnits);
          header[4] = 1;
          ByteData.sublistView(header, 5, 9).setUint32(0, rounds);
          final watch = Stopwatch()..start();
          await expectLater(app.inspect(header, 'pw'), refused('format'));
          // Refused before deriving a key (600,000 rounds take seconds).
          expect(watch.elapsedMilliseconds, lessThan(500));
        }
      },
    );

    test('a file over the size limit is refused before decrypting', () async {
      final big = Uint8List(BackupService.maxFileBytes + 1);
      big.setAll(0, 'HLBK'.codeUnits);
      big[4] = 1;
      ByteData.sublistView(big, 5, 9).setUint32(0, 600000);
      final watch = Stopwatch()..start();
      await expectLater(app.inspect(big, 'pw'), refused('format'));
      expect(watch.elapsedMilliseconds, lessThan(500));
    });

    test('unpacking stops at the limit', () {
      final zipped = gzip.encode(List<int>.filled(300 * 1024, 0x41));
      expect(BackupService.unzipCapped(zipped), hasLength(300 * 1024));
      expect(
        () => BackupService.unzipCapped(zipped, limit: 100 * 1024),
        refused('format'),
      );
      expect(() => BackupService.unzipCapped([1, 2, 3, 4]), refused('format'));
    });
  });

  group('backup password', () {
    test('needs at least 10 characters', () {
      expect(BackupPassword.problem('short'), 'backup.password_short');
      expect(BackupPassword.problem('nine char'), 'backup.password_short');
    });

    test('refuses passwords that are easy to guess', () {
      for (final weak in [
        'aaaaaaaaaa',
        '1212121212',
        'abcabcabcabc',
        '1234567890',
        'abcdefghij',
        '9876543210',
        'mypassword2024',
        'Telltale2026!',
        'qwertyuiop',
        'wachtwoord12',
      ]) {
        expect(
          BackupPassword.problem(weak),
          'backup.password_weak',
          reason: weak,
        );
      }
    });

    test('accepts a short sentence', () {
      for (final good in [
        'green kettle on sunday',
        'Fiets naar de markt',
        'm0rning-walk-dog',
      ]) {
        expect(BackupPassword.problem(good), isNull, reason: good);
      }
    });
  });
}
