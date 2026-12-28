import 'dart:convert';
import 'dart:io';

import 'package:advice_log/pages/settings/timing_page.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/timings.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('timings');
    await Database.initForTesting(dir.path);
    Timings.reset();
    await Timings.clear();
  });

  tearDown(() async {
    Timings.reset();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  group('the durations kept', () {
    test(
      'what took how long, and whether it worked; never the words',
      () async {
        final at = DateTime(2026, 12, 1, 9, 30);
        await withClock(Clock.fixed(at), () async {
          expect(
            await Timings.measure(TimingKind.save, () async => 'my headache'),
            'my headache',
          );
          await expectLater(
            Timings.measure<void>(
              TimingKind.readerPass,
              () => Future.error(StateError('cut off')),
            ),
            throwsStateError,
          );
        });
        final all = Timings.all();
        expect(all.map((t) => (t.kind, t.ok, t.at)), [
          (TimingKind.save, true, at),
          (TimingKind.readerPass, false, at),
        ]);
        await pumpEventQueue();
        final stored = Database.getSetting<String>(Timings.key)!;
        expect(stored, isNot(contains('headache')));
        expect((jsonDecode(stored) as List).first, {
          'k': 'save',
          'ms': all.first.ms,
          'at': at.millisecondsSinceEpoch,
          'ok': true,
        });
      },
    );

    test('the last 50, kept after a restart', () async {
      for (var i = 0; i < 60; i++) {
        Timings.record(TimingKind.things, Duration(milliseconds: i));
      }
      expect(Timings.all(), hasLength(Timings.max));
      expect(Timings.all().first.ms, 10);
      await pumpEventQueue();
      Timings.reset();
      expect(Timings.all(), hasLength(Timings.max));
      expect(Timings.all().last.ms, 59);
    });

    test('the median and the 95th percentile per kind', () {
      for (var ms = 1; ms <= 20; ms++) {
        Timings.record(TimingKind.readerPass, Duration(milliseconds: ms * 100));
      }
      Timings.record(TimingKind.modelLoad, const Duration(seconds: 12));
      expect(Timings.stats(TimingKind.readerPass), (
        p50: 1000,
        p95: 1900,
        n: 20,
      ));
      expect(Timings.stats(TimingKind.modelLoad), (
        p50: 12000,
        p95: 12000,
        n: 1,
      ));
      expect(Timings.stats(TimingKind.save), isNull);
      final text = Timings.asText();
      expect(text, contains('readerPass: p50 1000 ms, p95 1900 ms, n=20'));
      expect(text, contains('modelLoad 12000 ms'));
    });
  });

  group('the hidden Timing page', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      EasyLocalization.logger.enableBuildModes = [];
      await EasyLocalization.ensureInitialized();
    });

    Future<void> show(WidgetTester tester, Locale locale) async {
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
              home: const Scaffold(body: VersionTile(version: '1.0.0 (1)')),
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('the version tapped 7 times opens it; Copy gives plain text', (
      tester,
    ) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      await tester.runAsync(() async {
        Timings.record(TimingKind.save, const Duration(milliseconds: 180));
        Timings.record(
          TimingKind.readerPass,
          const Duration(milliseconds: 14200),
          ok: false,
        );
        await pumpEventQueue();
      });
      await show(tester, const Locale('en', 'GB'));
      expect(find.text('1.0.0 (1)'), findsOneWidget);
      for (var i = 0; i < 6; i++) {
        await tester.tap(find.text('Version'));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('Timing'), findsNothing);
      await tester.tap(find.text('Version'));
      await tester.pumpAndSettle();
      expect(find.text('Timing'), findsOneWidget);
      expect(find.text('Reader pass'), findsNWidgets(2));
      expect(find.text('14200 ms · failed'), findsOneWidget);
      expect(find.text('p50 180 ms · p95 180 ms · n = 1'), findsOneWidget);
      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();
      expect(copied, contains('save: p50 180 ms, p95 180 ms, n=1'));
      expect(copied, contains('readerPass 14200 ms FAILED'));
      expect(find.text('Copied'), findsOneWidget);
    });

    testWidgets('in Dutch', (tester) async {
      await show(tester, const Locale('nl', 'NL'));
      for (var i = 0; i < 7; i++) {
        await tester.tap(find.text('Versie'));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('Tijden'), findsOneWidget);
      expect(find.text('Kopiëren'), findsOneWidget);
      expect(find.text('Nog niets gemeten.'), findsOneWidget);
    });
  });
}
