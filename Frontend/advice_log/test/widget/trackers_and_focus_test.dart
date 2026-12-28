import 'dart:io';

import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/pages/report/bloc/report_bloc.dart';
import 'package:advice_log/pages/report/widgets/focus_section.dart';
import 'package:advice_log/pages/trackers/today_trackers_card.dart';
import 'package:advice_log/pages/trackers/tracker_page.dart';
import 'package:advice_log/pages/trackers/tracker_widgets.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:advice_log/services/report_focus.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Own trackers on Today, and the focus option on the report page: what
/// free and Plus users see.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('trackers_widget');
    await Database.initForTesting(dir.path);
    await getIt.reset();
    registerServices();
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  void usePlus(bool on) {
    getIt.unregister<PlusService>();
    getIt.registerLazySingleton<PlusService>(
      () => PlusService(AppStoreGateway(), forced: on),
    );
  }

  Future<void> pump(WidgetTester tester, Widget child) async {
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
          child: Builder(
            builder: (context) => MaterialApp(
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              home: Scaffold(body: SingleChildScrollView(child: child)),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
  }

  /// Lets the Plus page open: its prices come from a store that never
  /// answers in a test, so it keeps a spinner (no pumpAndSettle).
  Future<void> openPlus(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Tracker painkillers() => Tracker(
    id: 'p',
    name: 'Painkillers',
    kind: TrackerKind.count,
    icon: 'pill',
    added: DateTime(2026, 11, 1),
  );

  // Storage writes can't finish inside the fake-async test zone, so the
  // data is written for real first and the taps that would write are left
  // to the repository tests.
  testWidgets('without trackers, a short invitation', (tester) async {
    usePlus(false);
    await pump(tester, const TodayTrackersCard());
    expect(find.text('Track something of your own'), findsOneWidget);
    // Under Me it stays: nothing to close.
    expect(find.byTooltip('Close'), findsNothing);
  });

  testWidgets('a ready-made tracker fills in the name and kind', (
    tester,
  ) async {
    usePlus(false);
    Tracker? made;
    await pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => made = await showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            builder: (_) => const TrackerEditor(),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('New tracker'), findsOneWidget);
    for (final name in [
      'Migraine day',
      'Painkillers',
      'Period day',
      'Mood',
      'Tiredness',
      'Coffee',
    ]) {
      expect(find.widgetWithText(ChoiceChip, name), findsOneWidget);
    }
    await tester.tap(find.text('Migraine day'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(made!.name, 'Migraine day');
    expect(made!.kind, TrackerKind.yesNo);
    expect(made!.icon, 'bolt');
  });

  testWidgets('one row a tracker, with today\'s value and its control', (
    tester,
  ) async {
    usePlus(false);
    final repo = getIt<TrackerRepository>();
    await tester.runAsync(() async {
      await repo.save(painkillers());
      await repo.save(
        Tracker(
          id: 'm',
          name: 'Migraine day',
          kind: TrackerKind.yesNo,
          added: DateTime(2026, 11, 1),
        ),
      );
      await repo.save(
        Tracker(
          id: 's',
          name: 'Mood',
          kind: TrackerKind.score,
          added: DateTime(2026, 11, 1),
        ),
      );
      await repo.setValue('p', 2);
      await repo.setValue('s', 7);
    });
    await pump(tester, const TodayTrackersCard());
    expect(find.text('Your trackers'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.byTooltip('One more: Painkillers'), findsOneWidget);
    expect(find.byTooltip('One less: Painkillers'), findsOneWidget);
    expect(find.byType(Switch), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    expect(find.text('7/10'), findsOneWidget);
    // Tap targets of at least 48.
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
  });

  testWidgets('without a plan or the trial, a new tracker opens the plans', (
    tester,
  ) async {
    usePlus(false);
    await tester.runAsync(() => getIt<TrackerRepository>().save(painkillers()));
    await pump(tester, const TodayTrackersCard());
    // The trackers already there stay.
    expect(find.text('Painkillers'), findsWidgets);
    await openPlus(tester, find.text('Add'));
    expect(
      find.text('New trackers come with a plan or the trial.'),
      findsOneWidget,
    );
    expect(find.text('New tracker'), findsNothing);
  });

  testWidgets('with Plus, more trackers; readings are not duplicated', (
    tester,
  ) async {
    usePlus(true);
    await tester.runAsync(() => getIt<TrackerRepository>().save(painkillers()));
    await pump(tester, const TodayTrackersCard());
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('New tracker'), findsOneWidget);
    // Painkillers is taken already: not offered again.
    expect(find.widgetWithText(ChoiceChip, 'Painkillers'), findsNothing);
    await tester.enterText(find.byType(TextField).first, 'Blood pressure');
    await tester.pumpAndSettle();
    expect(find.textContaining('is already tracked for you'), findsOneWidget);
    await tester.ensureVisible(find.text('Save'));
    final save = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Save'),
    );
    expect(save.onPressed, isNull);
  });

  testWidgets('the tracker page lists the days noted', (tester) async {
    usePlus(false);
    final repo = getIt<TrackerRepository>();
    await tester.runAsync(() async {
      await repo.save(painkillers());
      await repo.setValue('p', 3, day: DateTime(2026, 11, 20));
      await repo.setValue('p', 1, day: DateTime(2026, 11, 22));
    });
    await pump(
      tester,
      const SizedBox(height: 800, child: TrackerPage(trackerId: 'p')),
    );
    expect(find.text('Days noted'), findsOneWidget);
    expect(find.text('Fri 20 Nov 2026'), findsOneWidget);
    expect(find.text('Sun 22 Nov 2026'), findsOneWidget);
    expect(find.byTooltip('Delete'), findsNWidgets(2));
    expect(find.byTooltip('Delete tracker'), findsOneWidget);
  });

  group('focus on one complaint', () {
    ReportReadyState state({required bool plus}) => ReportReadyState(
      options: ReportOptions(
        from: DateTime(2026, 11, 6),
        to: DateTime(2026, 12, 5),
      ),
      presetDays: 30,
      entries: const [],
      availableDomains: const [],
      text: '',
      hasModel: false,
      canFocus: plus,
      focusChoices: const [
        FocusChoice('body:back', 'Back pain', 3),
        FocusChoice('body:leg', 'Sciatica', 2),
        FocusChoice('headache', 'Headache', 4),
      ],
    );

    Widget section(ReportReadyState s) => BlocProvider(
      create: (_) => ReportBloc(
        getIt<ChatRepository>(),
        getIt<CheckInRepository>(),
        getIt<SettingsRepository>(),
      ),
      child: FocusSection(state: s),
    );

    testWidgets('without a plan: the option, without a badge, opens the '
        'plans', (tester) async {
      usePlus(false);
      await pump(tester, section(state(plus: false)));
      expect(find.text('Focus on one complaint'), findsOneWidget);
      expect(find.text('Plus'), findsNothing);
      await openPlus(tester, find.text('Focus on one complaint'));
      expect(
        find.textContaining(
          'A report about one complaint or for one specialist',
        ),
        findsOneWidget,
      );
    });

    testWidgets('Plus: name it and choose the complaints', (tester) async {
      usePlus(true);
      ReportFocus? made;
      await pump(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => made = await showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              builder: (_) =>
                  FocusEditor(choices: state(plus: true).focusChoices),
            ),
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'For the physio');
      await tester.tap(find.text('Back pain'));
      await tester.tap(find.text('Sciatica'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(made!.name, 'For the physio');
      expect(made!.keys, ['body:back', 'body:leg']);
      expect(made!.labels, ['Back pain', 'Sciatica']);
    });

    testWidgets('Plus: saved ones to pick, and what it covers', (tester) async {
      usePlus(true);
      const physio = ReportFocus(
        id: 'p',
        name: 'For the physio',
        keys: ['body:back'],
        labels: ['Back pain'],
      );
      final s = ReportReadyState(
        options: ReportOptions(
          from: DateTime(2026, 11, 6),
          to: DateTime(2026, 12, 5),
          focus: physio,
        ),
        presetDays: 30,
        entries: const [],
        availableDomains: const [],
        text: '',
        hasModel: false,
        canFocus: true,
        focuses: const [physio],
      );
      await pump(tester, section(s));
      expect(find.text('Full report'), findsOneWidget);
      expect(find.text('For the physio'), findsOneWidget);
      expect(find.text('Covers: Back pain'), findsOneWidget);
      expect(find.text('Plus'), findsNothing);
    });
  });
}
