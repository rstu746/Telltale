import 'package:advice_log/pages/insights/widgets/readings_card.dart';
import 'package:advice_log/services/readings.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The blood pressure chart is large, grows with the text size and still
/// fits a phone at twice the text size.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
  });

  final readings = [
    for (var d = 0; d < 7; d++) ...[
      Reading(
        ReadingKind.bloodPressure,
        138.0 + d,
        lower: 86,
        at: DateTime(2026, 11, 1 + d, 7, 30),
      ),
      Reading(
        ReadingKind.bloodPressure,
        131.0 + d,
        lower: 82,
        at: DateTime(2026, 11, 1 + d, 21),
      ),
    ],
  ];

  Future<double> chartHeight(WidgetTester tester, double scale) async {
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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
              home: MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: Scaffold(
                  body: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: ReadingsCard(
                      readings: ReadingSummary.of(readings),
                      from: DateTime(2026, 11, 1),
                      to: DateTime(2026, 11, 7, 23),
                    ),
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
    expect(tester.takeException(), isNull);
    final chart = find.byWidgetPredicate(
      (w) =>
          w is CustomPaint && w.painter.runtimeType.toString() == '_Sparkline',
    );
    return [
      for (final e in chart.evaluate()) tester.getSize(find.byWidget(e.widget)),
    ].map((s) => s.height).reduce((a, b) => a > b ? a : b);
  }

  testWidgets('large at normal text', (tester) async {
    expect(await chartHeight(tester, 1), 180);
    expect(find.text('Top number'), findsOneWidget);
    // The user's own numbers only: no protocol series, no reference.
    expect(find.textContaining('day 1 left out'), findsNothing);
    expect(find.textContaining('Reference'), findsNothing);
  });

  testWidgets('larger at twice the text size, without overflow', (
    tester,
  ) async {
    expect(await chartHeight(tester, 2), 340);
    expect(find.text('Bottom number'), findsOneWidget);
  });
}
