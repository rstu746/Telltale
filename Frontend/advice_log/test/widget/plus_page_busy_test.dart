import 'dart:io';

import 'package:advice_log/pages/plus/plus_page.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Buying ends in an error nobody expected.
class _BrokenPlus extends PlusService {
  _BrokenPlus() : super(AppStoreGateway(), forced: false);

  int asked = 0;

  @override
  Future<List<PlusOffer>> offers() async => const [
    PlusOffer(PlusPlan.yearly, '£9.99'),
    PlusOffer(PlusPlan.lifetime, '£39.99'),
  ];

  @override
  Future<PlusOutcome> restore() async {
    asked++;
    throw StateError('store');
  }
}

void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('plus_page');
    await Database.initForTesting(dir.path);
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  testWidgets('the buttons work again after an error', (tester) async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
    await getIt.reset();
    final plus = _BrokenPlus();
    getIt.registerSingleton<PlusService>(plus);
    addTearDown(getIt.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        EasyLocalization(
          path: 'assets/translations',
          supportedLocales: const [Locale('en', 'GB')],
          fallbackLocale: const Locale('en', 'GB'),
          useOnlyLangCode: true,
          child: Builder(
            builder: (context) => MaterialApp(
              locale: context.locale,
              supportedLocales: context.supportedLocales,
              localizationsDelegates: context.localizationDelegates,
              home: const PlusPage(),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    final restore = find.text('Restore purchases');
    for (var i = 1; i <= 2; i++) {
      await tester.scrollUntilVisible(restore, 200);
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(plus.asked, i);
    }
    expect(find.textContaining('Nothing was charged'), findsOneWidget);
  });
}
