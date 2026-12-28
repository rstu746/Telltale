import 'dart:io';

import 'package:advice_log/main.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/pages/chat/widgets/clarify_card.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/pages/home/noticed_page.dart';
import 'package:advice_log/pages/shell/shell_page.dart';
import 'package:advice_log/pages/write/write_sheet.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/health/health_source.dart';
import 'package:advice_log/services/noticed_feed.dart';
import 'package:advice_log/services/patterns/link_reactions.dart';
import 'package:advice_log/services/patterns/pattern_reader.dart';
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

/// "Anything else today?" on the Write sheet, the taps on History, and
/// reacting to a noticed link on Home and in Everything noticed.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('healthlog_day_things_ui');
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

  Future<List<String>> seed(
    WidgetTester tester,
    List<(int, String)> entries,
  ) async {
    final ids = <String>[];
    await tester.runAsync(() async {
      await getIt<SettingsRepository>().saveProfile(
        const UserProfile(name: 'Sam', onboardingComplete: true),
      );
      // In the trial: entries can be written.
      await Database.setSetting(
        'trialStarted',
        DateTime.now().toIso8601String(),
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
        ids.add(chat.id);
      }
    });
    return ids;
  }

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

  // First: sending leaves app-wide work running in the fake clock.
  testWidgets('Write: what was tapped is kept with the new entry', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await getIt<ChatRepository>()
          .sendMessage(
            content: 'Headache behind my eyes since lunch',
            languageCode: 'en',
            things: ['water_little', 'meal_skipped'],
          )
          .timeout(const Duration(seconds: 10));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    final chat = Database.getAllChats().single;
    expect(EntryThings.tapped(chat.id), ['water_little', 'meal_skipped']);
  });

  testWidgets('Write: one row of chips, handed back with the words', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    WriteResult? result;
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
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () async {
                      result = await showModalBottomSheet<WriteResult>(
                        context: context,
                        isScrollControlled: true,
                        builder: (_) => const WriteSheet(),
                      );
                    },
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    await tapAndSettle(tester, find.text('open'));
    expect(find.text('Anything else today?'), findsOneWidget);
    // Water takes two choices, in the same row.
    await tapAndSettle(tester, find.byKey(const Key('quick_water')));
    expect(find.text('Water:'), findsOneWidget);
    expect(find.text('Plenty of water'), findsOneWidget);
    await tapAndSettle(tester, find.byKey(const Key('quick_water_little')));
    expect(find.text('Anything else today?'), findsOneWidget);
    expect(find.text('Little water'), findsOneWidget);
    // A skipped meal is one tap; a second tap takes it off again.
    await tapAndSettle(tester, find.byKey(const Key('quick_meal')));
    await tapAndSettle(tester, find.byKey(const Key('quick_stress')));
    await tapAndSettle(tester, find.byKey(const Key('quick_stress')));
    await tester.enterText(
      find.byKey(const Key('write_text')),
      'Headache behind my eyes since lunch',
    );
    await tester.pump();
    await tapAndSettle(tester, find.byKey(const Key('write_save')));
    expect(result?.text, 'Headache behind my eyes since lunch');
    expect(result?.things, ['water_little', 'meal_skipped']);
    expect(tester.takeException(), isNull);
  });

  for (final (lang, question, answers) in [
    (
      'en',
      'How much water did you drink today?',
      ['A little', 'Normal', 'Plenty', 'Skip'],
    ),
    (
      'nl',
      'Hoeveel water heb je vandaag gedronken?',
      ['Weinig', 'Normaal', 'Veel', 'Overslaan'],
    ),
  ]) {
    testWidgets('Receipt: one question about the day, in $lang', (
      tester,
    ) async {
      final tapped = <ClarifyAnswer>[];
      await tester.pumpWidget(
        EasyLocalization(
          path: 'assets/translations',
          supportedLocales: const [Locale('en', 'GB'), Locale('nl', 'NL')],
          fallbackLocale: const Locale('en', 'GB'),
          startLocale: lang == 'nl'
              ? const Locale('nl', 'NL')
              : const Locale('en', 'GB'),
          useOnlyLangCode: true,
          child: Builder(
            builder: (context) => MaterialApp(
              locale: context.locale,
              supportedLocales: context.supportedLocales,
              localizationsDelegates: context.localizationDelegates,
              home: Scaffold(
                body: ClarifyCard(
                  question: const ClarifyQuestion(
                    ClarifyKind.dayThing,
                    Topic(HealthDomain.headache, 'Headache'),
                    [],
                    what: 'water',
                    options: ['little', 'normal', 'plenty'],
                  ),
                  onAnswer: tapped.add,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      expect(find.text(question), findsOneWidget);
      for (final a in answers) {
        expect(find.text(a), findsOneWidget);
      }
      await tester.tap(find.text(answers.first));
      expect(tapped.single.option, 'little');
      // No count anywhere in it.
      expect(find.textContaining(RegExp(r'\d')), findsNothing);
    });
  }

  testWidgets('History: what was tapped shows on the entry, and can go', (
    tester,
  ) async {
    final ids = await seed(tester, [(1, 'Throbbing headache')]);
    await tester.runAsync(
      () => EntryThings.setTapped(ids.single, ['water_little', 'sleep_short']),
    );
    await pumpApp(tester);
    await tapAndSettle(tester, tab('History'));
    expect(find.text('Little water'), findsOneWidget);
    expect(find.text('Short night'), findsOneWidget);
    await tapAndSettle(tester, find.byTooltip('Remove Little water'));
    expect(find.text('Little water'), findsNothing);
    expect(EntryThings.tapped(ids.single), ['sleep_short']);
    expect(tester.takeException(), isNull);
  });

  group('a noticed link', () {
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
    const contrast =
        'On days you mentioned drinking plenty of water, it rarely came.';
    NoticedSnapshot snapshot() => NoticedSnapshot(
      entries: 6,
      items: [
        NoticedItem(
          sentence: link.observation,
          contrast: contrast,
          topic: TopicColor.drink,
          inReport: true,
          days: link.dates,
          link: link,
        ),
      ],
    );

    Future<Finder> homeCard(WidgetTester tester) async {
      await seed(tester, [for (var d = 1; d <= 6; d++) (d, 'Headache day $d')]);
      useFeed(snapshot());
      await pumpApp(tester);
      final card = find.widgetWithText(InsightCard, link.observation);
      await tester.scrollUntilVisible(
        card,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      return card;
    }

    testWidgets('Home: three answers on the card; "Sounds right" marks it', (
      tester,
    ) async {
      final card = await homeCard(tester);
      for (final label in ['Sounds right', 'Not sure', "Doesn't fit me"]) {
        expect(
          find.descendant(of: card, matching: find.text(label)),
          findsOneWidget,
        );
      }
      await tapAndSettle(tester, find.byKey(const Key('react_right')));
      expect(LinkReactions.of(link.id), LinkReaction.right);
      // Tapped again: taken back.
      await tapAndSettle(tester, find.byKey(const Key('react_right')));
      expect(LinkReactions.of(link.id), isNull);
    });

    testWidgets('Home: "Doesn\'t fit me" takes it off the card', (
      tester,
    ) async {
      await homeCard(tester);
      await tapAndSettle(tester, find.byKey(const Key('react_hidden')));
      expect(LinkReactions.isHidden(link.id), isTrue);
      expect(find.text(link.observation), findsNothing);
      expect(
        find.text('Hidden. You can show it again in Everything noticed.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'Everything noticed: the other side, hidden links, show again',
      (tester) async {
        final card = await homeCard(tester);
        await tapAndSettle(
          tester,
          find.descendant(of: card, matching: find.text(link.observation)),
        );
        expect(find.byType(NoticedPage), findsOneWidget);
        expect(find.text(contrast), findsOneWidget);
        final page = find.byType(Scrollable).last;
        final hide = find.descendant(
          of: find.byType(NoticedPage),
          matching: find.byKey(const Key('react_hidden')),
        );
        await tester.scrollUntilVisible(hide, 200, scrollable: page);
        await tapAndSettle(tester, hide);
        expect(
          find.descendant(
            of: find.byType(NoticedPage),
            matching: find.byKey(const Key('noticed_sentence')),
          ),
          findsNothing,
        );
        final again = find.byKey(Key('show_again_${link.id}'));
        await tester.scrollUntilVisible(again, 200, scrollable: page);
        expect(find.text('Hidden links'), findsOneWidget);
        // The note at the bottom goes after a while.
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await tapAndSettle(tester, again);
        expect(LinkReactions.of(link.id), isNull);
        expect(find.text('Hidden links'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
