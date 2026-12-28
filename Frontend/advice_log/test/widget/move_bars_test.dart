import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/pages/move/move_page.dart';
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

  ExerciseSession session(DateTime at, {int minutes = 0, double? km}) =>
      ExerciseSession(
        id: '$at',
        at: at,
        activity: Activity.run,
        minutes: minutes,
        distanceKm: km,
      );

  Future<void> show(WidgetTester tester, List<MoveBucket> buckets) async {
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
              home: Scaffold(
                body: MoveBars(buckets: buckets, selected: null, onTap: (_) {}),
              ),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
  }

  final monday = DateTime(2026, 12, 21);
  // Wednesday 23 December: 5 km and no minutes.
  final all = [
    session(monday, minutes: 30, km: 4),
    session(DateTime(2026, 12, 23), km: 5),
  ];

  testWidgets('a distance without minutes gets a bar that can be seen', (
    tester,
  ) async {
    final buckets = MoveBuckets.of(all, MoveRange.week, monday);
    // No minutes are made up.
    expect(buckets[2].minutes, 0);
    await show(tester, buckets);
    final bar = find.byKey(const Key('bar_no_time_2'));
    expect(bar, findsOneWidget);
    expect(tester.getSize(bar).height, MoveBars.noTimeHeight);
    expect(
      find.bySemanticsLabel(
        'From Wednesday 23 December: Run, 5.0 km, no time noted',
      ),
      findsOneWidget,
    );
    expect(
      find.text('An open bar: you did something, but noted no minutes.'),
      findsOneWidget,
    );
  });

  testWidgets('only distances: still bars', (tester) async {
    await show(tester, MoveBuckets.of([all[1]], MoveRange.week, monday));
    expect(
      tester.getSize(find.byKey(const Key('bar_no_time_2'))).height,
      MoveBars.noTimeHeight,
    );
  });

  testWidgets('no such day: no open bar and no line about it', (tester) async {
    await show(tester, MoveBuckets.of([all[0]], MoveRange.week, monday));
    expect(find.textContaining('An open bar'), findsNothing);
  });
}
