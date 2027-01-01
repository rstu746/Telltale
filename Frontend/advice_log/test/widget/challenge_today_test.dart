import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/pages/challenges/challenge_widgets.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/challenges/challenge_autofill.dart';
import 'package:advice_log/services/challenges/challenge_finder.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

const plan =
    'I start a modified 75 hard today and need to: 90 minutes exercise, '
    '3L water drink, 10 pages of a book read, follow a diet, '
    'write diary entry every day';
const day =
    'Been very mindful today, read through my book, drank a lot of tea and '
    'water, did some yoga.';

/// From starting a modified 75 Hard to an ordinary entry that ticks it off.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  final today = DateTime.now();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('challenge_today');
    await Database.initForTesting(dir.path);
    await getIt.reset();
    registerServices();
    getIt.unregister<PlusService>();
    getIt.registerLazySingleton<PlusService>(
      () => PlusService(AppStoreGateway(), forced: true),
    );
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  TrackerRepository repo() => getIt<TrackerRepository>();
  Tracker part(String name) => repo().all().firstWhere((t) => t.name == name);

  Future<void> settle(WidgetTester tester) async {
    // Storage writes step by step: real time, then the app's own.
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pumpAndSettle();
    }
  }

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    String lang = 'en',
    double text = 1,
  }) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        EasyLocalization(
          path: 'assets/translations',
          supportedLocales: const [Locale('en', 'GB'), Locale('nl', 'NL')],
          fallbackLocale: const Locale('en', 'GB'),
          startLocale: Locale(lang, lang == 'en' ? 'GB' : 'NL'),
          useOnlyLangCode: true,
          child: Builder(
            builder: (context) => MaterialApp(
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              builder: (context, c) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(text)),
                child: c!,
              ),
              home: Scaffold(body: SingleChildScrollView(child: child)),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    await settle(tester);
  }

  Future<void> tapAndWrite(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.runAsync(() => tester.tap(finder));
    await settle(tester);
  }

  /// A running challenge with the user's parts, and today's entry.
  Future<void> running(WidgetTester tester, {String lang = 'en'}) =>
      tester.runAsync(() async {
        final c = ChallengeFinder.named(plan, languageCode: lang)!;
        for (final p in c.parts) {
          await repo().save(
            p.idea.toTracker(Days.add(today, -2), group: c.title),
          );
        }
        await Database.updateChat(
          Chat(id: 'd', title: 'Mindful', createdAt: today),
        );
        // As on saving an entry.
        await getIt<ChallengeAutofill>().refresh();
      });

  testWidgets('the whole request: start it, then an ordinary entry', (
    tester,
  ) async {
    await tester.runAsync(
      () =>
          Database.updateChat(Chat(id: 's', title: 'Start', createdAt: today)),
    );
    await pump(
      tester,
      Column(
        children: [
          ChallengeOfferCard(entryId: 's', text: plan, day: today),
          const ChallengesCard(),
        ],
      ),
    );
    expect(find.text('Track 75 Hard?'), findsOneWidget);
    expect(find.text('Exercise: 90 min a day'), findsOneWidget);
    expect(find.text('Diary entry, every day'), findsOneWidget);
    await tapAndWrite(tester, find.text('Start challenge'));
    // The entry that started it is today's diary entry.
    expect(repo().valueOn(part('Diary entry').id), 1);
    expect(find.text('Day 1 of 75'), findsOneWidget);
    expect(
      find.text('goal 90 min · filled in from your exercise'),
      findsOneWidget,
    );

    // Later that day.
    await pump(tester, const SizedBox());
    await pump(tester, ChallengeOfferCard(entryId: 'd', text: day, day: today));
    expect(find.text('75 Hard today'), findsOneWidget);
    expect(find.text('Day 1 of 75 · 1 of 5 done today'), findsOneWidget);
    expect(find.text('Diary entry: done'), findsOneWidget);
    expect(find.text('About how much did you drink today?'), findsOneWidget);
    expect(find.text('Did you read 10 pages or more today?'), findsOneWidget);
    // No health app connected: it asks.
    expect(
      find.text('How many minutes did you exercise today?'),
      findsOneWidget,
    );
    // Nothing is noted before a tap.
    expect(repo().valueOn(part('Water').id), isNull);

    await tapAndWrite(tester, find.text('3 L'));
    expect(repo().valueOn(part('Water').id), 3);
    expect(find.text('About how much did you drink today?'), findsNothing);
    await tapAndWrite(
      tester,
      find.descendant(
        of: find.byKey(ValueKey('ask|${part('Pages read').id}')),
        matching: find.text('Yes'),
      ),
    );
    expect(repo().valueOn(part('Pages read').id), 10);
    expect(find.text('Day 1 of 75 · 3 of 5 done today'), findsOneWidget);
    // Not today: not asked again, and nothing noted.
    await tapAndWrite(tester, find.text('Not today'));
    expect(find.textContaining('How many minutes'), findsNothing);
    expect(repo().valueOn(part('Exercise').id), isNull);

    // Every part, to change or add to.
    await tapAndWrite(tester, find.text('Show all parts'));
    expect(find.text('Kept to my eating plan'), findsOneWidget);
  });

  testWidgets('exercise comes from the health app, not from a question', (
    tester,
  ) async {
    await running(tester);
    await tester.runAsync(() => Database.setSetting('healthConnected', true));
    await pump(tester, ChallengeOfferCard(entryId: 'd', text: day, day: today));
    expect(find.textContaining('How many minutes'), findsNothing);
    expect(
      find.text('Exercise: filled in when your health app has it'),
      findsOneWidget,
    );
    await tester.runAsync(
      () => Database.saveDailyMetrics([
        DailyMetrics(day: CheckIn.dayKey(today), workouts: ['YOGA:30']),
      ]),
    );
    await pump(tester, const SizedBox());
    await pump(
      tester,
      Column(
        children: [
          ChallengeOfferCard(entryId: 'd', text: day, day: today),
          const ChallengesCard(),
        ],
      ),
    );
    expect(find.text('Exercise: 30 of 90 min'), findsOneWidget);
    expect(find.text('30 min'), findsOneWidget);
  });

  testWidgets('an entry about something else: one quiet line, no questions', (
    tester,
  ) async {
    await running(tester);
    await pump(
      tester,
      ChallengeOfferCard(
        entryId: 'd',
        text: 'Headache since this morning, 6/10',
        day: today,
      ),
    );
    expect(find.text('Day 3 of 75 · 1 of 5 done today'), findsOneWidget);
    expect(find.text('Diary entry: done'), findsOneWidget);
    expect(find.text('Not today'), findsNothing);
  });

  testWidgets('nothing under an entry with an urgent-help message', (
    tester,
  ) async {
    await running(tester);
    await pump(
      tester,
      ChallengeOfferCard(
        entryId: 'd',
        text: 'Chest pain and sweating, drank some water',
        day: today,
        urgent: true,
      ),
    );
    expect(find.textContaining('75 Hard'), findsNothing);
  });

  testWidgets('joined later: day 5, with the days before it', (tester) async {
    final yesterday = Days.add(Days.start(today), -1);
    await tester.runAsync(
      () => Database.updateChat(
        Chat(
          id: 'y',
          title: 'Yesterday',
          createdAt: yesterday.add(const Duration(hours: 9)),
        ),
      ),
    );
    await pump(
      tester,
      ChallengeOfferCard(
        entryId: 'l',
        text: 'Day 5 of my modified 75 hard: 90 min exercise, 3L water, diary',
        day: today,
      ),
    );
    expect(find.text('Day 5 of 75'), findsOneWidget);
    await tapAndWrite(tester, find.text('Start challenge'));
    expect(Days.between(Days.start(part('Water').added), Days.start(today)), 4);
    expect(repo().valueOn(part('Diary entry').id, day: yesterday), 1);
  });

  testWidgets('in Dutch, with large text', (tester) async {
    await running(tester, lang: 'nl');
    await pump(
      tester,
      ChallengeOfferCard(
        entryId: 'd',
        text: 'Boek gelezen, veel water gedronken en gezond gegeten',
        day: today,
      ),
      lang: 'nl',
      text: 2,
    );
    expect(
      find.text('Hoeveel heb je vandaag ongeveer gedronken?'),
      findsOneWidget,
    );
    expect(
      find.text('Heb je je vandaag aan je eetplan gehouden?'),
      findsOneWidget,
    );
    expect(find.text('Dagboek geschreven: gedaan'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
