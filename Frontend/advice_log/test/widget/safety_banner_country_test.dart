import 'dart:io';

import 'package:advice_log/pages/settings/widgets/country_tile.dart';
import 'package:advice_log/services/care_country.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:advice_log/widgets/safety_banner.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "This wasn't an emergency" on the banner (emergency only, after a
/// confirm), and the Region row in Settings, for the units only.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('safety_banner_country');
    await Database.initForTesting(dir.path);
  });

  tearDown(() async {
    CareCountry.debugOverride = null;
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<void> pump(WidgetTester tester, Widget child) async {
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
              locale: context.locale,
              supportedLocales: context.supportedLocales,
              localizationsDelegates: context.localizationDelegates,
              home: Scaffold(body: SingleChildScrollView(child: child)),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
  }

  testWidgets("emergency: This wasn't an emergency, after a confirm", (
    tester,
  ) async {
    CareCountry.debugOverride = CareCountry.nl;
    var dismissed = 0;
    await pump(
      tester,
      SafetyBanner(level: SafetyLevel.emergency, onDismiss: () => dismissed++),
    );
    // No number: the same words wherever the user is.
    expect(
      find.textContaining('your local emergency number is the quickest way'),
      findsOneWidget,
    );
    expect(find.textContaining('112'), findsNothing);
    await tester.tap(find.byKey(const Key('dismiss_alarm')));
    await tester.pumpAndSettle();
    expect(find.text('Remove the alarm from this entry?'), findsOneWidget);
    // Cancel keeps it.
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(dismissed, 0);
    await tester.tap(find.byKey(const Key('dismiss_alarm')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm_dismiss_alarm')));
    await tester.pumpAndSettle();
    expect(dismissed, 1);
  });

  testWidgets('a crisis has no dismiss button', (tester) async {
    CareCountry.debugOverride = CareCountry.uk;
    await pump(
      tester,
      SafetyBanner(level: SafetyLevel.crisis, onDismiss: () {}),
    );
    expect(find.byKey(const Key('dismiss_alarm')), findsNothing);
    expect(
      find.textContaining('a crisis line in your country'),
      findsOneWidget,
    );
    expect(find.textContaining('116 123'), findsNothing);
  });

  testWidgets('Settings: the country, guessed until picked, then saved', (
    tester,
  ) async {
    await pump(tester, const CountryTile());
    expect(find.text('Region'), findsOneWidget);
    expect(find.textContaining('miles or kilometres'), findsOneWidget);
    expect(find.textContaining('Guessed from your phone'), findsOneWidget);
    await tester.tap(find.byKey(const Key('country_tile')));
    await tester.pumpAndSettle();
    expect(find.text('Where do you live?'), findsOneWidget);
    // Only the names: no care numbers.
    expect(find.textContaining('NHS 111'), findsNothing);
    expect(find.textContaining('1733'), findsNothing);
    expect(find.byKey(const Key('country_be')), findsOneWidget);
    // Close the picker; the choice is saved as the tile would save it
    // (a Hive write needs real time, outside the widget's fake clock).
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tester.runAsync(() => CareCountry.choose(CareCountry.be));
    await pump(tester, const CountryTile(key: Key('again')));
    expect(CareCountry.current, CareCountry.be);
    expect(CareCountry.chosen, isTrue);
    expect(find.textContaining('Belgium'), findsOneWidget);
    expect(find.textContaining('Guessed from your phone'), findsNothing);
  });
}
