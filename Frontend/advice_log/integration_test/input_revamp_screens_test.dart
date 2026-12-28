// Screens of the interactive entry: the Write sheet's input chips, an
// entry built with taps alone, the receipt right after saving with its
// questions as empty pieces, changing how bad, "+ Add" for a headache and
// for a knee after a run, History, and an old entry being changed. With
// the app's real fonts, at phone size (390×844 at 2x).
//
//   xvfb-run -a flutter test integration_test/input_revamp_screens_test.dart \
//     -d linux --dart-define=OUT_DIR=/path/out --dart-define=LANG=en \
//     --dart-define=DARK=false --dart-define=TEXT_SCALE=1
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:advice_log/main.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/pages/chat/widgets/entry_pieces_view.dart';
import 'package:advice_log/pages/shell/shell_page.dart' show FloatingTabBar;
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/body_map/body_marks.dart';
import 'package:advice_log/services/body_map/body_mesh.dart';
import 'package:advice_log/services/body_map/body_view.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/speech_input.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _outDir = String.fromEnvironment('OUT_DIR');
const _lang = String.fromEnvironment('LANG', defaultValue: 'en');
const _dark = bool.fromEnvironment('DARK');
const _textScale = String.fromEnvironment('TEXT_SCALE', defaultValue: '1');

/// Speech "recognised on the phone", so the microphone shows as on a
/// phone. Nothing is ever listened to.
class _ScreenSpeech implements SpeechInput {
  @override
  Future<bool> available(String localeId) async => true;

  @override
  Future<bool> start(
    String localeId, {
    required void Function(String words, bool done) onWords,
    required void Function() onStopped,
  }) async => false;

  @override
  Future<void> stop() async {}
}

const _words = {
  'en': (
    old1: 'Back pain after gardening, took ibuprofen',
    old2: 'Headache behind my eyes, slept badly',
    headache: 'Headache since this morning',
    knee: 'Knee pain after my run this morning',
    pain: 'It hurts quite a bit today',
  ),
  'nl': (
    old1: 'Rugpijn na het tuinieren, ibuprofen genomen',
    old2: 'Hoofdpijn achter mijn ogen, slecht geslapen',
    headache: 'Hoofdpijn sinds vanochtend',
    knee: 'Pijn in mijn knie na het hardlopen vanochtend',
    pain: 'Het doet best veel pijn vandaag',
  ),
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final boundary = GlobalKey();

  testWidgets('input revamp screens', (tester) async {
    final words = _words[_lang]!;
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

    final variant =
        '$_lang${_dark ? '-dark' : ''}${_textScale == '1' ? '' : '-large'}';
    final shots = Directory('$_outDir/$variant')..createSync(recursive: true);
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = double.parse(
      _textScale,
    );
    tester.platformDispatcher.platformBrightnessTestValue = _dark
        ? Brightness.dark
        : Brightness.light;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

    Future<void> settle([int ms = 400]) async {
      final w = Stopwatch()..start();
      do {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pump();
      } while (w.elapsedMilliseconds < ms);
    }

    Future<void> shot(String name) async {
      await settle(900);
      await tester.runAsync(() async {
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await render.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(
          '${shots.path}/$name.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
      });
      // ignore: avoid_print
      print('saved $variant/$name');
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

    Future<bool> tapKey(String key) => tap(find.byKey(Key(key)));

    Future<bool> tapKeyStarting(String prefix) => tap(
      find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith(prefix),
      ),
    );

    NavigatorState nav() =>
        tester.state<NavigatorState>(find.byType(Navigator).first);

    Future<void> back() async {
      await tester.runAsync(() async => nav().maybePop());
      await settle(800);
    }

    Future<void> closeSheet() async {
      final nav = tester.state<NavigatorState>(find.byType(Navigator).last);
      nav.pop();
      await settle(600);
    }

    Future<void> openWrite() async {
      final bar = find.byKey(FloatingTabBar.barKey);
      await tester.tap(bar, warnIfMissed: false);
      await settle(900);
    }

    Future<void> writeAndSave(String text) async {
      await openWrite();
      await tester.enterText(find.byKey(const Key('write_text')), text);
      await settle(300);
      await tapKey('write_save');
      await settle(2500);
    }

    await tester.runAsync(() async {
      final db = Directory('$_outDir/db-$variant');
      if (db.existsSync()) db.deleteSync(recursive: true);
      await Database.initForTesting(db.path);
      registerServices();
      getIt.unregister<SpeechInput>();
      getIt.registerLazySingleton<SpeechInput>(_ScreenSpeech.new);
      await EasyLocalization.ensureInitialized();
      await getIt<SettingsRepository>().saveProfile(
        const UserProfile(name: 'Sam', onboardingComplete: true),
      );
      await Database.setSetting(
        'trialStarted',
        DateTime.now().toIso8601String(),
      );
      final now = DateTime.now();
      final repo = getIt<ChatRepository>();
      for (final (days, text) in [(5, words.old1), (2, words.old2)]) {
        await repo.sendMessage(
          content: text,
          languageCode: _lang,
          at: DateTime(now.year, now.month, now.day - days, 19),
        );
      }
      await repo.refinementIdle;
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
          saveLocale: false,
          child: const MainApp(),
        ),
      ),
    );
    await settle(1500);

    // 1. The Write sheet with its input chips.
    await openWrite();
    await shot('01-write-inputs');

    // 2. A tap-only entry being built: a complaint, how bad, exercise.
    await tapKey('input_pain');
    await shot('02-write-pick-complaint');
    await tapKey('complaint_headache');
    await settle(600);
    await tapKey('severity_5');
    await shot('03-write-how-bad');
    await tapKey('receipt_save');
    await tapKey('input_exercise');
    await tapKey('activity_walk');
    await tapKey('minutes_30');
    await tapKey('piece_save');
    await tapKey('input_sleep');
    await tapKey('thing_sleep_short');
    await tapKey('things_save');
    await shot('04-write-tap-only-built');

    // 3. Saved: the receipt of the tap-only entry.
    await tapKey('write_save');
    await settle(2500);
    await shot('05-receipt-tap-only');
    await back();

    // 4. A written entry: the receipt with its two questions.
    Future<void> showPieces() async {
      final pieces = find.byKey(const Key('entry_pieces'));
      if (pieces.evaluate().isNotEmpty) {
        await tester.ensureVisible(pieces);
        await settle(400);
      }
    }

    await writeAndSave(words.headache);
    await showPieces();
    await shot('06-receipt-two-questions');

    // 5. Changing how bad.
    await tap(
      find.textContaining(t('pieces.ask.severity'), findRichText: true),
    );
    await tapKey('severity_6');
    await shot('07-edit-severity');
    await tapKey('receipt_save');
    await settle(800);
    await shot('08-receipt-after-edit');

    // 6. "+ Add" for the headache.
    await tapKeyStarting('add_headache');
    if (find.byKey(const Key('add_headache')).evaluate().isEmpty) {
      await tap(
        find.textContaining(
          t('pieces.add_to').split('{').first.trim(),
          findRichText: true,
        ),
      );
    }
    await shot('09-add-menu-headache');
    await closeSheet();
    await back();

    // 7. A knee after a run: "+ Add" offers what fits it.
    await writeAndSave(words.knee);
    await showPieces();
    await shot('10-receipt-knee-run');
    final adds = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('add_') &&
          (w.key! as ValueKey<String>).value != 'add_day',
    );
    await tap(adds);
    await shot('11-add-menu-knee-run');
    await closeSheet();
    await back();

    // 8. A pain that names no place: "Where?" is answered on the body map.
    final models = <BodyLayer, BodyModel>{};
    await tester.runAsync(() async {
      for (final l in BodyLayer.values) {
        models[l] = BodyModel.parse(
          l,
          File(l.asset).readAsBytesSync().buffer.asByteData(),
        );
      }
    });
    Offset at(BodyCamera cam, List<double> p) {
      final canvas = find.byKey(const Key('body_map_canvas'));
      final frame = BodyFrame.build(
        models[BodyLayer.muscles]!,
        cam,
        tester.getSize(canvas),
      );
      return tester.getTopLeft(canvas) + frame.project(p).$1;
    }

    await writeAndSave(words.pain);
    await showPieces();
    await shot('15-receipt-where-ask');
    await tap(find.textContaining(t('pieces.ask.where'), findRichText: true));
    await settle(1500);
    await shot('16-where-map');
    if (find.byKey(const Key('body_map_canvas')).evaluate().isNotEmpty) {
      final pat = BodySpots.landmark('patella_left');
      await tester.tapAt(at(BodyCamera.whole(), [pat[0], pat[1], 0.06]));
      await settle(1200);
      await tester.tapAt(
        at(BodyCamera.of(BodyZone.knee, 'left', yaw: 0), [
          pat[0],
          pat[1] - 0.045,
          0.06,
        ]),
      );
      await settle(900);
      await shot('17-where-map-marked');
      await tapKey('piece_save');
      await settle(2000);
      await showPieces();
      await shot('18-receipt-with-map');
    }
    await back();

    // 9. History: the cards show the pieces.
    await tap(
      find.descendant(
        of: find.byKey(FloatingTabBar.barKey),
        matching: find.text(t('nav.history')),
      ),
    );
    await settle(1200);
    await shot('12-history');

    // 10. An old entry being changed: opened from History.
    await tap(find.textContaining(words.old2.split(',').first));
    await settle(1500);
    await shot('13-old-entry');
    await tap(find.byType(PieceChip));
    await shot('14-old-entry-edit');
    await closeSheet();
  });
}
