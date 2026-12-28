import 'package:advice_log/pages/settings/credits_page.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
  });

  for (final (locale, title, modified) in [
    (const Locale('en', 'GB'), 'Licences and credits', 'Modified for this app'),
    (
      const Locale('nl', 'NL'),
      'Licenties en bronnen',
      'Aangepast voor deze app',
    ),
  ]) {
    testWidgets('the body map anatomy is credited ($locale)', (tester) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            path: 'assets/translations',
            supportedLocales: const [Locale('en', 'GB'), Locale('nl', 'NL')],
            fallbackLocale: const Locale('en', 'GB'),
            startLocale: locale,
            useOnlyLangCode: true,
            child: Builder(
              builder: (context) => MaterialApp(
                locale: context.locale,
                supportedLocales: context.supportedLocales,
                localizationsDelegates: context.localizationDelegates,
                home: const CreditsPage(),
              ),
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      final text = tester
          .widgetList<SelectableText>(find.byType(SelectableText))
          .map((t) => t.data)
          .join('\n');
      expect(text, contains('BodyParts3D'));
      expect(text, contains('CC BY 4.0'));
      expect(text, contains('human-atlas'));
      expect(text, contains(modified));
      expect(find.byKey(const Key('credits_software')), findsOneWidget);
    });
  }
}
