// Captures the All symptoms screen for one tester persona, from the
// database persona_week_test.dart left in OUT_DIR, in the persona's
// language (free version, no model downloaded).
//
//   xvfb-run flutter test integration_test/symptoms_screens_test.dart -d linux \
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

  testWidgets('symptoms screens', (tester) async {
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

    final shots = Directory('$_outDir/screens_symptoms')
      ..createSync(recursive: true);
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
          scrollable: find
              .byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              )
              .last,
          maxScrolls: 40,
        );
        await settle();
        return true;
      } catch (_) {
        return false;
      }
    }

    await tester.runAsync(() async {
      await Database.initForTesting('$_outDir/db');
      registerServices();
      await getIt<OnDeviceModelService>().initialize();
      await EasyLocalization.ensureInitialized();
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

    await tap(find.text(t('shell.patterns')));
    await shot('00-patterns');
    await tap(find.text(t('nav.journal')));
    await tap(find.text(t('symptoms.title')).first);
    await shot('01-symptoms-top');
    final entries = find.textContaining(
      ((strings['symptoms'] as Map)['entries'] as Map)['other']
          .toString()
          .split(' ')
          .last,
    );
    if (await scrollTo(entries)) {
      await shot('03-symptoms-list');
    }
    // Back to the top, then one complaint.
    await tester.drag(find.byType(Scrollable).last, const Offset(0, 6000));
    await settle();
    final chips = find.byType(ChoiceChip);
    // Chips: 4 periods, dates, "All", then the complaints.
    if (chips.evaluate().length > 6) {
      await tap(chips.at(6));
      await shot('04-symptoms-one-complaint');
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
