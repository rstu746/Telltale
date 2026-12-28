// Captures screens of the app running with the real on-device model.
// Skipped unless SCREENSHOT_DIR is set; needs an installed model:
//
//   xvfb-run flutter test integration_test/screenshots_test.dart -d linux \
//     --dart-define=SCREENSHOT_DIR=/tmp/shots
import 'dart:io';
import 'dart:ui' as ui;

import 'package:advice_log/main.dart';
import 'package:advice_log/pages/chat/widgets/message_bubble.dart';
import 'package:advice_log/models/ai_tone.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _dir = String.fromEnvironment('SCREENSHOT_DIR');
const _model = String.fromEnvironment(
  'TEST_MODEL',
  defaultValue: 'gemma-4-e2b',
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final boundary = GlobalKey();

  testWidgets(
    'screens with the on-device model',
    (tester) async {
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
        await settle(600);
        await tester.runAsync(() async {
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await render.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(
            '$_dir/$name.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
        });
        // ignore: avoid_print
        print('saved $name');
      }

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder.first);
        await tester.pump();
        await tester.tap(finder.first);
        await settle();
      }

      await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('healthlog_shots');
        await Database.initForTesting(dir.path);
        registerServices();
        final settings = getIt<SettingsRepository>();
        await settings.setOnDeviceModelId(_model);
        await settings.saveProfile(
          const UserProfile(
            name: 'Sam',
            tone: AiTone.empathetic,
            onboardingComplete: true,
          ),
        );
        await getIt<OnDeviceModelService>().initialize();
        await EasyLocalization.ensureInitialized();
      });
      expect(getIt<OnDeviceModelService>().state.value.isReady, isTrue);

      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: EasyLocalization(
            path: 'assets/translations',
            supportedLocales: const [Locale('en', 'GB'), Locale('nl', 'NL')],
            fallbackLocale: const Locale('en', 'GB'),
            startLocale: const Locale('en', 'GB'),
            useOnlyLangCode: true,
            child: const MainApp(),
          ),
        ),
      );
      await settle(1500);
      await shot('ondevice-01-home');

      // A log answered by the on-device model.
      await tap(find.text('My back hurts'));
      await settle(800);
      await tap(find.byTooltip('Send'));
      // Wait for the streamed reply to finish (classification card appears).
      var partialShot = false;
      for (var i = 0; i < 240 && find.text('Correct').evaluate().isEmpty; i++) {
        await settle(500);
        if (!partialShot && find.textContaining('?').evaluate().isNotEmpty) {
          // ignore: avoid_print
          print('streaming...');
        }
        partialShot = true;
      }
      await shot('ondevice-02-chat');
      // The guided fallback starts with this phrase; the model must not.
      expect(find.textContaining("I've added this to your log"), findsNothing);

      await tester.enterText(
        find.byType(TextField),
        'Since yesterday, after lifting boxes. About 6/10.',
      );
      await settle();
      await tap(find.byTooltip('Send'));
      for (var i = 0; i < 240; i++) {
        await settle(500);
        if (find.byType(CircularProgressIndicator).evaluate().isEmpty &&
            find.textContaining('Since yesterday').evaluate().isNotEmpty) {
          break;
        }
      }
      await settle(1500);
      await shot('ondevice-03-chat-followup');
      final bubbles = tester
          .widgetList<MessageBubble>(find.byType(MessageBubble))
          .where((b) => !b.isUser)
          .map((b) => b.content)
          .toList();
      expect(bubbles.length, 2);
      expect(bubbles[1], isNot(bubbles[0]));

      await tap(find.byTooltip('Back'));
      await settle(800);
      await tap(find.byTooltip('Me'));
      await tester.ensureVisible(find.text('Qwen 2.5 1.5B'));
      await settle();
      await shot('ondevice-04-settings');
    },
    skip: _dir.isEmpty,
    timeout: const Timeout(Duration(minutes: 20)),
  );
}
