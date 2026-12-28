import 'dart:io';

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

/// Shared set-up for the launch screen tests: the whole app with its own
/// font, on a phone of a given size.
const english = Locale('en', 'GB');
const dutch = Locale('nl', 'NL');

/// iPhone 13/14 and iPhone SE, with their status bar, home indicator and
/// keyboard.
const phones = [
  (size: Size(390, 844), top: 47.0, bottom: 34.0, keyboard: 336.0),
  (size: Size(375, 667), top: 20.0, bottom: 0.0, keyboard: 260.0),
];

typedef Phone = ({Size size, double top, double bottom, double keyboard});

/// Call inside `main`: the font, an empty journal and fresh services.
void useLaunchApp() {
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
    dir = await Directory.systemTemp.createTemp('launch');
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
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> startApp(
  WidgetTester tester, {
  Locale locale = english,
  Phone? phone,
  double text = 1,
  bool onboarded = true,
}) async {
  final p = phone ?? phones.first;
  tester.view.physicalSize = p.size * 2;
  tester.view.devicePixelRatio = 2;
  tester.view.padding = FakeViewPadding(top: p.top * 2, bottom: p.bottom * 2);
  tester.view.viewPadding = tester.view.padding;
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
        supportedLocales: const [english, dutch],
        fallbackLocale: english,
        startLocale: locale,
        useOnlyLangCode: true,
        child: const MainApp(),
      ),
    );
  });
  await settle(tester);
}

/// The keyboard open, [height] points high.
Future<void> showKeyboard(WidgetTester tester, double height) async {
  tester.view.viewInsets = FakeViewPadding(bottom: height * 2);
  tester.view.padding = FakeViewPadding(top: tester.view.viewPadding.top);
  await settle(tester);
}

Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await settle(tester);
  await tester.tap(finder);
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
