import 'dart:io';

import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/pages/medicines/medicines_page.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/health/health_source.dart';
import 'package:advice_log/services/period_summary.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../health/fake_health_source.dart';

/// The medicines page keeps the list and the doses, and never says how a
/// complaint went after one; that is in Trends and charts.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('healthlog_helps_widget');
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

  /// Three headaches, each with paracetamol and "gone" a few hours later.
  Future<void> seed() async {
    final repo = getIt<MedicineRepository>();
    final paracetamol = Medicine(
      id: 'p',
      name: 'Paracetamol',
      kind: MedicineKind.asNeeded,
      added: DateTime.now().subtract(const Duration(days: 30)),
    );
    await repo.save(paracetamol);
    for (final days in [2, 5, 9]) {
      final at = DateTime.now().subtract(Duration(days: days));
      final chat = await Database.createChat(title: 'Headache', createdAt: at);
      await Database.updateChat(
        chat.copyWith(domainId: 'headache', tag: 'Headache', severity: 3),
      );
      await Database.createMessage(
        chatId: chat.id,
        content: 'Throbbing headache',
        isByUser: true,
        timestamp: at,
      );
      await repo.take(paracetamol, at: at.add(const Duration(minutes: 10)));
      await Database.createMessage(
        chatId: chat.id,
        content: '${PeriodFacts.noteMarker}Update: headache gone',
        isByUser: true,
        timestamp: at.add(const Duration(hours: 3)),
      );
    }
  }

  Future<void> open(WidgetTester tester) async {
    await tester.runAsync(() async {
      await seed();
      await tester.pumpWidget(
        EasyLocalization(
          path: 'assets/translations',
          supportedLocales: const [Locale('en', 'GB'), Locale('nl', 'NL')],
          fallbackLocale: const Locale('en', 'GB'),
          startLocale: const Locale('en', 'GB'),
          useOnlyLangCode: true,
          child: Builder(
            builder: (context) => MaterialApp(
              locale: context.locale,
              supportedLocales: context.supportedLocales,
              localizationsDelegates: context.localizationDelegates,
              home: const MedicinesPage(),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
  }

  for (final plus in [true, false]) {
    testWidgets('the list and doses, nothing on how it went (Plus: $plus)', (
      tester,
    ) async {
      getIt.unregister<PlusService>();
      getIt.registerSingleton<PlusService>(
        PlusService(AppStoreGateway(), forced: plus),
      );
      await open(tester);
      expect(find.text('Paracetamol'), findsWidgets);
      expect(find.text('Taken now'), findsOneWidget);
      expect(
        find.textContaining('better or gone', findRichText: true),
        findsNothing,
      );
      expect(
        find.textContaining('Headache after', findRichText: true),
        findsNothing,
      );
      expect(find.text('See plans'), findsNothing);
    });
  }
}
