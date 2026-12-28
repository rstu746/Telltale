import 'dart:io';

import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/journal_files.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

/// A journal is never opened, cut off or overwritten with a key that isn't
/// its own, and no new key is made while one is there.
void main() {
  late Directory dir;
  final own = List<int>.generate(32, (i) => i);
  final other = List<int>.generate(32, (i) => 200 - i);

  setUp(() async => dir = await Directory.systemTemp.createTemp('journal'));
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<void> write() async {
    await Database.initForTesting(dir.path, key: own);
    for (var i = 0; i < 5; i++) {
      final c = await Database.createChat(title: 'Made up headache $i');
      await Database.createMessage(
        chatId: c.id,
        content: 'Made up line $i',
        isByUser: true,
      );
    }
    await Hive.close();
  }

  Map<String, List<int>> files() => {
    for (final f in dir.listSync().whereType<File>())
      // The key box and the imported health data are not the journal.
      if (f.path.endsWith('.hive') &&
          !f.path.endsWith('settings.hive') &&
          !f.path.endsWith('daily_metrics.hive'))
        f.path.split('/').last: f.readAsBytesSync(),
  };

  test('another key leaves every file as it was', () async {
    await write();
    final before = files();
    expect(before.keys, containsAll(['chats.hive', 'messages.hive']));
    await expectLater(
      Database.initForTesting(dir.path, key: other),
      throwsA(isA<JournalLockedException>()),
    );
    await Hive.close();
    expect(files(), before);
    await Database.initForTesting(dir.path, key: own);
    expect(Database.getAllChats(), hasLength(5));
  });

  test('no key: none is made, and nothing is written', () async {
    await write();
    Hive.init(dir.path);
    final settings = await Hive.openBox('settings');
    for (final phone in [true, false]) {
      var reads = 0;
      await expectLater(
        Database.loadEncryptionKey(
          read: () async {
            reads++;
            return null;
          },
          write: (_) async => fail('a new key was made'),
          settings: settings,
          phone: phone,
          journalExists: true,
          retryAfter: Duration.zero,
        ),
        throwsA(isA<JournalLockedException>()),
      );
      // A phone's keystore is asked again first: it may be a hiccup.
      expect(reads, phone ? 3 : 1);
    }
    expect(settings.isEmpty, isTrue);
  });

  test('a journal whose keystore fails can be tried again later', () async {
    Hive.init(dir.path);
    final settings = await Hive.openBox('settings');
    await expectLater(
      Database.loadEncryptionKey(
        read: () async => throw Exception('locked'),
        write: (_) async {},
        settings: settings,
        phone: true,
        journalExists: true,
        retryAfter: Duration.zero,
      ),
      throwsStateError,
    );
  });

  test('the plain box still has the key when the keystore has another one '
      'from an earlier install', () async {
    Hive.init(dir.path);
    final settings = await Hive.openBox('settings');
    await settings.put('encryptionKey', own);
    final key = await Database.loadEncryptionKey(
      read: () async => 'yMfGxcTDwsHAv769vLu6ubi3trW0s7KxsK-urayrqqk=',
      write: (_) async => fail('the stored key was replaced'),
      settings: settings,
      phone: true,
      journalExists: true,
      opens: (k) => k.first == own.first,
    );
    expect(key, own);
  });

  test('a new journal keeps the old files, which their key opens', () async {
    await write();
    final before = files();
    await expectLater(
      Database.initForTesting(dir.path, key: other),
      throwsA(isA<JournalLockedException>()),
    );
    await Database.putJournalAside();
    await Database.initForTesting(dir.path, key: other);
    expect(Database.getAllChats(), isEmpty);
    await Database.createChat(title: 'Made up new entry');
    await Hive.close();

    final aside = dir.listSync().whereType<Directory>().single;
    expect(aside.path, contains(JournalFiles.asidePrefix));
    for (final MapEntry(:key, :value) in before.entries) {
      expect(File('${aside.path}/$key').readAsBytesSync(), value, reason: key);
    }
    await Database.initForTesting(aside.path, key: own);
    expect(Database.getAllChats(), hasLength(5));
    await Hive.close();
    await Database.initForTesting(dir.path, key: other);
    expect(Database.getAllChats(), hasLength(1));
    // Only "Delete all health data" takes the old files too.
    Database.deletePutAsideJournals();
    expect(aside.existsSync(), isFalse);
  });

  test('a first launch has no files and opens with any key', () async {
    await Database.initForTesting(dir.path, key: other);
    await Hive.close();
    await Database.initForTesting(dir.path, key: other);
    expect(Database.getAllChats(), isEmpty);
  });
}
