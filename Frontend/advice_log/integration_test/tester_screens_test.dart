// Captures the main screens with three weeks of realistic data, for tester
// reviews. Skipped unless SCREENSHOT_DIR is set.
//
//   xvfb-run flutter test integration_test/tester_screens_test.dart -d linux \
//     --dart-define=SCREENSHOT_DIR=/tmp/shots
import 'dart:io';
import 'dart:ui' as ui;

import 'package:advice_log/main.dart';
import 'package:advice_log/models/ai_tone.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/health/health_sample.dart';
import 'package:advice_log/services/health/health_source.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _dir = String.fromEnvironment('SCREENSHOT_DIR');

class _AppleHealth implements HealthSource {
  @override
  String get platformName => 'Apple Health';
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<bool> requestAccess() async => true;
  @override
  Future<void> install() async {}
  @override
  Future<List<HealthSample>> read(DateTime from, DateTime to) async => [];
  @override
  List<String> get failures => const [];
}

/// (days ago, hour, domain, tag, severity, title, what they wrote, update)
const _entries = [
  (
    20,
    9,
    'headache',
    'Headache',
    3,
    'Headache behind the eyes',
    'Dull headache behind my eyes after a long day at the screen',
    'better',
  ),
  (
    18,
    8,
    'sleep',
    'Poor sleep',
    2,
    "Didn't sleep well",
    "Didn't sleep well, kept waking up around 3",
    null,
  ),
  (
    17,
    13,
    'headache',
    'Migraine',
    4,
    'Migraine with light sensitivity',
    'Migraine on the left side, light hurts, 7/10, slept 5 hours',
    'better',
  ),
  (
    14,
    10,
    'respiratory',
    'Common cold',
    3,
    'Cold coming on',
    'Sore throat and blocked nose, feel run down',
    'same',
  ),
  (
    13,
    8,
    'sleep',
    'Poor sleep',
    2,
    'Bad night with the cold',
    "Couldn't sleep because of my blocked nose",
    null,
  ),
  (
    11,
    18,
    'headache',
    'Headache',
    2,
    'Mild headache',
    'Mild headache in the evening, drank too little water',
    null,
  ),
  (
    8,
    19,
    'injury',
    'Sprained ankle',
    3,
    'Rolled my ankle running',
    'Rolled my ankle on my run, swollen but I can walk on it',
    'better',
  ),
  (
    6,
    7,
    'sleep',
    'Poor sleep',
    2,
    'Short night',
    'Only 5 hours of sleep, stressed about work',
    null,
  ),
  (
    5,
    14,
    'headache',
    'Migraine',
    4,
    'Migraine again',
    'Migraine again after a short night, 8/10',
    'same',
  ),
  (
    1,
    15,
    'headache',
    'Headache',
    3,
    'Throbbing headache',
    'Throbbing headache this afternoon after skipping lunch',
    null,
  ),
];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final boundary = GlobalKey();

  testWidgets(
    'screens with three weeks of data',
    (tester) async {
      tester.view.physicalSize = const Size(780, 1688);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);

      Future<void> settle([int ms = 400]) async {
        await tester.runAsync(
          () => Future<void>.delayed(Duration(milliseconds: ms)),
        );
        await tester.pump();
      }

      Future<void> shot(String name) async {
        await settle(700);
        await tester.runAsync(() async {
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await render.toImage(pixelRatio: 1.5);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(
            '$_dir/$name.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
        });
        // ignore: avoid_print
        print('saved $name');
      }

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder.first);
        await tester.pump();
        await tester.tap(finder.first);
        await settle(600);
      }

      Future<void> scrollTo(Finder finder) async {
        await tester.scrollUntilVisible(
          finder,
          250,
          scrollable: find.byType(Scrollable).last,
        );
        await settle();
      }

      await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('healthlog_tester');
        await Database.initForTesting(dir.path);
        registerServices();
        getIt.unregister<HealthSource>();
        getIt.registerLazySingleton<HealthSource>(() => _AppleHealth());
        final settings = getIt<SettingsRepository>();
        await settings.setOnDeviceModelId('gemma-4-e2b');
        await settings.saveProfile(
          const UserProfile(
            name: 'Maya',
            tone: AiTone.empathetic,
            onboardingComplete: true,
          ),
        );
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        for (final (ago, hour, domain, tag, sev, title, text, update)
            in _entries) {
          final at = today
              .subtract(Duration(days: ago))
              .add(Duration(hours: hour));
          final chat = await Database.createChat(title: title, createdAt: at);
          await Database.updateChat(
            chat.copyWith(
              domainId: domain,
              tag: tag,
              severity: sev,
              classificationConfirmed: true,
              updatedAt: at,
            ),
          );
          await Database.createMessage(
            chatId: chat.id,
            content: text,
            isByUser: true,
            timestamp: at,
          );
          await Database.createMessage(
            chatId: chat.id,
            content: 'Thanks, I have noted that.',
            isByUser: false,
            timestamp: at.add(const Duration(seconds: 20)),
          );
          if (update != null) {
            final next = at.add(const Duration(days: 1));
            await Database.createMessage(
              chatId: chat.id,
              content: switch (update) {
                'better' => 'Update: feeling better today.',
                'worse' => 'Update: worse today.',
                _ => 'Update: about the same today.',
              },
              isByUser: true,
              timestamp: next,
            );
            await Database.updateChat(
              Database.getChatById(chat.id)!.copyWith(updatedAt: next),
            );
          }
        }
        // Daily check-ins and Apple Health summaries for three weeks.
        final headacheDays = {
          for (final e in _entries)
            if (e.$3 == 'headache') e.$1,
        };
        for (var ago = 21; ago >= 0; ago--) {
          final day = today.subtract(Duration(days: ago));
          final rough = headacheDays.contains(ago);
          if (ago > 0) {
            await Database.saveCheckIn(
              CheckIn(
                day: CheckIn.dayKey(day),
                mood: rough ? 2 : 3 + (ago % 3 == 0 ? 1 : 0),
                energy: rough ? 2 : 3 + (ago % 4 == 0 ? 1 : 0),
                timestamp: day.add(const Duration(hours: 21)),
              ),
            );
          }
          await Database.saveDailyMetrics([
            DailyMetrics(
              day: CheckIn.dayKey(day),
              steps: ago == 0 ? 4120 : 6500 + (ago * 397) % 4000,
              sleepMinutes: rough ? 330 + ago % 40 : 420 + (ago * 13) % 60,
              restingHeartRate: rough ? 62 : 57 + (ago % 3).toDouble(),
              activeMinutes: ago == 0 ? 18 : 25 + (ago * 7) % 30,
              sources: const ['Garmin Connect'],
            ),
          ]);
        }
        await Database.setSetting('healthConnected', true);
        await Database.setSetting('healthLastSync', now.toIso8601String());
        await getIt<OnDeviceModelService>().initialize();
        await EasyLocalization.ensureInitialized();
      });

      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: EasyLocalization(
            path: 'assets/translations',
            supportedLocales: const [Locale('en', 'GB'), Locale('nl', 'NL')],
            fallbackLocale: const Locale('en', 'GB'),
            startLocale: const Locale('en', 'GB'),
            useOnlyLangCode: true,
            child: const MainApp(),
          ),
        ),
      );
      await settle(1500);
      await shot('01-today-top');
      await scrollTo(find.text('Body today'));
      await shot('02-today-body');
      await scrollTo(find.text('Recent entries'));
      await shot('03-today-recent');

      await tap(find.text('Journal'));
      await shot('04-journal');
      await tap(find.text('Rolled my ankle running'));
      await settle(1200);
      await shot('05-entry-conversation');
      await tap(find.byTooltip('Back'));
      await settle(800);

      await tap(find.text('Patterns'));
      await shot('06-insights-top');
      await scrollTo(find.text('Body & activity'));
      await shot('07-insights-body');

      await tap(find.byTooltip('Me'));
      await shot('10-settings-top');
      await scrollTo(find.text('Daily check-in reminder'));
      await shot('11-settings-reminders');
      await scrollTo(find.text('Back up'));
      await shot('12-settings-data');

      await tap(find.text('Visit'));
      await tap(find.text('Report').first);
      await settle(1500);
      await shot('13-report-top');
      await scrollTo(find.text('Summary'));
      await shot('14-report-summary');
      await scrollTo(find.text('Preview'));
      await shot('15-report-preview');
    },
    skip: _dir.isEmpty,
    timeout: const Timeout(Duration(minutes: 20)),
  );
}
