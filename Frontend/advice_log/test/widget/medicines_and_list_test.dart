import 'dart:io';

import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/pages/appointment/appointment_prep_page.dart';
import 'package:advice_log/pages/medicines/medicines_page.dart';
import 'package:advice_log/pages/medicines/today_medicines_card.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/services/appointment_prep.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/health/health_source.dart';
import 'package:advice_log/services/reminder_service.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:advice_log/widgets/bottom_action.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../health/fake_health_source.dart';

/// Medicines counted from the day they were added, "Not marked" after the
/// dose window, "Ingenomen om 21:00", the last dose of a painkiller, a
/// medicine from the entries offered once, and the appointment list
/// folded to its most important points.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  final now = DateTime(2026, 12, 4, 21);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('healthlog_medicines_widget');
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

  /// Amlodipine at 08:00, added on 1 Dec, ticked on 2 and 3 Dec;
  /// paracetamol when needed on 4 days, the last at 17:00 today; naproxen
  /// written about but not added.
  Future<void> seed() async {
    final repo = getIt<MedicineRepository>();
    final aml = Medicine(
      id: 'a',
      name: 'Amlodipine',
      dose: '5 mg',
      times: const ['08:00'],
      added: DateTime(2026, 12, 1, 10),
    );
    final para = Medicine(
      id: 'p',
      name: 'Paracetamol',
      kind: MedicineKind.asNeeded,
      added: DateTime(2026, 11, 1),
    );
    await repo.save(aml);
    await repo.save(para);
    for (final d in [2, 3]) {
      await repo.take(aml, slot: '08:00', at: DateTime(2026, 12, d, 8, 10));
    }
    for (final at in [
      DateTime(2026, 11, 28, 9),
      DateTime(2026, 11, 30, 9),
      DateTime(2026, 12, 2, 9),
      DateTime(2026, 12, 4, 17),
    ]) {
      await repo.take(para, at: at);
    }
    final chat = await Database.createChat(
      title: 'Knee',
      createdAt: DateTime(2026, 12, 3, 9),
    );
    await Database.createMessage(
      chatId: chat.id,
      content: 'Knee sore, took naproxen',
      isByUser: true,
      timestamp: DateTime(2026, 12, 3, 9),
    );
  }

  Future<void> open(
    WidgetTester tester,
    Widget home,
    String lang, {
    bool settle = true,
  }) async {
    // Tall enough that the whole page is built.
    tester.view.physicalSize = const Size(1000, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await withClock(Clock.fixed(now), seed);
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
              home: home,
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    if (settle) await tester.pumpAndSettle();
  }

  Future<void> tapAsync(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(f);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
  }

  for (final (lang, s) in [
    (
      'en',
      (
        since: 'Marked as taken on 2 of the 4 planned times since 1 Dec',
        needed: 'Taken 4 times on 4 days in the last 30 days',
        last: 'Last: 17:00',
        notMarked: 'Not marked',
        markLate: 'Mark as taken',
        offer: 'You mentioned Naproxen. Add it to your medicines?',
        no: 'No thanks',
      ),
    ),
    (
      'nl',
      (
        since:
            'Als ingenomen aangevinkt: 2 van de 4 geplande keren sinds 1 dec',
        needed: '4 keer ingenomen op 4 dagen in de laatste 30 dagen',
        last: 'Laatst: 17:00',
        notMarked: 'Niet aangevinkt',
        markLate: 'Toch ingenomen',
        offer: 'Je noemde Naproxen. Toevoegen aan je medicijnen?',
        no: 'Nee, dank je',
      ),
    ),
  ]) {
    testWidgets('$lang: medicines page counts from the day it was added', (
      tester,
    ) async {
      await withClock(Clock.fixed(now), () async {
        await open(tester, const MedicinesPage(), lang);
        expect(find.textContaining(s.since, findRichText: true), findsWidgets);
        expect(find.textContaining(s.needed, findRichText: true), findsWidgets);
        expect(find.textContaining(s.last, findRichText: true), findsWidgets);

        // 1 and 4 Dec, 08:00: not marked, and can be marked after all.
        expect(find.textContaining(s.notMarked), findsNWidgets(2));
        await tapAsync(tester, find.text(s.markLate).first);
        expect(find.textContaining(s.notMarked), findsOneWidget);

        // Naproxen from an entry, offered once.
        expect(find.text(s.offer), findsOneWidget);
        await tapAsync(tester, find.text(s.no));
        expect(find.text(s.offer), findsNothing);
      });
    });
  }

  testWidgets('nl: Today says "Ingenomen", then "Ingenomen om 21:00"', (
    tester,
  ) async {
    await withClock(Clock.fixed(now), () async {
      final repo = getIt<MedicineRepository>();
      await tester.runAsync(
        () => repo.save(
          Medicine(
            id: 'e',
            name: 'Ezetimib',
            times: const ['20:30'],
            added: DateTime(2026, 12, 1),
          ),
        ),
      );
      await open(
        tester,
        const Scaffold(
          body: SingleChildScrollView(child: TodayMedicinesCard()),
        ),
        'nl',
      );
      // 08:00 is past its window; 20:30 is not yet.
      expect(find.text('Niet aangevinkt'), findsOneWidget);
      expect(find.text('Nog niet aangevinkt'), findsOneWidget);
      expect(find.text('Ingenomen'), findsNWidgets(2));
      await tapAsync(tester, find.text('Ingenomen').last);
      expect(find.text('Ingenomen om 21:00'), findsOneWidget);
      expect(find.text('Ingenomen'), findsOneWidget);
    });
  });

  for (final (lang, title, save, hint) in [
    ('en', 'Before you take it', 'Save', 'e.g. Paracetamol'),
    ('nl', 'Voordat je het neemt', 'Opslaan', 'bijv. Paracetamol'),
  ]) {
    testWidgets('$lang: adding ibuprofen next to a blood thinner just saves', (
      tester,
    ) async {
      getIt.unregister<ReminderService>();
      await withClock(Clock.fixed(now), () async {
        await tester.runAsync(
          () => getIt<MedicineRepository>().save(
            Medicine(
              id: 't',
              name: 'Acenocoumarol',
              times: const ['18:00'],
              added: DateTime(2026, 11, 1),
            ),
          ),
        );
        await open(tester, const MedicinesPage(), lang);
        await tapAsync(tester, find.byType(BottomAction));
        expect(find.text(hint), findsOneWidget);
        await tester.enterText(find.byType(TextField).first, 'Ibuprofen 400');
        await tapAsync(tester, find.text(save));
        // A journal: no check of what goes with what.
        expect(find.text(title), findsNothing);
        expect(find.byType(AlertDialog), findsNothing);
        expect(
          getIt<MedicineRepository>().all().map((m) => m.name),
          contains('Ibuprofen 400'),
        );
      });
    });
  }

  for (final (lang, all, fewer) in [
    ('en', 'Show all (8)', 'Show fewer'),
    ('nl', 'Alles tonen (8)', 'Minder tonen'),
  ]) {
    testWidgets('$lang: the appointment list shows the top points first', (
      tester,
    ) async {
      // Two points that came back or got worse, six others: the first
      // three are shown, the rest behind "Show all".
      await tester.runAsync(
        () => AppointmentPreps.save(
          AppointmentPrep(
            since: DateTime(2026, 11, 5),
            points: [
              for (var i = 0; i < 8; i++)
                PrepPoint(
                  id: 'p$i',
                  text: 'Point $i',
                  kind: PrepKind.complaint,
                  top: i < 2,
                ),
            ],
          ),
        ),
      );
      await open(tester, const AppointmentPrepPage(), lang);
      expect(find.text(all), findsOneWidget);
      expect(find.text('Point 2'), findsOneWidget);
      expect(find.text('Point 3'), findsNothing);
      await tester.tap(find.text(all));
      await tester.pumpAndSettle();
      expect(find.text(fewer), findsOneWidget);
      expect(find.text('Point 7'), findsOneWidget);
    });
  }
}
