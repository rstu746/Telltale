// Captures the main screens for one tester persona, from the database that
// persona_week_test.dart left in OUT_DIR, in the persona's language.
//
//   xvfb-run flutter test integration_test/persona_screens_test.dart -d linux \
//     --dart-define=PERSONA_SCRIPT=/path/script.json --dart-define=OUT_DIR=/path/out
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:advice_log/main.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _script = String.fromEnvironment('PERSONA_SCRIPT');
const _outDir = String.fromEnvironment('OUT_DIR');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final boundary = GlobalKey();

  testWidgets('persona screens', (tester) async {
    final script =
        jsonDecode(File(_script).readAsStringSync()) as Map<String, dynamic>;
    final lang = script['lang'] as String;
    final strings =
        jsonDecode(File('assets/translations/$lang.json').readAsStringSync())
            as Map<String, dynamic>;
    String t(String key) {
      Object? node = strings;
      for (final part in key.split('.')) {
        node = (node as Map)[part];
      }
      return node as String;
    }

    final shots = Directory('$_outDir/screens')..createSync(recursive: true);
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    Future<void> settle([int ms = 400]) async {
      await tester.runAsync(
        () => Future<void>.delayed(Duration(milliseconds: ms)),
      );
      await tester.pump();
    }

    Future<void> shot(String name) async {
      await settle(700);
      await tester.runAsync(() async {
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await render.toImage(pixelRatio: 1.5);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(
          '${shots.path}/$name.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
      });
      // ignore: avoid_print
      print('saved $name');
    }

    Future<bool> tap(Finder finder) async {
      if (finder.evaluate().isEmpty) return false;
      await tester.ensureVisible(finder.first);
      await tester.pump();
      await tester.tap(finder.first);
      await settle(700);
      return true;
    }

    Future<bool> scrollTo(Finder finder) async {
      try {
        await tester.scrollUntilVisible(
          finder,
          250,
          scrollable: find.byType(Scrollable).last,
          maxScrolls: 40,
        );
        await settle();
        return true;
      } catch (_) {
        return false;
      }
    }

    late String mixedTitle;
    await tester.runAsync(() async {
      await Database.initForTesting('$_outDir/db');
      registerServices();
      await getIt<OnDeviceModelService>().initialize();
      await EasyLocalization.ensureInitialized();
      final chats = Database.getAllChats()
        ..sort((a, b) => b.topics.length.compareTo(a.topics.length));
      mixedTitle = chats.first.title;
    });

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: EasyLocalization(
          path: 'assets/translations',
          supportedLocales: const [Locale('en', 'GB'), Locale('nl', 'NL')],
          fallbackLocale: const Locale('en', 'GB'),
          startLocale: lang == 'nl'
              ? const Locale('nl', 'NL')
              : const Locale('en', 'GB'),
          useOnlyLangCode: true,
          child: const MainApp(),
        ),
      ),
    );
    await settle(1500);
    await shot('01-today');
    if (await scrollTo(find.text(t('home.recent')))) {
      await shot('02-today-recent');
    }

    await tap(find.text(t('nav.journal')));
    await shot('03-journal');
    final entry = find.textContaining(
      mixedTitle.substring(0, mixedTitle.length.clamp(0, 14)),
    );
    await scrollTo(entry);
    if (await tap(entry)) {
      await settle(1200);
      await shot('04-entry-most-topics');
      await tap(find.byTooltip(t('common.back')));
      if (find.byType(BackButton).evaluate().isNotEmpty) {
        await tap(find.byType(BackButton));
      }
      await settle(800);
    }

    await tap(find.text(t('shell.patterns')));
    await shot('05-patterns');

    // The report is on the Visit tab.
    await tap(find.text(t('shell.visit')));
    await shot('06-visit');
    if (await tap(find.text(t('report.title')))) {
      await settle(1500);
      await shot('07-report');
      if (await scrollTo(find.text(t('report.preview')))) {
        await shot('08-report-preview');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
