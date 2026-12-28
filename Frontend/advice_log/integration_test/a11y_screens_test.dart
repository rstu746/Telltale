// Captures the main screens at a given text size and theme, to check large
// text and dark mode: Today, Journal, an entry, Insights, the doctor
// report, All symptoms, Medicines, the appointment list and Settings. Each
// long screen is captured top to bottom. Layout overflows are printed as
// "OVERFLOWED: ..." instead of failing the run, so one run finds them all.
//
// Uses a copy of a persona database (from persona_week_test.dart) in
// OUT_DIR/db:
//
//   xvfb-run -a flutter test integration_test/a11y_screens_test.dart \
//     -d linux --dart-define=OUT_DIR=/path/out --dart-define=LANG=nl \
//     --dart-define=TEXT_SCALE=2.0 --dart-define=THEME=dark
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:advice_log/main.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:advice_log/widgets/entry_card.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _outDir = String.fromEnvironment('OUT_DIR');
const _lang = String.fromEnvironment('LANG', defaultValue: 'en');
const _textScale = String.fromEnvironment('TEXT_SCALE', defaultValue: '1');
const _theme = String.fromEnvironment('THEME', defaultValue: 'light');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final boundary = GlobalKey();

  testWidgets(
    'screens at $_textScale× text, $_theme',
    (tester) async {
      final strings =
          jsonDecode(File('assets/translations/$_lang.json').readAsStringSync())
              as Map<String, dynamic>;
      String t(String key) {
        Object? node = strings;
        for (final part in key.split('.')) {
          node = (node as Map)[part];
        }
        return node is Map ? node['other'] as String : node as String;
      }

      final shots = Directory('$_outDir/screens_${_lang}_${_textScale}_$_theme')
        ..createSync(recursive: true);
      tester.view.physicalSize = const Size(780, 1688);
      tester.view.devicePixelRatio = 2;
      tester.platformDispatcher.textScaleFactorTestValue = double.parse(
        _textScale,
      );
      tester.platformDispatcher.platformBrightnessTestValue = _theme == 'dark'
          ? Brightness.dark
          : Brightness.light;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

      // Overflows are listed, not fatal: one run finds them all.
      final reportError = FlutterError.onError;
      var screen = 'start';
      FlutterError.onError = (details) {
        final text = details.exceptionAsString();
        if (text.contains('overflowed')) {
          // ignore: avoid_print
          print('OVERFLOWED on $screen: ${text.split('\n').first}');
          return;
        }
        reportError?.call(details);
      };

      Future<void> settle([int ms = 400]) async {
        await tester.runAsync(
          () => Future<void>.delayed(Duration(milliseconds: ms)),
        );
        await tester.pump();
      }

      Future<void> shot(String name) async {
        screen = name;
        await settle(700);
        await tester.runAsync(() async {
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await render.toImage(pixelRatio: 1);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(
            '${shots.path}/$name.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
        });
        // ignore: avoid_print
        print('saved $name');
      }

      /// Scrolls the screen's main list: the largest vertical scrollable,
      /// not a chip strip or a search field. Jumps, so a switch or chip
      /// under the finger cannot swallow the drag.
      Future<void> scroll(double dy) async {
        ScrollableState? best;
        var bestHeight = 0.0;
        for (final e in find.byType(Scrollable).evaluate()) {
          final state = (e as StatefulElement).state as ScrollableState;
          final box = e.renderObject;
          if (axisDirectionToAxis(state.widget.axisDirection) !=
                  Axis.vertical ||
              box is! RenderBox ||
              !box.hasSize ||
              !state.position.hasContentDimensions ||
              state.position.maxScrollExtent <= 0) {
            continue;
          }
          if (box.size.height > bestHeight) {
            best = state;
            bestHeight = box.size.height;
          }
        }
        final position = best?.position;
        if (best == null || position == null) return;
        if (dy > 0) {
          // Back to the top.
          position.jumpTo(position.minScrollExtent);
        } else {
          // A drag in the left margin, where no button or switch sits, so
          // the list builds what comes next.
          final box = best.context.findRenderObject()! as RenderBox;
          final start = box.localToGlobal(Offset(6, box.size.height * 0.7));
          final before = position.pixels;
          await tester.dragFrom(start, Offset(0, dy));
          await tester.pump();
          if ((position.pixels - before).abs() < 50) {
            // The drag went to a selectable text or a switch: jump instead.
            position.jumpTo(
              (before - dy).clamp(
                position.minScrollExtent,
                position.maxScrollExtent,
              ),
            );
          }
        }
        await settle();
      }

      /// The screen top to bottom: [pages] shots, scrolling in between.
      Future<void> shots3(String name, {int pages = 3}) async {
        for (var i = 0; i < pages; i++) {
          await shot('$name-${i + 1}');
          if (i < pages - 1) await scroll(-650);
        }
      }

      Future<bool> tap(Finder finder) async {
        if (finder.evaluate().isEmpty) {
          // ignore: avoid_print
          print('missing $finder');
          return false;
        }
        await tester.ensureVisible(finder.first);
        await tester.pump();
        await tester.tap(finder.first, warnIfMissed: false);
        await settle(700);
        return true;
      }

      Future<void> back() async {
        final nav = tester.state<NavigatorState>(find.byType(Navigator).last);
        nav.pop();
        await settle(600);
      }

      await tester.runAsync(() async {
        await Database.initForTesting('$_outDir/db');
        registerServices();
        await getIt<OnDeviceModelService>().initialize();
        await EasyLocalization.ensureInitialized();
        final repo = getIt<MedicineRepository>();
        final now = DateTime.now();
        final para = Medicine(
          id: 'para',
          name: 'Paracetamol',
          dose: '500 mg',
          kind: MedicineKind.asNeeded,
          reason: _lang == 'nl' ? 'hoofdpijn' : 'headaches',
          added: now.subtract(const Duration(days: 20)),
        );
        final daily = Medicine(
          id: 'daily',
          name: 'Amlodipine',
          dose: '5 mg',
          times: const ['08:00', '20:00'],
          reason: _lang == 'nl' ? 'bloeddruk' : 'blood pressure',
          added: now.subtract(const Duration(days: 20)),
        );
        await repo.save(para);
        await repo.save(daily);
        for (final d in [2, 5, 6, 9]) {
          await repo.take(para, at: now.subtract(Duration(days: d, hours: 3)));
        }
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

      await shots3('01-today', pages: 4);
      await scroll(4000);
      if (await tap(find.text(t('medicines.manage')))) {
        await shot('02-medicines');
        await back();
      }

      await tap(find.text(t('nav.journal')));
      await shots3('03-journal', pages: 2);
      await scroll(4000);
      if (await tap(find.byType(EntryCard))) {
        await settle(800);
        await shots3('04-entry', pages: 2);
        await back();
      }
      if (await tap(find.text(t('symptoms.title')))) {
        await settle(1200);
        await shots3('05-symptoms', pages: 3);
        await back();
      }

      await tap(find.text(t('shell.patterns')));
      await settle(1000);
      await shots3('06-insights', pages: 5);
      await scroll(8000);
      if (await tap(find.text(t('prep.title')))) {
        await settle(1500);
        await shots3('07-appointment', pages: 2);
        await back();
      }
      if (await tap(find.text(t('report.title')))) {
        await settle(1500);
        await shots3('08-report', pages: 4);
        await back();
      }

      await tap(find.byTooltip(t('shell.me')));
      await shots3('09-settings', pages: 3);

      FlutterError.onError = reportError;
    },
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
