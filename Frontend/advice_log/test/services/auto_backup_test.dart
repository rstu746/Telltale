import 'dart:typed_data';

import 'package:advice_log/services/auto_backup_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// A folder in memory, like iCloud Drive or Google Drive would be.
class MemoryFolder implements BackupFolder {
  final files = <String, Uint8List>{};
  String? failWith;
  bool failList = false;

  @override
  bool get available => true;

  @override
  Future<PickedFolder?> pick() async =>
      const PickedFolder('id', 'iCloud Drive');

  @override
  Future<List<String>> list(String folder) async {
    if (failList) throw const BackupFolderException('write_failed');
    return files.keys.toList();
  }

  @override
  Future<void> write(String folder, String name, Uint8List bytes) async {
    if (failWith != null) throw BackupFolderException(failWith!);
    files[name] = bytes;
  }

  @override
  Future<void> delete(String folder, String name) async => files.remove(name);
}

class MemorySecrets implements SecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String? value) async =>
      value == null ? values.remove(key) : values[key] = value;
}

void main() {
  late MemoryFolder folder;
  late MemorySecrets secrets;
  late Map<String, Object?> settings;
  late List<String> passwordsUsed;
  late bool hasData;

  AutoBackupService make() => AutoBackupService(
    folder: folder,
    secrets: secrets,
    create: (password) async {
      passwordsUsed.add(password);
      return Uint8List.fromList([1, 2, 3]);
    },
    hasData: () => hasData,
    readSetting: (k) => settings[k],
    writeSetting: (k, v) async => settings[k] = v,
  );

  setUp(() {
    folder = MemoryFolder();
    secrets = MemorySecrets();
    settings = {};
    passwordsUsed = [];
    hasData = true;
  });

  final day1 = DateTime(2026, 12, 13, 9);

  test('off by default: nothing is due and nothing is written', () async {
    final service = make();
    expect(service.status().on, isFalse);
    expect(service.isDue(day1), isFalse);
    expect(await service.runIfDue(now: day1), AutoBackupResult.notDue);
    expect(await service.backUpNow(now: day1), AutoBackupResult.off);
    expect(folder.files, isEmpty);
  });

  test('turning on saves the password and makes the first copy', () async {
    final service = make();
    final result = await service.turnOn(
      const PickedFolder('id', 'iCloud Drive'),
      'correct horse',
    );
    expect(result, AutoBackupResult.done);
    expect(secrets.values[AutoBackupService.passwordKey], 'correct horse');
    expect(passwordsUsed, ['correct horse']);
    expect(folder.files.keys, [AutoBackupService.fileName(DateTime.now())]);
    final status = service.status();
    expect(status.on, isTrue);
    expect(status.folderName, 'iCloud Drive');
    expect(status.lastAt, isNotNull);
    expect(status.error, isNull);
  });

  test('a copy is due once a day', () async {
    final service = make();
    await service.turnOn(const PickedFolder('id', 'Drive'), 'password1');
    await service.backUpNow(now: day1);
    expect(service.isDue(day1.add(const Duration(hours: 23))), isFalse);
    expect(
      await service.runIfDue(now: day1.add(const Duration(hours: 23))),
      AutoBackupResult.notDue,
    );
    expect(service.isDue(day1.add(const Duration(hours: 24))), isTrue);
    expect(
      await service.runIfDue(now: day1.add(const Duration(days: 1))),
      AutoBackupResult.done,
    );
    expect(folder.files.keys, contains('telltale-auto-2026-12-14.hlbackup'));
  });

  test('keeps the newest 5 copies and never touches other files', () async {
    final service = make();
    await service.turnOn(const PickedFolder('id', 'Drive'), 'password1');
    folder.files.clear();
    folder.files['telltale-backup-2026-01-01.hlbackup'] = Uint8List(1);
    folder.files['notes.txt'] = Uint8List(1);
    for (var i = 0; i < 8; i++) {
      await service.backUpNow(now: day1.add(Duration(days: i)));
    }
    final ours =
        folder.files.keys
            .where((n) => n.startsWith(AutoBackupService.prefix))
            .toList()
          ..sort();
    expect(ours, [
      'telltale-auto-2026-12-16.hlbackup',
      'telltale-auto-2026-12-17.hlbackup',
      'telltale-auto-2026-12-18.hlbackup',
      'telltale-auto-2026-12-19.hlbackup',
      'telltale-auto-2026-12-20.hlbackup',
    ]);
    expect(folder.files, contains('telltale-backup-2026-01-01.hlbackup'));
    expect(folder.files, contains('notes.txt'));
  });

  test('a second copy on the same day replaces that day\'s file', () async {
    final service = make();
    await service.turnOn(const PickedFolder('id', 'Drive'), 'password1');
    folder.files.clear();
    await service.backUpNow(now: day1);
    await service.backUpNow(now: day1.add(const Duration(hours: 3)));
    expect(folder.files.length, 1);
  });

  test('an empty journal is never copied', () async {
    final service = make();
    hasData = false;
    expect(
      await service.turnOn(const PickedFolder('id', 'Drive'), 'password1'),
      AutoBackupResult.empty,
    );
    expect(folder.files, isEmpty);
    expect(service.status().lastAt, isNull);
    expect(service.status().error, isNull);
  });

  test('without the password nothing is written and it says so', () async {
    final service = make();
    await service.turnOn(const PickedFolder('id', 'Drive'), 'password1');
    folder.files.clear();
    secrets.values.clear();
    expect(await service.backUpNow(now: day1), AutoBackupResult.failed);
    expect(folder.files, isEmpty);
    expect(service.status().error, 'password');
    // A new password fixes it, and makes a copy straight away.
    expect(await service.changePassword('password2'), AutoBackupResult.done);
    expect(service.status().error, isNull);
    expect(passwordsUsed.last, 'password2');
  });

  test('lost folder access is kept as an error, not thrown', () async {
    final service = make();
    await service.turnOn(const PickedFolder('id', 'Drive'), 'password1');
    final before = service.status().lastAt;
    folder.failWith = 'access_lost';
    expect(
      await service.backUpNow(now: day1.add(const Duration(days: 2))),
      AutoBackupResult.failed,
    );
    expect(service.status().error, 'access');
    // The last good copy is still the one shown.
    expect(service.status().lastAt, before);

    folder.failWith = 'write_failed';
    await service.backUpNow(now: day1.add(const Duration(days: 3)));
    expect(service.status().error, 'failed');

    // Choosing the folder again clears it.
    folder.failWith = null;
    expect(
      await service.changeFolder(const PickedFolder('id2', 'Google Drive')),
      AutoBackupResult.done,
    );
    expect(service.status().error, isNull);
    expect(service.status().folderName, 'Google Drive');
  });

  test('a failed clean-up does not fail the backup', () async {
    final service = make();
    await service.turnOn(const PickedFolder('id', 'Drive'), 'password1');
    folder.failList = true;
    expect(await service.backUpNow(now: day1), AutoBackupResult.done);
  });

  test('one run at a time', () async {
    final service = make();
    await service.turnOn(const PickedFolder('id', 'Drive'), 'password1');
    passwordsUsed.clear();
    final a = service.backUpNow(now: day1);
    final b = service.backUpNow(now: day1);
    await Future.wait([a, b]);
    expect(passwordsUsed.length, 1);
  });

  test('turning off forgets the password and keeps the copies', () async {
    final service = make();
    await service.turnOn(const PickedFolder('id', 'Drive'), 'password1');
    await service.turnOff();
    expect(service.status().on, isFalse);
    expect(secrets.values, isEmpty);
    expect(folder.files, isNotEmpty);
  });
}
