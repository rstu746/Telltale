import 'dart:async';
import 'dart:io';

import 'package:advice_log/services/backup_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:intl/intl.dart';

/// A folder the user picked in the system picker: iCloud Drive, Google
/// Drive or any other place the phone offers. [id] is what the phone needs
/// to open it again later (a bookmark on iOS, a tree URI on Android).
class PickedFolder {
  const PickedFolder(this.id, this.name);

  final String id;
  final String name;
}

/// Reaching the folder failed. [code] is `access_lost` when the phone no
/// longer lets the app in (the folder was removed, or access was taken
/// back) and something else for other failures.
class BackupFolderException implements Exception {
  const BackupFolderException(this.code);

  final String code;

  bool get accessLost => code == 'access_lost';

  @override
  String toString() => 'BackupFolderException($code)';
}

/// Files in a folder the user chose.
abstract class BackupFolder {
  /// Whether this phone can pick and keep a folder (iPhone and Android).
  bool get available;

  /// Opens the system folder picker; null when the user cancels.
  Future<PickedFolder?> pick();

  Future<List<String>> list(String folder);

  Future<void> write(String folder, String name, Uint8List bytes);

  Future<void> delete(String folder, String name);
}

/// The folder through the phone itself: UIDocumentPickerViewController with
/// a security-scoped bookmark on iOS, ACTION_OPEN_DOCUMENT_TREE with a
/// persisted permission on Android.
class ChannelBackupFolder implements BackupFolder {
  static const _channel = MethodChannel('healthlog/backup_folder');

  @override
  bool get available => !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  Future<T?> _call<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      throw BackupFolderException(e.code);
    } on MissingPluginException {
      throw const BackupFolderException('unavailable');
    }
  }

  @override
  Future<PickedFolder?> pick() async {
    final picked = await _call<Map<Object?, Object?>>('pickFolder');
    if (picked == null) return null;
    return PickedFolder(picked['id'] as String, picked['name'] as String);
  }

  @override
  Future<List<String>> list(String folder) async =>
      (await _call<List<Object?>>('listFiles', {'folder': folder}) ?? const [])
          .whereType<String>()
          .toList();

  @override
  Future<void> write(String folder, String name, Uint8List bytes) =>
      _call<void>('writeFile', {
        'folder': folder,
        'name': name,
        'bytes': bytes,
      });

  @override
  Future<void> delete(String folder, String name) =>
      _call<void>('deleteFile', {'folder': folder, 'name': name});
}

/// Where the backup password is kept for automatic runs.
abstract class SecretStore {
  Future<String?> read(String key);

  Future<void> write(String key, String? value);
}

class SecureSecretStore implements SecretStore {
  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String? value) => value == null
      ? _storage.delete(key: key)
      : _storage.write(key: key, value: value);
}

enum AutoBackupResult { done, notDue, empty, off, failed }

/// What the Me tab shows.
class AutoBackupStatus {
  const AutoBackupStatus({this.folderName, this.lastAt, this.error});

  /// Null when automatic backup is off.
  final String? folderName;
  final DateTime? lastAt;

  /// `access`, `password` or `failed` when the last attempt didn't work.
  final String? error;

  bool get on => folderName != null;
}

/// A daily copy of the whole journal, encrypted with the user's password
/// (the same file as Me → Back up), in a folder the user chose: their own
/// iCloud Drive, Google Drive or other storage. The app never sends it
/// anywhere else. The newest [keep] copies the app made stay; older ones
/// are removed. Never throws: a failure is kept in the status instead.
class AutoBackupService {
  AutoBackupService({
    required this.folder,
    required this.secrets,
    required this.create,
    bool Function()? hasData,
    Object? Function(String key)? readSetting,
    Future<void> Function(String key, Object? value)? writeSetting,
  }) : _hasData = hasData ?? _journalHasData,
       _read = readSetting ?? Database.getSetting,
       _write = writeSetting ?? Database.setSetting;

  final BackupFolder folder;
  final SecretStore secrets;

  /// Makes the encrypted backup file (BackupService.createBackup).
  final Future<Uint8List> Function(String password) create;
  final bool Function() _hasData;
  final Object? Function(String key) _read;
  final Future<void> Function(String key, Object? value) _write;

  static const settingKey = 'autoBackup';
  static const passwordKey = 'autoBackupPassword';
  static const keep = 5;
  static const every = Duration(hours: 24);
  static const prefix = 'telltale-auto-';
  static final _ours = RegExp(
    '^$prefix\\d{4}-\\d{2}-\\d{2}\\.${BackupService.fileExtension}\$',
  );

  Future<AutoBackupResult>? _running;

  static bool _journalHasData() =>
      Database.getAllChats(includeHidden: true).isNotEmpty ||
      Database.getAllCheckIns().isNotEmpty;

  /// File name of the copy made on [day]: one per day, so a second run on
  /// the same day replaces it.
  static String fileName(DateTime day) =>
      '$prefix${DateFormat('yyyy-MM-dd').format(day)}.${BackupService.fileExtension}';

  Map<String, Object?> get _settings {
    final raw = _read(settingKey);
    return raw is Map ? raw.cast<String, Object?>() : <String, Object?>{};
  }

  Future<void> _save(Map<String, Object?> value) => _write(settingKey, value);

  AutoBackupStatus status() {
    final s = _settings;
    final id = s['folder'];
    if (id is! String || id.isEmpty) return const AutoBackupStatus();
    final last = s['last'];
    return AutoBackupStatus(
      folderName: (s['name'] as String?) ?? '',
      lastAt: last is String ? DateTime.tryParse(last) : null,
      error: s['error'] as String?,
    );
  }

  bool isDue(DateTime now) {
    final s = status();
    if (!s.on) return false;
    final last = s.lastAt;
    return last == null || now.difference(last) >= every;
  }

  /// Turns automatic backup on with [picked] and [password], and makes the
  /// first copy straight away.
  Future<AutoBackupResult> turnOn(PickedFolder picked, String password) async {
    await secrets.write(passwordKey, password);
    await _save({'folder': picked.id, 'name': picked.name});
    return backUpNow();
  }

  /// Another folder; the next copy goes there straight away.
  Future<AutoBackupResult> changeFolder(PickedFolder picked) async {
    await _save({'folder': picked.id, 'name': picked.name});
    return backUpNow();
  }

  Future<AutoBackupResult> changePassword(String password) async {
    await secrets.write(passwordKey, password);
    final s = _settings..remove('error');
    await _save(s);
    return backUpNow();
  }

  /// Stops new copies. The ones already in the folder stay there.
  Future<void> turnOff() async {
    await secrets.write(passwordKey, null);
    await _write(settingKey, null);
  }

  /// Makes a copy when the last one is a day old or more. Safe to call on
  /// every start and resume: one run at a time.
  Future<AutoBackupResult> runIfDue({DateTime? now}) {
    if (!isDue(now ?? DateTime.now())) {
      return Future.value(AutoBackupResult.notDue);
    }
    return backUpNow(now: now);
  }

  Future<AutoBackupResult> backUpNow({DateTime? now}) => _running ??= _backUp(
    now ?? DateTime.now(),
  ).whenComplete(() => _running = null);

  Future<AutoBackupResult> _backUp(DateTime now) async {
    final s = _settings;
    final id = s['folder'];
    if (id is! String || id.isEmpty) return AutoBackupResult.off;
    // An empty journal (after "Delete all health data", or a new phone not
    // yet restored) is never copied: it would push good copies out.
    if (!_hasData()) return AutoBackupResult.empty;
    Future<AutoBackupResult> fail(String error) async {
      await _save({...s, 'error': error});
      return AutoBackupResult.failed;
    }

    try {
      final password = await secrets.read(passwordKey);
      if (password == null || password.isEmpty) return fail('password');
      final bytes = await create(password);
      await folder.write(id, fileName(now), bytes);
      await _prune(id);
      await _save({...s, 'last': now.toIso8601String(), 'error': null});
      return AutoBackupResult.done;
    } on BackupFolderException catch (e) {
      return fail(e.accessLost ? 'access' : 'failed');
    } catch (e) {
      debugPrint('Automatic backup failed: $e');
      return fail('failed');
    }
  }

  /// Keeps the newest [keep] copies this app made; other files in the
  /// folder are never touched. A failure here doesn't fail the backup.
  Future<void> _prune(String id) async {
    try {
      final ours = (await folder.list(id)).where(_ours.hasMatch).toList()
        ..sort();
      final extra = ours.length - keep;
      for (final name in ours.take(extra > 0 ? extra : 0)) {
        await folder.delete(id, name);
      }
    } catch (e) {
      debugPrint('Removing old automatic backups failed: $e');
    }
  }
}
