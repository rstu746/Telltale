import 'dart:io';

import 'package:advice_log/main.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/pages/insights/insights_page.dart';
import 'package:advice_log/pages/medicines/medicines_page.dart';
import 'package:advice_log/pages/write/write_sheet.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/routes.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/app_lock_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/health/health_source.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:advice_log/services/reminder_service.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../health/fake_health_source.dart';

class _Auth implements Authenticator {
  bool succeeds = false;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<bool> authenticate(String reason) async => succeeds;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late _Auth auth;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('telltale_reminder_opens');
    await Database.initForTesting(dir.path);
    await getIt.reset();
    registerServices();
    getIt.unregister<HealthSource>();
    getIt.registerLazySingleton<HealthSource>(
      () => FakeSource(const [], available: false),
    );
    getIt.unregister<PlusService>();
    getIt.registerLazySingleton<PlusService>(
      () => PlusService(AppStoreGateway(), forced: true),
    );
    auth = _Auth();
    getIt.unregister<AppLockService>();
    getIt.registerLazySingleton<AppLockService>(() => AppLockService(auth));
    await getIt<SettingsRepository>().saveProfile(
      const UserProfile(name: '', onboardingComplete: true),
    );
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> start(WidgetTester tester, {String lang = 'en'}) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        EasyLocalization(
          path: 'assets/translations',
          supportedLocales: const [Locale('en', 'GB'), Locale('nl', 'NL')],
          fallbackLocale: const Locale('en', 'GB'),
          startLocale: lang == 'nl'
              ? const Locale('nl', 'NL')
              : const Locale('en', 'GB'),
          useOnlyLangCode: true,
          child: const MainApp(),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await settle(tester);
  }

  testWidgets('a medicine reminder opens Medicines', (tester) async {
    await start(tester);
    openFromNotification(ReminderService.medicinesPayload);
    await settle(tester);
    expect(find.byType(MedicinesPage), findsOneWidget);
  });

  testWidgets('the daily check-in opens Write, once', (tester) async {
    await start(tester);
    openFromNotification(ReminderService.checkInPayload);
    await settle(tester);
    expect(find.byType(WriteSheet), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Knee sore');
    // Tapped again while writing: the words stay as they are.
    openFromNotification(ReminderService.checkInPayload);
    await settle(tester);
    expect(find.byType(WriteSheet), findsOneWidget);
    expect(find.text('Knee sore'), findsOneWidget);
  });

  for (final lang in ['en', 'nl']) {
    testWidgets('the weekly one opens the last 7 days, by the name in its '
        'text ($lang)', (tester) async {
      await start(tester, lang: lang);
      openFromNotification(ReminderService.weekPayload);
      await settle(tester);
      expect(find.byType(InsightsPage), findsOneWidget);
      final chip = tester.widget<ChoiceChip>(
        find.widgetWithText(
          ChoiceChip,
          'insights.days'.tr(namedArgs: {'days': '7'}),
        ),
      );
      expect(chip.selected, isTrue);
      final page = 'noticed.trends'.tr();
      expect(find.widgetWithText(AppBar, page), findsOneWidget);
      final text = 'reminders.weekly_body'.tr(namedArgs: {'page': page});
      expect(text, contains('"$page"'));
      expect(text, isNot(anyOf(contains('Insights'), contains('Inzichten'))));
    });
  }

  testWidgets('the app was closed: it opens once the app is up', (
    tester,
  ) async {
    // Before anything is on screen.
    openFromNotification(ReminderService.medicinesPayload);
    await start(tester);
    expect(find.byType(MedicinesPage), findsOneWidget);
  });

  testWidgets('with the app lock on: the lock first, then the page', (
    tester,
  ) async {
    await tester.runAsync(() => Database.setSetting('appLockEnabled', true));
    openFromNotification(ReminderService.medicinesPayload);
    await start(tester);
    expect(find.text('lock.unlock'.tr()), findsOneWidget);
    expect(find.byType(MedicinesPage), findsNothing);

    auth.succeeds = true;
    await tester.tap(find.text('lock.unlock'.tr()));
    await settle(tester);
    expect(find.text('lock.unlock'.tr()), findsNothing);
    expect(find.byType(MedicinesPage), findsOneWidget);
  });

  testWidgets('a follow-up for a deleted entry only opens the app', (
    tester,
  ) async {
    await start(tester);
    openFromNotification('${ReminderService.chatPayloadPrefix}gone');
    await settle(tester);
    expect(appNavigatorKey.currentState!.canPop(), isFalse);
  });
}
