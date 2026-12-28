import 'dart:io';

import 'package:advice_log/main.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/pages/history/history_page.dart';
import 'package:advice_log/pages/shell/shell_page.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/health/health_source.dart';
import 'package:advice_log/services/visits.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../health/fake_health_source.dart';

/// The tabs (Home, History, Write, Doctor, Move), "Me" behind the
/// profile button, and every screen at the largest text size.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('healthlog_shell');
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

  Future<void> seed(WidgetTester tester) => tester.runAsync(() async {
    await getIt<SettingsRepository>().saveProfile(
      const UserProfile(name: 'Sam', onboardingComplete: true),
    );
    for (final (days, text) in [
      (1, 'Throbbing headache this afternoon, lots of coffee'),
      (3, 'Headache again after coffee'),
      (5, 'Stiff back and a headache'),
    ]) {
      final at = DateTime.now().subtract(Duration(days: days));
      final chat = await Database.createChat(title: 'Headache', createdAt: at);
      await Database.updateChat(
        chat.copyWith(domainId: 'headache', tag: 'Headache', severity: 3),
      );
      await Database.createMessage(
        chatId: chat.id,
        content: text,
        isByUser: true,
        timestamp: at,
      );
    }
  });

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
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
  }

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(finder);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
  }

  Finder tab(String name) => find.descendant(
    of: find.byKey(FloatingTabBar.barKey),
    matching: find.text(name),
  );

  testWidgets('Home: the last entry first, no 30-day counts', (tester) async {
    await seed(tester);
    await pumpApp(tester);
    expect(find.text('YESTERDAY'), findsOneWidget);
    expect(
      find.text('“Throbbing headache this afternoon, lots of coffee”'),
      findsOneWidget,
    );
    // Nothing noticed yet, so no card for it.
    expect(find.text("What I've noticed"), findsNothing);
    expect(find.textContaining('to go'), findsNothing);
    expect(find.text('Last 30 days'), findsNothing);
    expect(find.text('Daily check-in'), findsNothing);
  });

  testWidgets('Trends: coverage first, then the counts', (tester) async {
    await seed(tester);
    await pumpApp(tester);
    await tapAndSettle(tester, tab('History'));
    await tester.scrollUntilVisible(
      find.byKey(const Key('history_noticed')),
      300,
      scrollable: find
          .descendant(
            of: find.byType(HistoryPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tapAndSettle(tester, find.byKey(const Key('history_noticed')));
    expect(find.text('Everything noticed'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Trends and charts'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tapAndSettle(tester, find.text('Trends and charts'));
    final coverage = find.text('Logged on 3 of 30 days');
    final counted = find.text('What was counted');
    expect(coverage, findsOneWidget);
    expect(counted, findsOneWidget);
    expect(
      tester.getTopLeft(coverage).dy,
      lessThan(tester.getTopLeft(counted).dy),
    );
    await tester.scrollUntilVisible(
      find.text('Patterns over time'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Patterns over time'), findsOneWidget);
    // No general self-care tips any more.
    expect(find.text('What may help'), findsNothing);
  });

  testWidgets('Doctor: a note on what the doctor said starts a new period', (
    tester,
  ) async {
    await seed(tester);
    await pumpApp(tester);
    await tapAndSettle(tester, tab('Doctor'));
    expect(find.text('Share report'), findsOneWidget);
    expect(find.text('Patterns to discuss'), findsOneWidget);
    expect(find.text('What changed'), findsOneWidget);
    expect(find.text('Medicines & readings'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Add a note'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tapAndSettle(tester, find.text('Add a note'));
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Keep a headache diary for six weeks',
    );
    await tapAndSettle(tester, find.text('Save'));
    expect(find.text('Saved. The next report starts from today.'), findsOne);
    expect(Visits.notes.single.text, 'Keep a headache diary for six weeks');
    final now = DateTime.now();
    expect(Visits.lastVisit, DateTime(now.year, now.month, now.day));
    await tester.scrollUntilVisible(
      find.text('Keep a headache diary for six weeks'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.scrollUntilVisible(
      find.textContaining('since your last visit'),
      -200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.textContaining('since your last visit'), findsOneWidget);
  });

  testWidgets('Me opens from the profile button on Home', (tester) async {
    await seed(tester);
    await pumpApp(tester);
    await tapAndSettle(tester, find.byTooltip('Me'));
    expect(find.text('MY HEALTH'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Me'), findsOneWidget);
    expect(find.text('MY HEALTH'), findsNothing);
  });

  testWidgets('every tab and Me work at the largest text size', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await seed(tester);
    await pumpApp(tester);

    Future<void> scrollThrough() async {
      final list = find.byType(Scrollable);
      if (list.evaluate().isEmpty) return;
      for (var i = 0; i < 12; i++) {
        await tester.drag(list.last, const Offset(0, -600));
        await tester.pumpAndSettle();
      }
    }

    // Me first, while the profile button is in view.
    await tapAndSettle(tester, find.byTooltip('Me'));
    await scrollThrough();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await scrollThrough();
    for (final name in ['History', 'Doctor', 'Move', 'Home']) {
      await tapAndSettle(tester, tab(name));
      await scrollThrough();
    }
    // The Write sheet too.
    await tapAndSettle(tester, find.byKey(const Key('write_button')));
    await scrollThrough();
    // An overflow is reported as an exception and fails the test.
    expect(tester.takeException(), isNull);
  });
}
