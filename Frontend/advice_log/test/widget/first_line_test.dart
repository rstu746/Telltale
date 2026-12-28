import 'dart:async';
import 'dart:io';

import 'package:advice_log/main.dart';
import 'package:advice_log/pages/shell/shell_page.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/first_line.dart';
import 'package:advice_log/services/health/health_source.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../health/fake_health_source.dart';

/// The App Store: answers when the test says so.
class _Store implements StoreGateway {
  final _events = StreamController<List<StoreEvent>>.broadcast();

  void answer(PurchaseStatus status) => _events.add([
    StoreEvent(
      PlusPlan.trial.productId,
      status,
      clock.now(),
      original: clock.now(),
    ),
  ]);

  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<List<PlusOffer>> offers() async => const [
    PlusOffer(PlusPlan.trial, '£0.00'),
  ];
  @override
  Future<void> buy(PlusOffer offer) async {}
  @override
  Future<void> restore() async {}
  @override
  Stream<List<StoreEvent>> get events => _events.stream;
}

/// The line written in onboarding is saved once the trial is active, and
/// is never lost before that.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late _Store store;
  const line = 'Made up headache since this morning';

  setUp(() async {
    // Loaded files cached by an earlier test belong to its fake clock.
    rootBundle.clear();
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
    await initializeDateFormatting();
    dir = await Directory.systemTemp.createTemp('first_line');
    await Database.initForTesting(dir.path);
    await getIt.reset();
    registerServices();
    getIt.unregister<HealthSource>();
    getIt.registerLazySingleton<HealthSource>(
      () => FakeSource(const [], available: false),
    );
    store = _Store();
    getIt.unregister<PlusService>();
    getIt.registerSingleton<PlusService>(PlusService(store)..start());
  });

  tearDown(() => dir.delete(recursive: true));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 25; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pump();
    await tester.runAsync(() => tester.tap(f));
    await settle(tester);
  }

  Future<void> start(WidgetTester tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(
      () => tester.pumpWidget(
        EasyLocalization(
          key: UniqueKey(),
          path: 'assets/translations',
          supportedLocales: const [Locale('en', 'GB'), Locale('nl', 'NL')],
          fallbackLocale: const Locale('en', 'GB'),
          startLocale: const Locale('en', 'GB'),
          useOnlyLangCode: true,
          child: const MainApp(),
        ),
      ),
    );
    await settle(tester);
  }

  /// Closes the app and lets it finish what it was writing.
  Future<void> stop(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  }

  /// Here, not in tearDown: a write begun by a frame of this test can only
  /// finish while its frames still run.
  Future<void> close(WidgetTester tester) async {
    await stop(tester);
    var closed = false;
    unawaited(Hive.close().then((_) => closed = true));
    for (var i = 0; i < 20 && !closed; i++) {
      await settle(tester);
    }
    expect(closed, isTrue);
  }

  /// Through onboarding with [line], to where the App Store asks.
  Future<void> onboard(WidgetTester tester, [String text = line]) async {
    await start(tester);
    await tap(tester, find.byType(Checkbox));
    for (var i = 0; i < 3; i++) {
      await tap(tester, find.widgetWithText(FilledButton, 'Continue'));
    }
    await tester.enterText(find.byType(TextFormField), text);
    await tap(tester, find.text('Start the free trial'));
    expect(find.byTooltip('Send'), findsOneWidget);
  }

  Future<void> answer(WidgetTester tester, PurchaseStatus status) async {
    await tester.runAsync(() async => store.answer(status));
    await settle(tester);
  }

  Future<void> back(WidgetTester tester) async {
    await tester.runAsync(() async {
      tester.state<NavigatorState>(find.byType(Navigator).last).pop();
    });
    await settle(tester);
  }

  int entries() => Database.getAllChats().length;

  /// What the user's entries say, one per message.
  List<String> texts() => [
    for (final c in Database.getAllChats())
      for (final m in Database.getMessagesForChat(c.id))
        if (m.isByUser) m.content,
  ];

  Finder field() => find.byType(TextField).last;

  /// One entry, now and after a restart, and nothing left waiting.
  Future<void> expectOne(WidgetTester tester, String text) async {
    expect(texts(), [text]);
    await stop(tester);
    await start(tester);
    await settle(tester);
    expect(texts(), [text]);
    expect(FirstLine.waiting, isNull);
    await close(tester);
  }

  testWidgets('the trial starts: the line is saved without another tap', (
    tester,
  ) async {
    await onboard(tester);
    expect(entries(), 0);
    await answer(tester, PurchaseStatus.purchased);
    expect(entries(), 1);
    expect(find.text(line), findsWidgets);
    // Once.
    if (find.byType(ShellPage).evaluate().isEmpty) await back(tester);
    await settle(tester);
    expect(entries(), 1);
    await close(tester);
  });

  testWidgets('cancelled, back and restarted: the line waits in Write, and '
      'is saved when the trial starts later', (tester) async {
    await onboard(tester);
    await answer(tester, PurchaseStatus.canceled);
    expect(entries(), 0);
    await back(tester);
    await stop(tester);
    await start(tester);
    expect(find.byKey(const Key('write_button')), findsOneWidget);

    await tap(tester, find.byKey(const Key('write_button')));
    expect(find.widgetWithText(TextField, line), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, line), '$line, 4/10');
    await back(tester);
    expect(entries(), 0);

    await answer(tester, PurchaseStatus.purchased);
    expect(entries(), 1);
    expect(find.text('$line, 4/10'), findsWidgets);
    await stop(tester);
    await start(tester);
    await tap(tester, find.byKey(const Key('write_button')));
    expect(find.widgetWithText(TextField, '$line, 4/10'), findsNothing);
    expect(entries(), 1);
    await close(tester);
  });

  testWidgets('changed in the log, the trial starts, back: once, as changed', (
    tester,
  ) async {
    await onboard(tester);
    await answer(tester, PurchaseStatus.canceled);
    await tester.enterText(field(), '$line, 6/10');
    await answer(tester, PurchaseStatus.purchased);
    // Still being changed: not sent by itself.
    expect(texts(), isEmpty);
    await back(tester);
    await settle(tester);
    await expectOne(tester, '$line, 6/10');
  });

  testWidgets('changed in the log, back, and only then the trial starts', (
    tester,
  ) async {
    await onboard(tester);
    await answer(tester, PurchaseStatus.canceled);
    await tester.enterText(field(), '$line, 6/10');
    await back(tester);
    await answer(tester, PurchaseStatus.purchased);
    await settle(tester);
    await expectOne(tester, '$line, 6/10');
  });

  testWidgets('emptied in the log: nothing is saved', (tester) async {
    await onboard(tester);
    await answer(tester, PurchaseStatus.canceled);
    await tester.enterText(field(), '');
    await answer(tester, PurchaseStatus.purchased);
    await back(tester);
    await settle(tester);
    expect(texts(), isEmpty);
    expect(FirstLine.waiting, isNull);
    await close(tester);
  });

  // Back at different moments of the sending.
  for (final frames in [0, 1, 2, 4, 8]) {
    testWidgets('back $frames frames after the trial starts: one entry', (
      tester,
    ) async {
      await onboard(tester);
      await tester.runAsync(() async => store.answer(PurchaseStatus.purchased));
      for (var i = 0; i < frames; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      await back(tester);
      await settle(tester);
      await expectOne(tester, line);
    });
  }

  for (final save in [true, false]) {
    testWidgets('changed in the Write sheet while the trial starts, '
        '${save ? 'saved' : 'closed'}: one entry', (tester) async {
      await onboard(tester);
      await answer(tester, PurchaseStatus.canceled);
      await back(tester);
      await tap(tester, find.byKey(const Key('write_button')));
      await tester.enterText(field(), '$line, 4/10');
      await answer(tester, PurchaseStatus.purchased);
      expect(texts(), isEmpty);
      if (save) {
        await tap(tester, find.text('Save'));
      } else {
        await back(tester);
      }
      await settle(tester);
      await expectOne(tester, '$line, 4/10');
    });
  }

  testWidgets('the app closes before the App Store answers', (tester) async {
    await onboard(tester);
    await stop(tester);
    await answer(tester, PurchaseStatus.purchased);
    await start(tester);
    await settle(tester);
    await expectOne(tester, line);
  });
}
