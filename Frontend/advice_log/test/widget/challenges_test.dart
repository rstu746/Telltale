import 'dart:io';

import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/pages/challenges/challenge_widgets.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/challenges/challenge_progress.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The challenge offer under a receipt, the editor, and the card on Home.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  // Today in the app: the widgets read clock.now().
  final today = DateTime.now();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('challenges_widget');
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

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    String lang = 'en',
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
              home: Scaffold(body: SingleChildScrollView(child: child)),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
  }

  /// Taps [finder] and lets storage writes finish.
  Future<void> tapAndWrite(WidgetTester tester, Finder finder) async {
    await tester.runAsync(() async {
      await tester.tap(finder);
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
  }

  testWidgets('an entry that starts a challenge: offer, Add, on Home', (
    tester,
  ) async {
    await pump(
      tester,
      Column(
        children: [
          ChallengeOfferCard(
            entryId: 'e1',
            text: 'Starting a 30 day no sugar challenge today, headache 4/10',
            day: today,
          ),
          const ChallengesCard(),
        ],
      ),
    );
    expect(find.text('Track this as a challenge?'), findsOneWidget);
    expect(find.text('No sugar, every day'), findsOneWidget);
    expect(find.textContaining('30 days, until'), findsOneWidget);
    // Nothing is made before the tap.
    expect(repo().all(), isEmpty);
    expect(find.text('Your challenges'), findsNothing);

    await tapAndWrite(tester, find.text('Start challenge'));
    final t = repo().all().single;
    expect(
      (t.name, t.kind, t.isChallenge),
      ('No sugar', TrackerKind.yesNo, true),
    );
    expect(find.textContaining('Added to Home: No sugar'), findsOneWidget);
    expect(find.text('Your challenges'), findsOneWidget);
    expect(find.text('Day 1 of 30'), findsOneWidget);

    // One tap for today on Home.
    await tapAndWrite(tester, find.byType(Switch));
    expect(repo().valueOn(t.id), 1);
  });

  testWidgets('Not now is remembered for the entry', (tester) async {
    final offer = ChallengeOfferCard(
      entryId: 'e2',
      text: 'Going to walk 10,000 steps every day this month',
      day: today,
    );
    await pump(tester, offer);
    expect(find.textContaining('Steps: 10,000 steps a day'), findsOneWidget);
    await tapAndWrite(tester, find.text('Not now'));
    expect(find.text('Track this as a challenge?'), findsNothing);
    expect(ChallengeOffers.state('e2'), 'dismissed');
    // Opened again: still gone.
    await pump(tester, const SizedBox());
    await pump(
      tester,
      ChallengeOfferCard(
        entryId: 'e2',
        text: 'Going to walk 10,000 steps every day this month',
        day: today,
      ),
    );
    expect(find.text('Track this as a challenge?'), findsNothing);
  });

  testWidgets('Change: the editor, then it is made as changed', (tester) async {
    await pump(
      tester,
      ChallengeOfferCard(
        entryId: 'e3',
        text: 'Going to drink 8 glasses of water every day',
        day: today,
      ),
    );
    // Opened in real time: the save after the editor writes to storage.
    await tapAndWrite(tester, find.text('Change'));
    expect(find.text('Your challenge'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, '14 days'));
    await tester.enterText(find.widgetWithText(TextField, 'Daily goal'), '6');
    await tester.pumpAndSettle();
    // A medicine name can't be saved.
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'No pills');
    await tester.pumpAndSettle();
    expect(find.textContaining('medicines, fasting'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Water');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save'));
    await tapAndWrite(tester, find.text('Save'));
    final t = repo().all().single;
    expect((t.name, t.target, t.kind), ('Water', 6.0, TrackerKind.count));
    expect(
      t.endDay,
      ChallengeProgress.end(t).toIso8601String().substring(0, 10),
    );
    expect(
      DateTime.parse(t.endDay!)
          .difference(
            DateTime.parse(
              '${today.year.toString().padLeft(4, '0')}-'
              '${today.month.toString().padLeft(2, '0')}-'
              '${today.day.toString().padLeft(2, '0')}',
            ),
          )
          .inDays,
      13,
    );
  });

  testWidgets('a later entry about a running challenge: one tap to note it', (
    tester,
  ) async {
    final start = today.subtract(const Duration(days: 3));
    await tester.runAsync(() async {
      await repo().save(
        Tracker(
          id: 'steps',
          name: 'Steps',
          kind: TrackerKind.number,
          unit: 'steps',
          added: start,
          endDay: '2099-01-01',
          target: 10000,
          words: const ['step'],
        ),
      );
    });
    await pump(
      tester,
      ChallengeOfferCard(
        entryId: 'e4',
        text: 'Knee fine, did 12,400 steps today',
        day: today,
      ),
    );
    expect(find.text('Note 12,400 steps for “Steps” today?'), findsOneWidget);
    await tapAndWrite(tester, find.text('Note'));
    expect(repo().valueOn('steps'), 12400);
    expect(find.textContaining('Noted. Day 4 of'), findsOneWidget);
  });

  testWidgets('no offer for a blocked challenge, or an ordinary entry', (
    tester,
  ) async {
    await pump(
      tester,
      Column(
        children: [
          ChallengeOfferCard(
            entryId: 'e5',
            text: 'Going to stop my painkillers for 30 days',
            day: today,
          ),
          ChallengeOfferCard(
            entryId: 'e6',
            text: 'Headache every day this week, about 6/10',
            day: today,
          ),
        ],
      ),
    );
    expect(find.text('Track this as a challenge?'), findsNothing);
  });

  testWidgets('in Dutch', (tester) async {
    await pump(
      tester,
      ChallengeOfferCard(
        entryId: 'e7',
        text: 'Ik ga 30 dagen geen suiker eten',
        day: today,
      ),
      lang: 'nl',
    );
    expect(find.text('Bijhouden als uitdaging?'), findsOneWidget);
    expect(find.text('Geen suiker, elke dag'), findsOneWidget);
    expect(find.text('Start uitdaging'), findsOneWidget);
  });

  testWidgets('a finished challenge shows how it went, until put away', (
    tester,
  ) async {
    final start = today.subtract(const Duration(days: 12));
    final end = today.subtract(const Duration(days: 3));
    String key(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
    await tester.runAsync(() async {
      await repo().save(
        Tracker(
          id: 'ns',
          name: 'No sugar',
          kind: TrackerKind.yesNo,
          added: start,
          endDay: key(end),
        ),
      );
      for (var i = 0; i < 7; i++) {
        await repo().setValue('ns', 1, day: start.add(Duration(days: i)));
      }
    });
    await withClock(Clock.fixed(today), () async {
      await pump(tester, const ChallengesCard());
      expect(find.text('Finished: kept up 7 of 10 days'), findsOneWidget);
      await tapAndWrite(tester, find.text('Done'));
      expect(find.text('Your challenges'), findsNothing);
    });
  });

  testWidgets('75 Hard: its parts offered together, then grouped on Home', (
    tester,
  ) async {
    await pump(
      tester,
      Column(
        children: [
          ChallengeOfferCard(
            entryId: 'h1',
            text: 'Day 1 of 75 Hard today, legs already sore',
            day: today,
          ),
          const ChallengesCard(),
        ],
      ),
    );
    expect(find.text('Track 75 Hard?'), findsOneWidget);
    expect(find.textContaining('75 days, until'), findsOneWidget);
    expect(find.text('Workout 45 min, every day'), findsOneWidget);
    expect(find.text('Water: 3.8 L a day'), findsOneWidget);
    expect(find.text('Pages read: 10 a day'), findsOneWidget);
    // Eating is for the user to tick.
    final boxes = tester.widgetList<Checkbox>(find.byType(Checkbox)).toList();
    expect(
      [for (final b in boxes) b.value],
      [true, true, true, true, true, false, false],
    );

    // Leave out the outdoor workout; change the water to 3 L.
    await tester.tap(find.text('Outdoor workout 45 min, every day'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Change').at(2));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    expect(find.text('Your challenge'), findsOneWidget);
    expect(find.text('How long'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, 'Daily goal'), '3');
    await tapAndWrite(tester, find.text('Save'));
    expect(find.text('Water: 3 L a day'), findsOneWidget);

    await tapAndWrite(tester, find.text('Start challenge'));
    final made = repo().all();
    expect(
      [for (final t in made) t.name],
      ['Workout 45 min', 'Water', 'Pages read', 'No alcohol'],
    );
    expect(made.every((t) => t.group == '75 Hard'), isTrue);
    expect(made.map((t) => t.endDay).toSet(), hasLength(1));
    expect(made[1].target, 3);
    expect(find.textContaining('Added to Home: 75 Hard'), findsOneWidget);

    // Home: one group with its day and each part.
    expect(find.text('75 Hard'), findsOneWidget);
    expect(find.text('Day 1 of 75'), findsOneWidget);
    expect(find.text('goal 3 L'), findsOneWidget);
    expect(find.text('Kept to my eating plan'), findsNothing);
  });

  testWidgets('a later entry naming 75 Hard: each part for today', (
    tester,
  ) async {
    final start = today.subtract(const Duration(days: 1));
    await tester.runAsync(() async {
      for (final (id, name) in [('w', 'Workout 45 min'), ('a', 'No alcohol')]) {
        await repo().save(
          Tracker(
            id: id,
            name: name,
            kind: TrackerKind.yesNo,
            added: start,
            endDay: '2099-01-01',
            group: '75 Hard',
          ),
        );
      }
    });
    await pump(
      tester,
      ChallengeOfferCard(
        entryId: 'h2',
        text: 'Day 2 of 75-hard, tired but fine',
        day: today,
      ),
    );
    expect(find.text('75 Hard today'), findsOneWidget);
    expect(find.text('Workout 45 min'), findsOneWidget);
    expect(find.text('No alcohol'), findsOneWidget);
    // Not offered again while it runs.
    expect(find.text('Track 75 Hard?'), findsNothing);
    await tapAndWrite(tester, find.byType(Switch).first);
    expect(repo().valueOn('w'), 1);
    await tapAndWrite(tester, find.text('Done'));
    expect(find.textContaining('Noted. Day 2 of'), findsOneWidget);
  });

  testWidgets('a finished named challenge: how it went, until put away', (
    tester,
  ) async {
    final start = today.subtract(const Duration(days: 12));
    final end = today.subtract(const Duration(days: 3));
    String key(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
    await tester.runAsync(() async {
      for (final id in ['w', 'a']) {
        await repo().save(
          Tracker(
            id: id,
            name: id == 'w' ? 'Workout 45 min' : 'No alcohol',
            kind: TrackerKind.yesNo,
            added: start,
            endDay: key(end),
            group: '75 Soft',
          ),
        );
      }
      // Both parts on 6 days, the workout alone on a 7th.
      for (var i = 0; i < 7; i++) {
        final d = start.add(Duration(days: i));
        await repo().setValue('w', 1, day: d);
        if (i < 6) await repo().setValue('a', 1, day: d);
      }
    });
    await withClock(Clock.fixed(today), () async {
      await pump(tester, const ChallengesCard());
      expect(find.text('75 Soft'), findsOneWidget);
      expect(
        find.text('Finished: everything kept on 6 of 10 days'),
        findsOneWidget,
      );
      await tapAndWrite(tester, find.text('Done'));
      expect(find.text('Your challenges'), findsNothing);
    });
  });
}
