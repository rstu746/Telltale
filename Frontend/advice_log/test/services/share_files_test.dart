import 'dart:io';

import 'package:advice_log/services/share_files.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('share_files_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => temp.path,
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  File put(String folder) => File('${temp.path}/$folder/backup.telltale')
    ..createSync(recursive: true)
    ..writeAsStringSync('health data');

  test('after a share only our own folder is emptied', () async {
    final ours = put('share');
    final plugin = put('share_plus');
    await ShareFiles.clear();
    expect(ours.existsSync(), isFalse);
    // The receiving app may still be reading share_plus's copy.
    expect(plugin.existsSync(), isTrue);
  });

  test("at launch share_plus's Android copies are removed too", () async {
    final ours = put('share');
    final plugin = put('share_plus');
    final other = put('other');
    await ShareFiles.clear(atLaunch: true);
    expect(ours.existsSync(), isFalse);
    expect(plugin.existsSync(), isFalse);
    expect(other.existsSync(), isTrue);
  });
}
