// Captures the free version and the Plus page for one tester persona, from
// the database persona_week_test.dart left in OUT_DIR, with two weeks of
// health app data, in the persona's language. The store is a stand-in with
// the planned prices.
//
//   xvfb-run flutter test integration_test/plus_screens_test.dart -d linux \
//     --dart-define=PERSONA_SCRIPT=/path/script.json --dart-define=OUT_DIR=/path/out
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:advice_log/main.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _script = String.fromEnvironment('PERSONA_SCRIPT');
const _outDir = String.fromEnvironment('OUT_DIR');

class _StandInStore implements StoreGateway {
  _StandInStore(this.nl);

  final bool nl;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<List<PlusOffer>> offers() async => [
    PlusOffer(PlusPlan.yearly, nl ? '€ 19,99' : '£19.99'),
    PlusOffer(PlusPlan.monthly, nl ? '€ 2,99' : '£2.99'),
    PlusOffer(PlusPlan.lifetime, nl ? '€ 39,99' : '£39.99'),
  ];

  @override
  Future<void> buy(PlusOffer offer) async {}

  @override
  Future<void> restore() async {}

  @override
  Stream<List<StoreEvent>> get events => const Stream.empty();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final boundary = GlobalKey();

  testWidgets('plus screens', (tester) async {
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

    final shots = Directory('$_outDir/screens_plus')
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
          scrollable: find.byType(Scrollable).last,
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
      getIt.unregister<PlusService>();
      getIt.registerLazySingleton<PlusService>(
        () => PlusService(_StandInStore(lang == 'nl')),
      );
      await getIt<OnDeviceModelService>().initialize();
      await EasyLocalization.ensureInitialized();
      final today = DateTime.now();
      String day(int ago) {
        final d = today.subtract(Duration(days: ago));
        return '${d.year}-${d.month.toString().padLeft(2, '0')}-'
            '${d.day.toString().padLeft(2, '0')}';
      }

      await Database.saveDailyMetrics([
        for (var i = 0; i < 14; i++)
          DailyMetrics(
            day: day(i),
            steps: 6500 + (i * 731) % 5200,
            activeEnergyKcal: 320 + ((i * 97) % 260).toDouble(),
            sleepMinutes: 390 + (i * 23) % 90,
          ),
      ]);
      await Database.setSetting('healthConnected', true);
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

    await tap(find.byTooltip(t('shell.me')));
    await shot('01-settings-plus-row');
    await tap(find.text(t('plans.settings')));
    await settle(1200);
    await shot('02-plus-page');
    if (await scrollTo(find.text(t('plus.restore')))) {
      await shot('03-plus-page-bottom');
    }
    await tap(find.byType(BackButton));
    await settle(800);
    await tap(find.text(t('shell.patterns')));
    await shot('04-patterns-no-plan');
    await tap(find.text(t('shell.visit')));
    if (await tap(find.text(t('report.title')))) {
      await settle(1500);
      await shot('06-report-no-plan');
      await tap(find.byType(BackButton));
      await settle(800);
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
