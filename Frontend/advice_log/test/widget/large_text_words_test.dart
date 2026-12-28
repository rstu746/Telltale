import 'dart:io';

import 'package:advice_log/pages/home/home_page.dart';
import 'package:advice_log/pages/onboarding/onboarding_page.dart';
import 'package:advice_log/pages/shell/shell_page.dart';
import 'package:advice_log/routes.dart';
import 'package:advice_log/main.dart';
import 'package:advice_log/models/ai_tone.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/health/health_source.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../health/fake_health_source.dart';

/// With the app's own font: the tab labels fit, and no word in a large
/// heading or on an onboarding button is cut in two at 2x text.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUpAll(() async {
    final font = FontLoader('PlusJakartaSans');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
      font.addFont(
        File(
          'assets/fonts/PlusJakartaSans-$w.ttf',
        ).readAsBytes().then(ByteData.sublistView),
      );
    }
    await font.load();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
    await initializeDateFormatting();
    dir = await Directory.systemTemp.createTemp('large_text');
    await Database.initForTesting(dir.path);
    await getIt.reset();
    registerServices();
    getIt.unregister<HealthSource>();
    getIt.registerLazySingleton<HealthSource>(
      () => FakeSource(const [], available: false),
    );
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> start(
    WidgetTester tester,
    Locale locale, {
    required double width,
    double text = 1,
    bool onboarded = false,
  }) async {
    tester.view.physicalSize = Size(width * 2, 1400);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.runAsync(() async {
      if (onboarded) {
        await getIt<SettingsRepository>().saveProfile(
          const UserProfile(
            name: '',
            tone: AiTone.empathetic,
            onboardingComplete: true,
          ),
        );
      }
      await tester.pumpWidget(
        EasyLocalization(
          path: 'assets/translations',
          supportedLocales: const [Locale('en', 'GB'), Locale('nl', 'NL')],
          fallbackLocale: const Locale('en', 'GB'),
          startLocale: locale,
          useOnlyLangCode: true,
          child: const MainApp(),
        ),
      );
    });
    await settle(tester);
  }

  /// Words of [f]'s texts that run over two lines.
  List<String> cutWords(WidgetTester tester, Finder f) {
    final out = <String>[];
    for (final p in tester.renderObjectList<RenderParagraph>(
      find.descendant(of: f, matching: find.byType(RichText)),
    )) {
      final text = p.text.toPlainText();
      for (final m in RegExp(r'\S+').allMatches(text)) {
        final lines = {
          for (final b in p.getBoxesForSelection(
            TextSelection(baseOffset: m.start, extentOffset: m.end),
          ))
            b.top.round(),
        };
        if (lines.length > 1) out.add(m.group(0)!);
      }
    }
    return out;
  }

  const locales = [Locale('en', 'GB'), Locale('nl', 'NL')];

  for (final locale in locales) {
    for (final width in [375.0, 390.0]) {
      testWidgets('$locale tab labels fit at $width', (tester) async {
        await start(tester, locale, width: width, onboarded: true);
        final bar = find.byKey(FloatingTabBar.barKey);
        for (final tab in [...Routes.tabs, Routes.write]) {
          final label = find.descendant(
            of: bar,
            matching: find.text(tab.name.tr()),
          );
          // Also in the heavier style of the open tab.
          if (tab != Routes.write) {
            await tester.tap(label, warnIfMissed: false);
            await settle(tester);
          }
          final p = tester.renderObject<RenderParagraph>(
            find.descendant(of: label, matching: find.byType(RichText)),
          );
          expect(
            p.getMaxIntrinsicWidth(double.infinity),
            lessThanOrEqualTo(p.constraints.maxWidth),
            reason: p.text.toPlainText(),
          );
        }
      });
    }

    testWidgets('$locale onboarding at 2x text', (tester) async {
      await start(tester, locale, width: 375, text: 2);
      final page = find.byType(OnboardingPage);
      Finder title() => find.descendant(
        of: page,
        matching: find.byWidgetPredicate(
          (w) => w is Text && w.style?.fontSize == 28,
        ),
      );
      final box = find.byType(Checkbox);
      for (var step = 0; step < 4; step++) {
        expect(title(), findsWidgets);
        expect(cutWords(tester, title()), isEmpty);
        for (final type in [FilledButton, OutlinedButton]) {
          expect(cutWords(tester, find.byType(type)), isEmpty);
        }
        if (step == 0) {
          await tester.scrollUntilVisible(
            box,
            200,
            scrollable: find.byType(Scrollable).last,
          );
          await tester.ensureVisible(box);
          await tester.pump();
          await tester.tap(box);
          await settle(tester);
        }
        if (step < 3) {
          await tester.tap(
            find.widgetWithText(FilledButton, 'common.continue'.tr()),
          );
          await settle(tester);
        }
      }
    });

    testWidgets('$locale greeting at 2x text', (tester) async {
      await start(tester, locale, width: 375, text: 2, onboarded: true);
      final greeting = find.descendant(
        of: find.byType(HomePage),
        matching: find.byWidgetPredicate(
          (w) => w is Text && w.style?.fontSize == 28,
        ),
      );
      expect(greeting, findsOneWidget);
      expect(cutWords(tester, greeting), isEmpty);
    });
  }
}
