import 'dart:io';

import 'package:advice_log/pages/history/history_page.dart';
import 'package:advice_log/pages/shell/shell_page.dart';
import 'package:advice_log/main.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/pages/insights/widgets/readings_card.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/conditions.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/health/health_source.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../health/fake_health_source.dart';

/// The Readings card in Insights, from readings typed into entries.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('healthlog_readings_widget');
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

  Future<void> entry(int daysAgo, String text) async {
    final at = DateTime.now().subtract(Duration(days: daysAgo));
    final chat = await Database.createChat(title: text, createdAt: at);
    await Database.updateChat(
      chat.copyWith(domainId: 'heart', tag: 'Blood pressure'),
    );
    await Database.createMessage(
      chatId: chat.id,
      content: text,
      isByUser: true,
      timestamp: at,
    );
  }

  testWidgets('Trends shows the readings, no reference and no verdict', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    await tester.runAsync(() async {
      await getIt<SettingsRepository>().saveProfile(
        const UserProfile(name: 'Sam', onboardingComplete: true),
      );
      await Conditions.add('Diabetes type 2');
      await entry(
        3,
        'Fasting glucose this morning 7.8 mmol/L. Blood pressure 148/92, '
        'pulse 71.',
      );
      await entry(
        1,
        'Blood pressure this morning 152/94, pulse 68. Fasting glucose 6.9.',
      );
      await tester.pumpWidget(
        EasyLocalization(
          path: 'assets/translations',
          supportedLocales: const [Locale('en', 'GB'), Locale('nl', 'NL')],
          fallbackLocale: const Locale('en', 'GB'),
          startLocale: const Locale('en', 'GB'),
          useOnlyLangCode: true,
          child: const MainApp(),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    // Trends and charts: History, "What I've noticed", then the row at the
    // bottom.
    await tester.tap(
      find.descendant(
        of: find.byKey(FloatingTabBar.barKey),
        matching: find.text('History'),
      ),
    );
    await tester.pumpAndSettle();
    for (final (i, step) in [
      find.byKey(const Key('history_noticed')),
      find.text('Trends and charts'),
    ].indexed) {
      await tester.scrollUntilVisible(
        step,
        200,
        scrollable: i == 0
            ? find
                  .descendant(
                    of: find.byType(HistoryPage),
                    matching: find.byType(Scrollable),
                  )
                  .first
            : find.byType(Scrollable).last,
      );
      await tester.ensureVisible(step);
      await tester.pumpAndSettle();
      await tester.tap(step);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
    }

    await tester.scrollUntilVisible(
      find.text('Readings'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    // "Blood pressure" can also be a counted complaint above the card.
    expect(
      find.descendant(
        of: find.byType(ReadingsCard),
        matching: find.text('Blood pressure'),
      ),
      findsOneWidget,
    );
    expect(find.text('152/94 mmHg', findRichText: true), findsOneWidget);
    expect(find.text('2 readings · average 150/93'), findsOneWidget);
    // No verdict and no reference value: what the numbers mean is for
    // the doctor.
    expect(find.textContaining('Your average'), findsNothing);
    expect(find.textContaining('Reference'), findsNothing);
    expect(find.textContaining('InformedHealth'), findsNothing);
    expect(find.textContaining('Home series'), findsNothing);
    // The large chart says which line is which.
    expect(find.text('Top number'), findsOneWidget);
    expect(find.text('Bottom number'), findsOneWidget);
    // The chart can be read out.
    expect(
      find.bySemanticsLabel(
        RegExp(
          r'Blood pressure: 2 readings from .*, latest 152/94, average 150/93',
        ),
      ),
      findsOneWidget,
    );
    // Glucose belongs to the diabetes.
    await tester.scrollUntilVisible(
      find.text('Glucose · Diabetes type 2'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Glucose · Diabetes type 2'), findsOneWidget);
    semantics.dispose();
  });
}
