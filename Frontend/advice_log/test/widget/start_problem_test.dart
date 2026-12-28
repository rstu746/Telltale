import 'dart:io';

import 'package:advice_log/main.dart';
import 'package:advice_log/pages/start/start_problem_page.dart';
import 'package:advice_log/services/backup_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/journal_files.dart';
import 'package:advice_log/widgets/backup_actions.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:share_plus/share_plus.dart' show XFile;
import 'package:shared_preferences/shared_preferences.dart';

/// The app starts with a clear screen, not a hang or an empty journal,
/// when the journal can't be opened.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  final own = List<int>.generate(32, (i) => i);
  final other = List<int>.generate(32, (i) => 200 - i);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('start_problem');
    await Database.initForTesting(dir.path, key: own);
    for (var i = 0; i < 3; i++) {
      await Database.createChat(title: 'Made up entry $i');
    }
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  /// Files are read and written step by step: each needs real time and
  /// then a frame.
  Future<void> settle(WidgetTester tester, [int steps = 40]) async {
    for (var i = 0; i < steps; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 60 && !done(); i++) {
      await settle(tester, 5);
    }
    expect(done(), isTrue);
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pump();
    // In real time, so what the tap starts can read and write files.
    await tester.runAsync(() => tester.tap(f));
    await settle(tester);
  }

  /// [StartProblemApp] for a journal whose key is gone.
  Future<int Function()> pumpLocked(WidgetTester tester) async {
    var started = 0;
    await tester.runAsync(() async {
      await Hive.close();
      await expectLater(
        Database.initForTesting(dir.path, key: other),
        throwsA(isA<JournalLockedException>()),
      );
      await tester.pumpWidget(
        EasyLocalization(
          path: 'assets/translations',
          supportedLocales: const [Locale('en', 'GB'), Locale('nl', 'NL')],
          fallbackLocale: const Locale('en', 'GB'),
          startLocale: const Locale('en', 'GB'),
          useOnlyLangCode: true,
          child: StartProblemApp(
            locked: true,
            openJournal: () => Database.initForTesting(dir.path, key: other),
            onRetry: () async => started++,
          ),
        ),
      );
    });
    await settle(tester);
    return () => started;
  }

  bool oldFilesKept() =>
      File(
        '${dir.listSync().whereType<Directory>().single.path}/chats.hive',
      ).lengthSync() >
      0;

  testWidgets('the Keychain does not answer: an error with Try again', (
    tester,
  ) async {
    var tries = 0;
    await tester.runAsync(
      () => startApp(
        openJournal: () async {
          tries++;
          throw PlatformException(code: '-25308');
        },
      ),
    );
    await settle(tester);
    expect(find.text("Telltale can't open your journal right now"), findsOne);
    // Nothing here may touch the journal.
    expect(find.byKey(const Key('start_new')), findsNothing);
    await tap(tester, find.byKey(const Key('start_retry')));
    expect(tries, 2);
    expect(find.byKey(const Key('start_retry')), findsOne);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no key: starting a new journal keeps the old files', (
    tester,
  ) async {
    final started = await pumpLocked(tester);
    expect(find.text("Your journal can't be opened"), findsOne);
    await tap(tester, find.byKey(const Key('start_new')));
    expect(find.text('Start a new journal?'), findsOne);
    await tap(tester, find.text('Cancel'));
    expect(started(), 0);
    expect(dir.listSync().whereType<Directory>(), isEmpty);

    await tap(tester, find.byKey(const Key('start_new')));
    await tap(tester, find.text('Start a new journal').last);
    expect(started(), 1);
    expect(Database.getAllChats(), isEmpty);
    expect(oldFilesKept(), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no key: a backup file brings the entries back', (tester) async {
    late File file;
    await tester.runAsync(() async {
      final bytes = await BackupService(
        iterations: BackupService.minIterations,
      ).createBackup('made up password');
      file = File('${dir.path}/made-up.hlbackup')..writeAsBytesSync(bytes);
    });
    final usual = BackupActions.pickFile;
    addTearDown(() => BackupActions.pickFile = usual);
    BackupActions.pickFile = () async => XFile(file.path);
    final started = await pumpLocked(tester);

    // A wrong password changes nothing.
    await tap(tester, find.byKey(const Key('start_restore')));
    await tester.enterText(find.byType(TextField), 'something else');
    await tap(tester, find.text('Continue'));
    await until(
      tester,
      () => find
          .text('Wrong password, or the file is damaged.')
          .evaluate()
          .isNotEmpty,
    );
    expect(dir.listSync().whereType<Directory>(), isEmpty);

    await tap(tester, find.byKey(const Key('start_restore')));
    await tester.enterText(find.byType(TextField), 'made up password');
    await tap(tester, find.text('Continue'));
    await until(
      tester,
      () => find.textContaining('3 entries').evaluate().isNotEmpty,
    );
    await tap(tester, find.text('Restore'));
    await until(tester, () => started() == 1);
    expect(Database.getAllChats(), hasLength(3));
    expect(oldFilesKept(), isTrue);
    await tester.pumpWidget(const SizedBox());
  });
}
