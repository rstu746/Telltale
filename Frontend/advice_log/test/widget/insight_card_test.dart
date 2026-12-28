import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/soft_card.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the app noticed is calm on every topic: a soft tint with dark
/// text (muted in dark mode), the topic only as the small chip, never a
/// saturated or red surface.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
  });

  const sentence =
      'Your headaches often came on or just after days you mentioned screens.';

  Future<void> show(
    WidgetTester tester,
    TopicColor topic,
    Brightness brightness,
  ) async {
    await tester.pumpWidget(
      EasyLocalization(
        path: 'assets/translations',
        supportedLocales: const [Locale('en', 'GB'), Locale('nl', 'NL')],
        fallbackLocale: const Locale('en', 'GB'),
        startLocale: const Locale('en', 'GB'),
        useOnlyLangCode: true,
        saveLocale: false,
        child: Builder(
          builder: (context) => MaterialApp(
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            theme: brightness == Brightness.dark ? darkThemeData : themeData,
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: InsightCard(
                  topic: topic,
                  text: sentence,
                  badge: 'In your doctor report',
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // The translations load off the test clock.
    for (
      var i = 0;
      i < 20 && find.byType(InsightCard).evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  SoftCard cardOf(WidgetTester tester) => tester.widget<SoftCard>(
    find.descendant(
      of: find.byType(InsightCard),
      matching: find.byType(SoftCard),
    ),
  );

  // One test: the translations load once per locale in a test file.
  testWidgets('a soft surface and readable text, light and dark; pain is '
      'not red', (tester) async {
    for (final brightness in Brightness.values) {
      for (final topic in TopicColor.values) {
        await show(tester, topic, brightness);
        final card = cardOf(tester);
        expect(card.gradient, isNull, reason: topic.name);
        final surface = card.color!;
        final text = tester.widget<Text>(find.text(sentence)).style!.color!;
        final why = '${brightness.name} $topic';
        if (brightness == Brightness.light) {
          // A light tint, dark text.
          expect(surface.computeLuminance(), greaterThan(0.8), reason: why);
          expect(text.computeLuminance(), lessThan(0.1), reason: why);
        } else {
          // Muted: close to the dark page, light text.
          expect(surface.computeLuminance(), lessThan(0.06), reason: why);
          expect(text.computeLuminance(), greaterThan(0.6), reason: why);
        }
        // The topic is the small chip, with its word.
        expect(find.text(topic.labelKey.tr()), findsOneWidget, reason: why);
        // Calm: barely any colour in the surface itself.
        final hsl = HSLColor.fromColor(surface);
        expect(
          hsl.saturation * (1 - (2 * hsl.lightness - 1).abs()),
          lessThan(0.12),
          reason: '$why is too colourful',
        );
        if (topic == TopicColor.pain) {
          // Red is kept for safety: no more red than green to it, a warm
          // neutral rather than a pink.
          expect((surface.r - surface.g).abs(), lessThan(0.04), reason: why);
        }
      }
    }
  });
}
