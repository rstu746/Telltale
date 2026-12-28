import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/journal_files.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

/// [Database.init] as on an iPhone, with a made-up Keychain and folders:
/// what happens to a journal with a damaged file, or a key gone astray.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  final keychain = <String, String>{};
  var keychainSilent = false;
  const keyName = 'healthbot_encryption_key';
  final otherKey = List.filled(32, 9);
  final locked = throwsA(isA<JournalLockedException>());

  File box(String name) => File('${root.path}/docs/$name.hive');

  setUp(() async {
    root = await Directory.systemTemp.createTemp('journal_init');
    Directory('${root.path}/docs').createSync();
    Directory('${root.path}/support').createSync();
    keychain.clear();
    keychainSilent = false;
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (c) async => c.method == 'getApplicationSupportDirectory'
          ? '${root.path}/support'
          : '${root.path}/docs',
    );
    m.setMockMethodCallHandler(
      const MethodChannel('healthlog/backup_exclusion'),
      (c) async => true,
    );
    m.setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (c) async {
        final a = c.arguments as Map;
        if (c.method == 'read') {
          return keychainSilent ? null : keychain[a['key']];
        }
        if (c.method == 'write') {
          keychain[a['key'] as String] = a['value'] as String;
        }
        return null;
      },
    );
  });

  tearDown(() async {
    await Hive.close();
    debugDefaultTargetPlatformOverride = null;
    await root.delete(recursive: true);
  });

  Future<void> add(int entries) async {
    for (var i = 0; i < entries; i++) {
      final c = await Database.createChat(title: 'Made up $i');
      await Database.createMessage(
        chatId: c.id,
        content: 'Made up line $i',
        isByUser: true,
      );
    }
  }

  /// A journal of five entries, closed.
  Future<void> journal() async {
    await Database.init();
    await add(5);
    await Database.setSetting('made up', true);
    await Hive.close();
  }

  int count() => Database.getAllChats().length;

  List<File> aside([String under = 'docs']) => [
    for (final f in Directory(
      '${root.path}/$under',
    ).listSync(recursive: true).whereType<File>())
      if (f.path.contains(JournalFiles.asidePrefix) ||
          f.path.contains(JournalFiles.damagedPrefix))
        f,
  ];

  for (final (what, bytes) in [
    ('torn', Uint8List.fromList([40, 0, 0])),
    ('zero-filled', Uint8List(64)),
  ]) {
    test('one $what file: the rest opens, a copy is kept', () async {
      await journal();
      box('check_ins').writeAsBytesSync(bytes);
      await Database.init();
      expect(count(), 5);
      expect(aside().single.readAsBytesSync(), bytes);
      // Mended now: the next start copies nothing.
      await add(1);
      await Hive.close();
      await Database.init();
      expect(count(), 6);
      expect(aside(), hasLength(1));
    });
  }

  test(
    'a copy of a damaged file goes after 30 days, an old journal never',
    () async {
      await journal();
      final start = DateTime(2027, 1, 1, 9);
      await withClock(Clock.fixed(start), () async {
        box('check_ins').writeAsBytesSync([40, 0, 0]);
        await Database.init();
      });
      final old = Directory('${root.path}/docs/old-journal-20260101-090000')
        ..createSync();
      File('${old.path}/chats.hive').writeAsBytesSync([1, 2, 3]);
      Future<void> restart(Duration later) async {
        await Hive.close();
        await withClock(Clock.fixed(start.add(later)), Database.init);
        expect(count(), 5);
      }

      await restart(const Duration(days: 29));
      expect(aside(), hasLength(2));
      await restart(const Duration(days: 32));
      expect(aside().single.path, startsWith(old.path));
      // A copy made today also goes with "Delete all health data".
      await Hive.close();
      box('check_ins').writeAsBytesSync([40, 0, 0]);
      await Database.init();
      expect(aside(), hasLength(2));
      Database.deletePutAsideJournals();
      expect(aside(), isEmpty);
    },
  );

  test('the only file is damaged: nothing is opened or changed', () async {
    await journal();
    for (final b in ['messages', 'check_ins', 'preferences']) {
      box(b).writeAsBytesSync(const []);
    }
    final bytes = box('chats').readAsBytesSync()..[20] ^= 1;
    box('chats').writeAsBytesSync(bytes);
    await expectLater(Database.init(), locked);
    expect(box('chats').readAsBytesSync(), bytes);
  });

  test('one file of another journal is not taken for a damaged one', () async {
    await journal();
    final own = box('chats').readAsBytesSync();
    final d = Directory('${root.path}/other')..createSync();
    await Database.initForTesting(d.path, key: otherKey);
    await add(3);
    await Hive.close();
    final foreign = File('${d.path}/chats.hive').readAsBytesSync();
    box('chats').writeAsBytesSync(foreign);
    await expectLater(Database.init(), locked);
    expect(box('chats').readAsBytesSync(), foreign);
    box('chats').writeAsBytesSync(own);
    await Hive.close();
    await Database.init();
    expect(count(), 5);
  });

  test('damage halfway: the whole file is kept beside it', () async {
    await journal();
    final bytes = box('chats').readAsBytesSync();
    final first = ByteData.sublistView(bytes).getUint32(0, Endian.little);
    bytes[first + 30] ^= 1;
    box('chats').writeAsBytesSync(bytes);
    await Database.init();
    expect(count(), 1);
    expect(aside().single.readAsBytesSync(), bytes);
    // Gone with everything else when the user asks for that.
    await SettingsRepository().clearHealthData();
    expect(aside(), isEmpty);
  });

  test('a plain key left behind never replaces the Keychain\'s', () async {
    await journal();
    final good = keychain[keyName];
    final settings = await Hive.openBox('settings', path: '${root.path}/docs');
    await settings.put('encryptionKey', otherKey);
    await Hive.close();
    keychainSilent = true;
    await expectLater(Database.init(), locked);
    await Hive.close();
    expect(keychain[keyName], good);
    keychainSilent = false;
    await Database.init();
    expect(count(), 5);
  });

  test('starting new twice: new entries are in the new journal', () async {
    await journal();
    keychain.clear();
    await expectLater(Database.init(), locked);
    // Opened, and then something failed before the app was there.
    await Database.putJournalAside();
    await Database.init();
    await Database.putJournalAside();
    await Database.init();
    await add(3);
    await Hive.close();
    await Database.init();
    expect(count(), 3);
  });

  test('imported health data of a journal put aside is not kept', () async {
    await Database.init();
    await add(1);
    await Database.saveDailyMetrics([
      DailyMetrics(day: '2026-01-01', steps: 5),
    ]);
    await Hive.close();
    keychain[keyName] = base64Url.encode(otherKey);
    await expectLater(Database.init(), locked);
    await Database.putJournalAside();
    await Database.init();
    expect(Database.getDailyMetrics(), isEmpty);
    expect(aside('support'), isEmpty);
  });
}
