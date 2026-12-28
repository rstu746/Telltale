import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Files made only to be shared (backup, CSV, the report PDF) hold health
/// data, so they live in one folder that is emptied after the share sheet
/// closes and when the app starts.
class ShareFiles {
  ShareFiles._();

  static Future<Directory> _dir() async {
    final dir = Directory('${(await getTemporaryDirectory()).path}/share');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// A new file named [name] in the share folder.
  static Future<File> file(String name) async =>
      File('${(await _dir()).path}/$name');

  /// Removes every shared file.
  ///
  /// With [atLaunch], also empties share_plus's own copy folder. On Android
  /// share_plus copies each shared file into `cacheDir/share_plus` and only
  /// empties it on the next share, so a backup or report could stay there.
  /// `getTemporaryDirectory()` is that same cacheDir on Android; elsewhere the
  /// folder does not exist and nothing happens. Not done right after a share,
  /// because the app that received the file may still be reading it.
  static Future<void> clear({bool atLaunch = false}) async {
    try {
      final temp = (await getTemporaryDirectory()).path;
      for (final name in ['share', if (atLaunch) 'share_plus']) {
        final dir = Directory('$temp/$name');
        if (await dir.exists()) await dir.delete(recursive: true);
      }
    } catch (_) {
      // No temp folder (tests, desktop): nothing to clear.
    }
  }
}
