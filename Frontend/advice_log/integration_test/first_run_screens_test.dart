// Captures what a new user sees, for tester reviews: each onboarding step,
// then the empty Today, Journal, Insights and Exercise tabs, a new entry,
// Settings and the Plus page, without any AI model downloaded. Long screens
// are captured top to bottom. Skipped unless OUT_DIR is set.
//
//   xvfb-run -a flutter test integration_test/first_run_screens_test.dart \
//     -d linux --dart-define=OUT_DIR=/path/out --dart-define=LANG=nl
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:advice_log/main.dart';
import 'package:advice_log/pages/plus/plus_page.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _outDir = String.fromEnvironment('OUT_DIR');
const _lang = String.fromEnvironment('LANG', defaultValue: 'en');

/// A store with the planned prices, so the Plus page shows them.
class _StandInStore implements StoreGateway {
  _StandInStore(this.nl);

  final bool nl;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<List<PlusOffer>> offers() async => [
    PlusOffer(PlusPlan.yearly, nl ? '€ 9,99' : '£9.99'),
    PlusOffer(PlusPlan.lifetime, nl ? '€ 39,99' : '£39.99'),
    PlusOffer(PlusPlan.trial, nl ? '€ 0,00' : '£0.00'),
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

  testWidgets('first run screens', (tester) async {
    final shots = Directory('$_outDir/screens_first_run')
      ..createSync(recursive: true);
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    Future<void> settle([int ms = 400]) async {
      await tester.runAsync(
        () => Future<void>.delayed(Duration(milliseconds: ms)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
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

    /// The screen top to bottom, in up to [parts] screenshots.
    Future<void> shotLong(String name, {int parts = 6}) async {
      final down = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      );
      ScrollPosition? position;
      for (final e in down.evaluate()) {
        final p = (e as StatefulElement).state as ScrollableState;
        if (position == null ||
            p.position.maxScrollExtent > position.maxScrollExtent) {
          position = p.position;
        }
      }
      if (position == null || position.maxScrollExtent <= 0) {
        await shot(name);
        return;
      }
      position.jumpTo(0);
      for (var i = 0; i < parts; i++) {
        await shot('$name-${i + 1}');
        if (position.pixels >= position.maxScrollExtent - 1) break;
        position.jumpTo(
          math.min(
            position.pixels + position.viewportDimension * 0.85,
            position.maxScrollExtent,
          ),
        );
        await settle();
      }
      position.jumpTo(0);
      await settle();
    }

    Future<bool> tap(Finder finder) async {
      if (finder.evaluate().isEmpty) {
        // ignore: avoid_print
        print('not found: $finder');
        return false;
      }
      await tester.ensureVisible(finder.first);
      await tester.pump();
      await tester.tap(finder.first);
      await settle(700);
      return true;
    }

    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('telltale_first_run');
      await Database.initForTesting(dir.path);
      registerServices();
      getIt.unregister<PlusService>();
      getIt.registerLazySingleton<PlusService>(
        () => PlusService(_StandInStore(_lang == 'nl')),
      );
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
          startLocale: _lang == 'nl'
              ? const Locale('nl', 'NL')
              : const Locale('en', 'GB'),
          useOnlyLangCode: true,
          child: const MainApp(),
        ),
      ),
    );
    await settle(1500);

    // Onboarding, as on a fresh install.
    await shotLong('01-welcome');
    await tap(find.byType(CheckboxListTile));
    await shotLong('02-welcome-accepted', parts: 1);
    await tap(find.text('common.continue'.tr()));
    await shotLong('03-track');
    await tap(find.text('shell.ob_track_headache'.tr()));
    await shotLong('04-track-picked');
    await tap(find.text('common.continue'.tr()));
    await shotLong('05-first-entry');
    // The last step's button reads "Start trial" or "Skip", depending on
    // whether a trial is offered.
    await tap(find.byType(FilledButton).last);
    await settle(1500);

    // The app, empty, with no AI model.
    await shotLong('06-today-empty');
    await tap(find.text('nav.journal'.tr()));
    await shot('07-journal-empty');
    await tap(find.text('shell.patterns'.tr()));
    await shotLong('08-patterns-empty');
    await tap(find.text('shell.visit'.tr()));
    await shotLong('09-visit-empty');
    // Me sits on the Today tab.
    await tap(find.text('nav.today'.tr()));
    await tap(find.byTooltip('shell.me'.tr()));
    await shotLong('10-me', parts: 10);
    await tester.pageBack();
    await settle(800);

    // A new entry.
    await tap(find.text('nav.journal'.tr()));
    await tap(find.byIcon(Icons.edit_note));
    await shot('11-new-entry');
    final field = find.byType(TextField);
    if (field.evaluate().isNotEmpty) {
      await tester.showKeyboard(field.last);
      await settle();
      await shot('12-new-entry-typing');
    }
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.pop();
    await settle(800);

    // The Plus page, from Today.
    await tap(find.text('nav.today'.tr()));
    final context = tester.element(find.byTooltip('shell.me'.tr()).first);
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const PlusPage()));
    await settle(1500);
    await shotLong('13-plus', parts: 8);
  }, skip: _outDir.isEmpty);
}
