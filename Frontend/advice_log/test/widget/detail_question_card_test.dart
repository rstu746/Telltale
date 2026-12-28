import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/pages/chat/widgets/clarify_card.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/symptom_details.dart';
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

  const headache = Topic(HealthDomain.headache, 'Headache');

  Future<List<ClarifyAnswer>> show(
    WidgetTester tester,
    ClarifyQuestion question, {
    Locale locale = const Locale('en', 'GB'),
  }) async {
    final answers = <ClarifyAnswer>[];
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
            home: Scaffold(
              body: ClarifyCard(question: question, onAnswer: answers.add),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    return answers;
  }

  testWidgets('back again: what were you doing, with own words', (
    tester,
  ) async {
    final answers = await show(
      tester,
      ClarifyQuestion(
        ClarifyKind.detail,
        headache,
        const [],
        what: DetailQuestion.context,
        variant: 'back',
        options: SymptomDetails.contextQuestion.options,
      ),
    );
    expect(
      find.text(
        'Your headache keeps coming back. What were you doing when this one '
        'started?',
      ),
      findsOneWidget,
    );
    expect(find.text('At a screen or working'), findsOneWidget);
    expect(find.text("Hadn't eaten"), findsOneWidget);
    expect(find.text('Something else…'), findsOneWidget);
    expect(find.text('Not sure'), findsOneWidget);
    expect(find.text('Skip'), findsOneWidget);
    // No count anywhere in the question.
    expect(find.textContaining(RegExp(r'\d')), findsNothing);

    await tester.tap(find.text('Something else…'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('detail_other_field')),
      'On the train',
    );
    await tester.tap(find.byKey(const Key('detail_other_save')));
    await tester.pumpAndSettle();
    expect(answers.single.option, SymptomDetail.other);
    expect(answers.single.text, 'On the train');

    await tester.tap(find.text('At a screen or working'));
    expect(answers.last.option, 'screen');
  });
}
