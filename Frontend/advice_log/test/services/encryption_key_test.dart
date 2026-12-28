import 'dart:convert';
import 'dart:io';

import 'package:advice_log/services/database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  late Directory dir;
  late Box settings;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('key');
    Hive.init(dir.path);
    settings = await Hive.openBox('settings');
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<String?> failing() async => throw Exception('keychain locked');

  test('a new key goes to the keystore, never the plain box', () async {
    String? saved;
    final key = await Database.loadEncryptionKey(
      read: () async => saved,
      write: (v) async => saved = v,
      settings: settings,
      phone: true,
    );
    expect(base64Url.decode(saved!), key);
    expect(settings.isEmpty, isTrue);
  });

  test('on a phone a keystore that keeps failing stops the app', () async {
    var tries = 0;
    await expectLater(
      Database.loadEncryptionKey(
        read: () {
          tries++;
          return failing();
        },
        write: (_) async {},
        settings: settings,
        phone: true,
        retryAfter: Duration.zero,
      ),
      throwsStateError,
    );
    expect(tries, 3);
    // Nothing was written next to the data.
    expect(settings.isEmpty, isTrue);
  });

  test('on a phone a keystore hiccup is tried again', () async {
    var tries = 0;
    final stored = base64Url.encode(List.filled(32, 7));
    final key = await Database.loadEncryptionKey(
      read: () async {
        if (++tries == 1) throw Exception('busy');
        return stored;
      },
      write: (_) async {},
      settings: settings,
      phone: true,
      retryAfter: Duration.zero,
    );
    expect(key, List.filled(32, 7));
  });

  test('a key older versions kept in the plain box is still used', () async {
    await settings.put('encryptionKey', List.filled(32, 3));
    final key = await Database.loadEncryptionKey(
      read: failing,
      write: (_) async {},
      settings: settings,
      phone: true,
      retryAfter: Duration.zero,
    );
    expect(key, List.filled(32, 3));
  });

  test('desktop without secure storage falls back to the plain box', () async {
    final key = await Database.loadEncryptionKey(
      read: failing,
      write: (_) async {},
      settings: settings,
      phone: false,
    );
    expect(settings.get('encryptionKey'), key);
  });
}
