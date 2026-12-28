import 'dart:async';
import 'dart:io';

import 'package:advice_log/main.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/pages/chat/chat_page.dart';
import 'package:advice_log/pages/history/history_page.dart';
import 'package:advice_log/pages/move/move_week.dart';
import 'package:advice_log/pages/shell/shell_page.dart';
import 'package:advice_log/pages/write/write_sheet.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/health/health_source.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/noticed_feed.dart';
import 'package:advice_log/services/patterns/pattern_reader.dart';
import 'package:advice_log/services/patterns/spotted_patterns.dart';
import 'package:advice_log/services/patterns/thing_reader.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/soft_card.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../health/fake_health_source.dart';

/// What the screens are given to show, without reading any entries.
class _FakeFeed implements NoticedFeed {
  _FakeFeed(this.snapshot);

  final NoticedSnapshot snapshot;

  @override
  Listenable? get changed => null;

  @override
  Future<NoticedSnapshot> load() async => snapshot;
}

/// A model that never answers: whatever waits for it never ends.
class _NeverEngine implements LlmEngine {
  int asked = 0;

  @override
  LlmLocation get location => LlmLocation.device;

  @override
  String get displayName => 'Never';

  @override
  Future<String> chat({
    required String system,
    required List<LlmTurn> history,
    double? temperature,
    int? maxOutputTokens,
    void Function(String partial)? onPartial,
  }) {
    asked++;
    return Completer<String>().future;
  }

  @override
  Future<Map<String, dynamic>> json({
    required String system,
    required String prompt,
    required Map<String, dynamic> schema,
    int? maxOutputTokens,
  }) {
    asked++;
    return Completer<Map<String, dynamic>>().future;
  }
}

/// The redesigned screens: Home, the Write sheet, History, Doctor, Move.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('healthlog_redesign');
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

  void useFeed(NoticedSnapshot snapshot) {
    getIt.unregister<NoticedFeed>();
    getIt.registerLazySingleton<NoticedFeed>(() => _FakeFeed(snapshot));
  }

  Future<void> seed(WidgetTester tester, List<(int, String)> entries) =>
      tester.runAsync(() async {
        await getIt<SettingsRepository>().saveProfile(
          const UserProfile(name: 'Sam', onboardingComplete: true),
        );
        for (final (days, text) in entries) {
          final at = DateTime.now().subtract(Duration(days: days));
          final chat = await Database.createChat(title: text, createdAt: at);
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
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });
    await tester.pumpAndSettle();
  }

  Finder tab(String name) => find.descendant(
    of: find.byKey(FloatingTabBar.barKey),
    matching: find.text(name),
  );

  Finder homeList() => find.byType(Scrollable).first;

  // First: a screen test leaves app-wide work running in its fake clock.
  testWidgets('Write: saving never waits for a slow model', (tester) async {
    // The AI on this phone is installed but never answers.
    final engine = _NeverEngine();
    getIt.unregister<ThingReader>();
    getIt.registerLazySingleton<ThingReader>(() => ThingReader(() => engine));
    getIt.unregister<PatternReader>();
    getIt.registerLazySingleton<PatternReader>(
      () => PatternReader(() => engine),
    );
    await tester.runAsync(() async {
      final watch = Stopwatch()..start();
      // What the Write sheet's Save sends, as the entry page sends it.
      await getIt<ChatRepository>()
          .sendMessage(
            content: 'Headache behind my eyes since lunch',
            languageCode: 'en',
          )
          .timeout(const Duration(seconds: 10));
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    final stored = Database.getAllChats();
    expect(stored, hasLength(1));
    expect(
      Database.getMessagesForChat(stored.single.id).first.content,
      'Headache behind my eyes since lunch',
    );
  });

  group('Home', () {
    final link = SpottedLink(
      complaintId: 'cx:headache',
      thingId: 'th:little_water',
      observation:
          'Your headaches mostly came on days you drank very little water.',
      dates: [
        for (final d in [6, 4, 1])
          Days.start(DateTime.now().subtract(Duration(days: d))),
      ],
      byModel: false,
    );

    testWidgets('yesterday, one follow-up and the top noticed link', (
      tester,
    ) async {
      await seed(tester, [
        (1, 'Throbbing headache, hardly drank anything'),
        (2, 'Tired'),
        (4, 'Headache again'),
        (5, 'Fine day'),
        (6, 'Headache and a dry mouth'),
      ]);
      useFeed(
        NoticedSnapshot(
          entries: 5,
          items: [
            NoticedItem(
              sentence: link.observation,
              topic: TopicColor.drink,
              inReport: true,
              days: link.dates,
              link: link,
            ),
          ],
        ),
      );
      await pumpApp(tester);

      // Yesterday's entry as a quote, with one question.
      expect(find.text('YESTERDAY'), findsOneWidget);
      expect(
        find.text('“Throbbing headache, hardly drank anything”'),
        findsOneWidget,
      );
      expect(find.text('Headache: how is it today?'), findsOneWidget);
      for (final answer in ['Gone', 'Better', 'Same', 'Worse']) {
        expect(find.text(answer), findsOneWidget);
      }

      // What the app noticed: the sentence, never a tally, and that it is
      // in the doctor report.
      final insight = find.widgetWithText(InsightCard, link.observation);
      await tester.scrollUntilVisible(insight, 200, scrollable: homeList());
      expect(insight, findsOneWidget);
      expect(
        find.descendant(
          of: insight,
          matching: find.text('In your doctor report'),
        ),
        findsOneWidget,
      );
      // No AI offer on Home; it is on Everything noticed.
      expect(find.byKey(const Key('turn_on_ai')), findsNothing);
      expect(find.textContaining('to go'), findsNothing);

      // Everything noticed: leave it out of the report.
      await tapAndSettle(tester, insight);
      expect(find.text('Everything noticed'), findsOneWidget);
      expect(find.text(link.observation), findsOneWidget);
      expect(
        find.text("I've added this to your doctor's report to discuss."),
        findsOneWidget,
      );
      await tapAndSettle(tester, find.text('Leave out of report'));
      expect(ReportPatterns.leftOut(), contains(link.id));
      expect(find.text("Left out of your doctor's report."), findsOneWidget);
      expect(find.text('Add to report'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    for (final (name, snapshot, says, notSays, turnOn) in [
      (
        'AI on, no read got through yet',
        const NoticedSnapshot(items: [], entries: 6, modelOn: true),
        "Nothing stands out yet in the app's own list. The AI on this phone "
            "hasn't finished reading your entries yet.",
        "I've read your entries",
        false,
      ),
      (
        'AI on, a read got through',
        const NoticedSnapshot(
          items: [],
          entries: 6,
          byModel: true,
          modelOn: true,
        ),
        "I've read your entries and nothing stands out yet. I keep reading "
            'as you write.',
        "hasn't finished",
        false,
      ),
      (
        'no AI',
        const NoticedSnapshot(items: [], entries: 6),
        'Nothing stands out yet. I keep looking each time you write.',
        "I've read your entries",
        true,
      ),
    ]) {
      testWidgets('nothing noticed, $name: says only what happened', (
        tester,
      ) async {
        await seed(tester, [
          for (var d = 1; d <= 6; d++) (d, 'Fine day number $d'),
        ]);
        useFeed(snapshot);
        await pumpApp(tester);
        // Nothing to show: no card on Home, and no AI offer.
        expect(find.text("What I've noticed"), findsNothing);
        expect(find.byKey(const Key('turn_on_ai')), findsNothing);

        // History leads to what it says, and to the AI.
        await tapAndSettle(tester, tab('History'));
        final row = find.byKey(const Key('history_noticed'));
        await tester.scrollUntilVisible(
          row,
          300,
          scrollable: find
              .descendant(
                of: find.byType(HistoryPage),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tapAndSettle(tester, row);
        expect(find.text(says), findsOneWidget);
        expect(find.textContaining(notSays), findsNothing);
        expect(
          find.byKey(const Key('turn_on_ai')),
          turnOn ? findsOneWidget : findsNothing,
        );
      });
    }

    testWidgets('before 5 entries: no noticed card yet', (tester) async {
      await seed(tester, [(1, 'Headache'), (3, 'Back ache'), (4, 'Tired')]);
      useFeed(const NoticedSnapshot(items: [], entries: 3));
      await pumpApp(tester);
      expect(find.text("What I've noticed"), findsNothing);
      expect(find.textContaining('to go'), findsNothing);
    });
  });

  testWidgets('Write: the sheet closes and opens the entry at once', (
    tester,
  ) async {
    await seed(tester, const []);
    await pumpApp(tester);
    await tapAndSettle(tester, find.byKey(const Key('write_button')));
    expect(find.byType(WriteSheet), findsOneWidget);
    expect(find.byKey(const Key('write_day')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('write_text')),
      'Headache behind my eyes since lunch',
    );
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('write_save')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('write_save')));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    for (var i = 0; i < 20 && find.byType(ChatPage).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    // The sheet's closing animation.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(WriteSheet), findsNothing);
    expect(find.byType(ChatPage), findsOneWidget);
  });

  testWidgets('History: tap a day to see its entries', (tester) async {
    final now = DateTime.now();
    // Two entries in this month (or the last), on different days.
    await seed(tester, [(1, 'Throbbing headache'), (3, 'Stiff back today')]);
    await pumpApp(tester);
    await tapAndSettle(tester, tab('History'));

    // It opens on the newest entry's day.
    expect(find.textContaining('Throbbing headache'), findsWidgets);
    expect(find.textContaining('Stiff back today'), findsNothing);

    final day = now.subtract(const Duration(days: 3));
    final newest = now.subtract(const Duration(days: 1));
    if (day.month != newest.month) {
      await tapAndSettle(tester, find.byTooltip('Previous month'));
    }
    final date = DateFormat('EEEE d MMMM', 'en').format(day);
    final cell = find.bySemanticsLabel(RegExp('^${RegExp.escape(date)}:'));
    expect(cell, findsOneWidget);
    await tapAndSettle(tester, cell);
    expect(find.textContaining('Stiff back today'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Doctor: the report preview and one share button', (
    tester,
  ) async {
    await seed(tester, [(1, 'Throbbing headache'), (3, 'Stiff back')]);
    await pumpApp(tester);
    await tapAndSettle(tester, tab('Doctor'));
    expect(find.byKey(const Key('share_report')), findsOneWidget);
    expect(find.text('Share report'), findsOneWidget);
    for (final row in [
      'Patterns to discuss',
      'What changed',
      'Medicines & readings',
    ]) {
      expect(find.text(row), findsOneWidget);
    }
    await tester.scrollUntilVisible(
      find.text('My questions'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('My questions'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Move: two rings, and the goal can rest for a week', (
    tester,
  ) async {
    await seed(tester, [(1, 'Went for a 5 km run, felt good')]);
    await pumpApp(tester);
    await tapAndSettle(tester, tab('Move'));
    expect(find.text('Active days'), findsOneWidget);
    expect(find.text('Distance'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(Scaffold).last,
        matching: find.byType(ActivityRing),
      ),
      findsNWidgets(2),
    );

    final pause = find.byKey(const Key('pause_goal'));
    await tester.scrollUntilVisible(
      pause,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    final monday = Days.start(
      DateTime.now(),
    ).subtract(Duration(days: DateTime.now().weekday - 1));
    expect(MoveWeek.paused(monday), isFalse);
    await tapAndSettle(tester, pause);
    expect(MoveWeek.paused(monday), isTrue);
    expect(tester.widget<SwitchListTile>(pause).value, isTrue);
    expect(tester.takeException(), isNull);
  });
}
