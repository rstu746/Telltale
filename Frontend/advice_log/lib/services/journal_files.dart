import 'dart:io';
import 'dart:typed_data';

import 'package:hive/hive.dart';
import 'package:intl/intl.dart';

/// There is a journal on this phone, but no key that opens it: the
/// Keychain entry is gone (a new phone, a restored phone) or belongs to
/// another journal. Nothing was opened or changed.
class JournalLockedException implements Exception {
  const JournalLockedException(this.why);

  /// For the log only.
  final String why;

  @override
  String toString() => 'JournalLockedException($why)';
}

/// The journal's files as they are on disk, looked at without opening them.
///
/// Hive takes a file it can't read with the key it is given for a damaged
/// one and cuts it off there, which erases it. So the key is checked here,
/// before any box is opened.
class JournalFiles {
  const JournalFiles(this.directory, this.boxes);

  final String directory;

  /// Names of the encrypted boxes in [directory].
  final List<String> boxes;

  /// Folders with journals put aside by [putAside] start with this.
  static const String asidePrefix = 'old-journal-';

  /// Folders with copies made by [keepDamaged] start with this.
  static const String damagedPrefix = 'damaged-copy-';

  /// A copy of a damaged file can hold entries the user deletes later, so
  /// it doesn't stay for good.
  static const Duration damagedKeptFor = Duration(days: 30);

  /// The file Hive would read for [box], when it holds anything. Like Hive:
  /// the `.hivec` of an interrupted clean-up counts when there is no
  /// `.hive`.
  File? _content(String box) {
    for (final ext in const ['hive', 'hivec']) {
      final file = File('$directory/$box.$ext');
      if (file.existsSync()) return file.lengthSync() > 0 ? file : null;
    }
    return null;
  }

  /// Whether anything is stored here.
  bool get hasContent => boxes.any((b) => _content(b) != null);

  /// Whether [cipher]'s key is the journal's (true for no files at all):
  /// it wrote the first block of at least one file, and no file was
  /// written with another key. A file that is only damaged says nothing
  /// about the key; [keepDamaged] keeps a copy of it.
  bool openWith(HiveCipher? cipher) {
    final files = [for (final box in boxes) ?_content(box)];
    if (files.isEmpty) return true;
    final key = _keyCrc(cipher);
    final unread = [
      for (final f in files)
        if (!_wroteFirstBlock(f, key)) f,
    ];
    return unread.length < files.length &&
        !unread.any((f) => _otherKey(f, key));
  }

  static int _keyCrc(HiveCipher? cipher) => cipher?.calculateKeyCrc() ?? 0;

  /// Hive starts the checksum of each block with a checksum of the key, so
  /// the first block tells whether the key is the right one. This works for
  /// journals of every earlier version: nothing has to be stored for it.
  static bool _wroteFirstBlock(File file, int key) {
    final block = _firstBlocks(file, 1).firstOrNull;
    if (block == null) return false;
    final end = block.length - 4;
    return _crc32(block, 0, end, key) == _stored(block, end);
  }

  /// Whether [file] was written with another key: worked back from their
  /// checksums, its first two blocks agree on what that key's checksum is.
  /// With one block there is nothing to compare, and it counts as damaged.
  static bool _otherKey(File file, int key) {
    final seeds = [
      for (final b in _firstBlocks(file, 2))
        _seed(b, b.length - 4, _stored(b, b.length - 4)),
    ];
    return seeds.length == 2 && seeds[0] == seeds[1] && seeds[0] != key;
  }

  static int _stored(Uint8List block, int end) =>
      ByteData.sublistView(block).getUint32(end, Endian.little);

  /// The first [count] blocks of [file], as far as their lengths can be.
  static List<Uint8List> _firstBlocks(File file, int count) {
    final blocks = <Uint8List>[];
    final raf = file.openSync();
    try {
      final size = raf.lengthSync();
      var at = 0;
      while (blocks.length < count && size - at >= 4) {
        raf.setPositionSync(at);
        final length = ByteData.sublistView(
          raf.readSync(4),
        ).getUint32(0, Endian.little);
        if (length < 8 || length > size - at) break;
        raf.setPositionSync(at);
        blocks.add(raf.readSync(length));
        at += length;
      }
    } finally {
      raf.closeSync();
    }
    return blocks;
  }

  static final Uint32List _table = Uint32List.fromList([
    for (var n = 0; n < 256; n++)
      () {
        var c = n;
        for (var i = 0; i < 8; i++) {
          c = c.isOdd ? (c >> 1) ^ 0xedb88320 : c >> 1;
        }
        return c;
      }(),
  ]);

  static int _crc32(Uint8List bytes, int start, int end, int seed) {
    final table = _table;
    var crc = seed ^ 0xffffffff;
    for (var i = start; i < end; i++) {
      crc = table[(crc ^ bytes[i]) & 0xff] ^ (crc >> 8);
    }
    return crc ^ 0xffffffff;
  }

  /// The seed with which the first [end] of [bytes] have checksum [crc].
  static int _seed(Uint8List bytes, int end, int crc) {
    var c = crc ^ 0xffffffff;
    for (var i = end - 1; i >= 0; i--) {
      for (var j = 0; j < 8; j++) {
        c = c >= 0x80000000 ? (((c ^ 0xedb88320) << 1) | 1) : c << 1;
      }
      c ^= bytes[i];
    }
    return c ^ 0xffffffff;
  }

  /// Hive cuts a file off at the first block it can't read (a flipped bit,
  /// a write the phone never finished) and everything after it is gone. A
  /// file it is about to cut is copied first, whole, to a folder of its own;
  /// [deleteOldCopies] removes it later. Returns the boxes that were copied.
  List<String> keepDamaged(HiveCipher? cipher, DateTime now) {
    final key = _keyCrc(cipher);
    final damaged = [
      for (final box in boxes)
        if (_content(box) case final file? when !_whole(file, key)) box,
    ];
    if (damaged.isEmpty) return damaged;
    final folder = _newFolder(now, damagedPrefix)..createSync();
    for (final box in damaged) {
      _content(box)!.copySync('${folder.path}/$box.hive');
    }
    return damaged;
  }

  /// Whether Hive can read all of [file].
  static bool _whole(File file, int key) {
    final bytes = file.readAsBytesSync();
    final data = ByteData.sublistView(bytes);
    var at = 0;
    while (at < bytes.length) {
      if (bytes.length - at < 4) return false;
      final length = data.getUint32(at, Endian.little);
      if (length < 8 || length > bytes.length - at) return false;
      final end = at + length - 4;
      if (_crc32(bytes, at, end, key) != data.getUint32(end, Endian.little)) {
        return false;
      }
      at += length;
    }
    return true;
  }

  /// Removes copies of damaged files made more than [damagedKeptFor] before
  /// [now]. Journals moved by [putAside] are never touched here.
  void deleteOldCopies(DateTime now) {
    for (final folder in _folders([damagedPrefix])) {
      final stamp = RegExp(
        r'(\d{4})(\d\d)(\d\d)-\d{6}',
      ).firstMatch(_name(folder));
      if (stamp == null) continue;
      final made = DateTime(
        int.parse(stamp[1]!),
        int.parse(stamp[2]!),
        int.parse(stamp[3]!),
      );
      if (now.difference(made) > damagedKeptFor) {
        folder.deleteSync(recursive: true);
      }
    }
  }

  Directory _newFolder(DateTime now, String prefix) {
    final name = '$prefix${DateFormat('yyyyMMdd-HHmmss').format(now)}';
    var folder = Directory('$directory/$name');
    for (var i = 2; folder.existsSync(); i++) {
      folder = Directory('$directory/$name-$i');
    }
    return folder;
  }

  /// Moves the files, unchanged, to a new folder beside them.
  void putAside(DateTime now) {
    final folder = _newFolder(now, asidePrefix);
    for (final box in boxes) {
      for (final ext in const ['hive', 'hivec']) {
        final file = File('$directory/$box.$ext');
        if (!file.existsSync()) continue;
        folder.createSync(recursive: true);
        file.renameSync('${folder.path}/$box.$ext');
      }
    }
  }

  /// Deletes the files: only for data that can be imported again.
  void delete() {
    for (final box in boxes) {
      for (final ext in const ['hive', 'hivec']) {
        final file = File('$directory/$box.$ext');
        if (file.existsSync()) file.deleteSync();
      }
    }
  }

  /// Removes what [putAside] and [keepDamaged] kept: only when the user deletes everything.
  void deletePutAside() {
    for (final folder in _folders([asidePrefix, damagedPrefix])) {
      folder.deleteSync(recursive: true);
    }
  }

  List<Directory> _folders(List<String> prefixes) {
    final dir = Directory(directory);
    if (!dir.existsSync()) return const [];
    return [
      for (final d in dir.listSync().whereType<Directory>())
        if (prefixes.any(_name(d).startsWith)) d,
    ];
  }

  static String _name(Directory folder) =>
      folder.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
}
