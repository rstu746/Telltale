import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:advice_log/main.dart';
import 'package:advice_log/models/ai_tone.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/pages/history/history_page.dart';
import 'package:advice_log/pages/move/move_page.dart';
import 'package:advice_log/pages/home/home_page.dart';
import 'package:advice_log/pages/onboarding/bloc/onboarding_bloc.dart';
import 'package:advice_log/services/plan_moments.dart';
import 'package:advice_log/pages/shell/shell_page.dart';
import 'package:advice_log/pages/symptoms/symptoms_page.dart';
import 'package:advice_log/routes.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/appointment_prep.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/speech_input.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:advice_log/services/health/health_sample.dart';
import 'package:advice_log/services/reminder_service.dart';
import 'package:advice_log/services/health/health_source.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../health/fake_health_source.dart';

/// Replaces the Apple Health / Health Connect plugin, which tests can't call.
void useHealthSource(HealthSource source) {
  getIt.unregister<HealthSource>();
  getIt.registerLazySingleton<HealthSource>(() => source);
}

/// Plus on, for the screens that show Apple Health data.
void usePlus() {
  getIt.unregister<PlusService>();
  getIt.registerLazySingleton<PlusService>(
    () => PlusService(AppStoreGateway(), forced: true),
  );
}

/// Speech recognised "on the phone", as a test double.
class _FakeSpeech implements SpeechInput {
  _FakeSpeech({required this.supported});

  final bool supported;
  final asked = <String>[];
  void Function(String, bool)? words;
  void Function()? stopped;
  int starts = 0;

  @override
  Future<bool> available(String localeId) async {
    asked.add(localeId);
    return supported;
  }

  @override
  Future<bool> start(
    String localeId, {
    required void Function(String words, bool done) onWords,
    required void Function() onStopped,
  }) async {
    starts++;
    words = onWords;
    stopped = onStopped;
    return true;
  }

  @override
  Future<void> stop() async => stopped?.call();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('healthlog_widget');
    await Database.initForTesting(dir.path);
    await getIt.reset();
    registerServices();
    useHealthSource(FakeSource(const [], available: false));
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        EasyLocalization(
          path: 'assets/translations',
          supportedLocales: const [Locale('en', 'GB'), Locale('nl', 'NL')],
          fallbackLocale: const Locale('en', 'GB'),
          startLocale: const Locale('en', 'GB'),
          useOnlyLangCode: true,
          child: const MainApp(),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
  }

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
  }

  Finder tab(String name) => find.descendant(
    of: find.byKey(FloatingTabBar.barKey),
    matching: find.text(name),
  );

  /// Opens Everything noticed from History, then Trends and charts.
  Future<void> openTrends(WidgetTester tester) async {
    await tapAndSettle(tester, tab('History'));
    await tester.scrollUntilVisible(
      find.byKey(const Key('history_noticed')),
      300,
      scrollable: find
          .descendant(
            of: find.byType(HistoryPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tapAndSettle(tester, find.byKey(const Key('history_noticed')));
    await tester.scrollUntilVisible(
      find.text('Trends and charts'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tapAndSettle(tester, find.text('Trends and charts'));
  }

  /// Opens Me with the profile button at the top of Home.
  Future<void> openMe(WidgetTester tester) async {
    await tapAndSettle(tester, tab('Home'));
    await tester.scrollUntilVisible(
      find.byTooltip('Me'),
      -300,
      scrollable: find
          .descendant(
            of: find.byType(HomePage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tapAndSettle(tester, find.byTooltip('Me'));
  }

  testWidgets('onboarding: promise, what to track, first entry', (
    tester,
  ) async {
    await pumpApp(tester);

    expect(find.text('Your health, one line at a time'), findsOneWidget);
    expect(find.text('No account, no sign-up.'), findsOneWidget);
    final continueButton = find.widgetWithText(FilledButton, 'Continue');
    expect(tester.widget<FilledButton>(continueButton).onPressed, isNull);

    await tapAndSettle(tester, find.byType(Checkbox));
    expect(tester.widget<FilledButton>(continueButton).onPressed, isNotNull);

    await tapAndSettle(tester, continueButton);
    expect(find.text('What would you like to keep track of?'), findsOneWidget);
    // No name, reasons, tone or model download any more.
    expect(find.text('A bit about you'), findsNothing);
    await tapAndSettle(
      tester,
      find.widgetWithText(FilterChip, 'Headaches and migraine'),
    );
    // "Not sure yet" replaces a choice.
    await tapAndSettle(tester, find.widgetWithText(FilterChip, 'Not sure yet'));
    expect(
      tester
          .widget<FilterChip>(
            find.widgetWithText(FilterChip, 'Headaches and migraine'),
          )
          .selected,
      isFalse,
    );
    expect(find.text('Do you have an appointment coming up?'), findsOneWidget);
    await tapAndSettle(tester, find.widgetWithText(FilledButton, 'Continue'));

    // The on-device helper is offered, never required.
    expect(
      find.text('A helper that reads along, on this phone'),
      findsOneWidget,
    );
    await tapAndSettle(tester, find.widgetWithText(FilledButton, 'Continue'));

    expect(find.text('How are you today?'), findsOneWidget);
    // A new user starts the free trial here: saving entries needs it.
    expect(find.text('Try everything free for 30 days'), findsOneWidget);
    expect(find.text('Start the free trial'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'Headache since noon');
    await tester.pumpAndSettle();
    expect(find.text('Start the free trial'), findsOneWidget);
    expect(find.text('Private AI on your phone'), findsNothing);
  });

  test(
    'finishing onboarding saves what to track and the appointment',
    () async {
      final bloc = OnboardingBloc(getIt<SettingsRepository>());
      final visit = DateTime.now().add(const Duration(days: 10));
      bloc
        ..add(OnboardingDisclaimerAccepted(true))
        ..add(OnboardingFocusToggled('headache'))
        ..add(OnboardingFocusToggled('mood_sleep'))
        ..add(OnboardingNextVisitChanged(visit))
        ..add(CompleteOnboardingEvent());
      await bloc.stream.firstWhere((s) => s.completed);
      expect(Database.getSetting<List>('trackFocus'), [
        'headache',
        'mood_sleep',
      ]);
      expect(
        getIt<SettingsRepository>().getProfile().onboardingComplete,
        isTrue,
      );
      expect(
        PlanMoments.nextAppointment,
        DateTime(visit.year, visit.month, visit.day),
      );
      await bloc.close();
    },
  );

  testWidgets('returning user lands on the dashboard with all tabs', (
    tester,
  ) async {
    await tester.runAsync(
      () => getIt<SettingsRepository>().saveProfile(
        const UserProfile(
          name: 'Sam',
          tone: AiTone.empathetic,
          onboardingComplete: true,
        ),
      ),
    );
    await pumpApp(tester);

    expect(find.textContaining(', Sam'), findsOneWidget);
    // No AI badge, streak, check-in or monthly counts on Home.
    expect(find.text('Basic replies'), findsNothing);
    expect(find.text('Day streak'), findsNothing);
    expect(find.text('Daily check-in'), findsNothing);
    expect(find.text('Last 30 days'), findsNothing);
    expect(find.text('Your first entry'), findsOneWidget);
    // Nothing noticed yet, so no card for it.
    expect(find.text("What I've noticed"), findsNothing);

    await tapAndSettle(tester, tab('History'));
    expect(find.byType(HistoryPage), findsOneWidget);
    await tapAndSettle(tester, tab('Doctor'));
    expect(find.text('Next appointment'), findsOneWidget);
    expect(find.text('Share report'), findsOneWidget);
    await tapAndSettle(tester, tab('Move'));
    expect(find.byType(MovePage), findsOneWidget);
    expect(find.text('Active days'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await openMe(tester);
    expect(find.text('Me'), findsOneWidget);
    // No tone of voice and no cloud AI; the model runs on the phone only.
    expect(find.text('Tone of voice'), findsNothing);
    expect(find.text('Use cloud AI'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('AI on this phone (optional)'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('AI on this phone (optional)'), findsOneWidget);
  });

  testWidgets('device data shows on Move, Trends and Me', (tester) async {
    usePlus();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    useHealthSource(
      FakeSource([
        for (var i = 1; i <= 10; i++) ...[
          HealthSample(
            metric: HealthMetric.steps,
            value: 8000,
            from: today.subtract(Duration(days: i)),
            to: today.subtract(Duration(days: i - 1)),
            source: 'Garmin Connect',
          ),
          HealthSample(
            metric: HealthMetric.sleepAsleep,
            value: 450,
            from: today.subtract(Duration(days: i, hours: 1)),
            to: today
                .subtract(Duration(days: i - 1))
                .add(const Duration(hours: 6, minutes: 30)),
            source: 'Garmin Connect',
          ),
        ],
        HealthSample(
          metric: HealthMetric.steps,
          value: 4321,
          from: today,
          to: now,
          source: 'Garmin Connect',
        ),
        HealthSample(
          metric: HealthMetric.restingHeartRate,
          value: 54,
          from: today,
          to: today.add(const Duration(minutes: 1)),
          source: 'Garmin Connect',
        ),
      ]),
    );
    await tester.runAsync(
      () => getIt<SettingsRepository>().saveProfile(
        const UserProfile(name: 'Sam', onboardingComplete: true),
      ),
    );
    await pumpApp(tester);

    await tapAndSettle(tester, tab('Move'));
    final invite = find.text('Connect Apple Health');
    await tester.scrollUntilVisible(
      invite,
      200,
      scrollable: find
          .descendant(
            of: find.byType(MovePage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(invite, findsOneWidget);
    // Storage writes can't finish inside the fake-async test zone, so the
    // connection itself runs for real and the screens are then refreshed.
    await tester.runAsync(() => getIt<HealthRepository>().connect());
    refreshAll(tester.element(find.byType(MovePage)));
    final body = find.text('From Apple Health');
    for (var i = 0; i < 20 && body.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(body, findsOneWidget);
    expect(find.text('4,321'), findsOneWidget);
    expect(find.text('54 bpm'), findsOneWidget);

    await tapAndSettle(tester, tab('Home'));
    await openTrends(tester);
    await tester.scrollUntilVisible(
      find.text('Body & activity'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Body & activity'), findsOneWidget);
    expect(find.text('Sleep'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await openMe(tester);
    await tester.scrollUntilVisible(
      find.text('Connected to Apple Health'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Disconnect and delete'), findsOneWidget);
  });

  testWidgets('Home asks how yesterday\'s symptom is going', (tester) async {
    await tester.runAsync(() async {
      await getIt<SettingsRepository>().saveProfile(
        const UserProfile(name: 'Sam', onboardingComplete: true),
      );
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      final chat = await Database.createChat(
        title: 'Throbbing headache',
        createdAt: yesterday,
      );
      await Database.updateChat(
        chat.copyWith(domainId: 'headache', tag: 'Headache'),
      );
      await Database.createMessage(
        chatId: chat.id,
        content: 'Throbbing headache since lunch',
        isByUser: true,
        timestamp: yesterday,
      );
    });
    await pumpApp(tester);

    // Yesterday's entry as a quote, with one question inside the card.
    expect(find.text('YESTERDAY'), findsOneWidget);
    expect(find.text('“Throbbing headache since lunch”'), findsOneWidget);
    final question = find.text('Headache: how is it today?');
    expect(question, findsOneWidget);
    for (final answer in ['Gone', 'Better', 'Same', 'Worse']) {
      expect(find.text(answer), findsOneWidget);
    }

    // Storage writes can't finish inside the fake-async test zone, so the
    // answer the "Better" button sends is saved for real, then the screens
    // refresh.
    final id = Database.getAllChats().single.id;
    await tester.runAsync(() async {
      await getIt<ChatRepository>().addFollowUp(
        id,
        'Update: feeling better today.',
      );
      await getIt<ReminderService>().markFollowedUp(id);
    });
    refreshAll(tester.element(find.byType(HomePage)));
    for (var i = 0; i < 20 && question.evaluate().isNotEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(question, findsNothing);
    final messages = Database.getMessagesForChat(
      Database.getAllChats().single.id,
    );
    expect(messages.last.content, 'Update: feeling better today.');
  });

  testWidgets('the privacy policy opens from Me', (tester) async {
    await tester.runAsync(
      () => getIt<SettingsRepository>().saveProfile(
        const UserProfile(name: 'Sam', onboardingComplete: true),
      ),
    );
    await pumpApp(tester);
    await tapAndSettle(tester, find.byTooltip('Me'));
    await tester.scrollUntilVisible(
      find.text('Privacy policy'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tapAndSettle(tester, find.text('Privacy policy'));
    for (
      var i = 0;
      i < 20 && find.text('What the app keeps, and where').evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(find.text('What the app keeps, and where'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('The AI assistant'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('The AI assistant'), findsOneWidget);
  });

  testWidgets('Trends has no general self-care tips any more', (tester) async {
    await tester.runAsync(() async {
      await getIt<SettingsRepository>().saveProfile(
        const UserProfile(name: 'Sam', onboardingComplete: true),
      );
      for (final days in [1, 3]) {
        final at = DateTime.now().subtract(Duration(days: days));
        final chat = await Database.createChat(
          title: 'Headache',
          createdAt: at,
        );
        await Database.updateChat(
          chat.copyWith(domainId: 'headache', tag: 'Headache', severity: 3),
        );
        await Database.createMessage(
          chatId: chat.id,
          content: 'Throbbing headache this afternoon',
          isByUser: true,
          timestamp: at,
        );
      }
    });
    await pumpApp(tester);
    await openTrends(tester);
    await tester.scrollUntilVisible(
      find.text('Patterns over time'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    // What came up most is counted; no tips for it ("2× in this period").
    expect(find.text('2× in this period'), findsNothing);
    expect(find.textContaining('paracetamol'), findsNothing);
  });

  testWidgets('All symptoms shows a link over months once it passed the '
      'checks', (tester) async {
    // Patterns come with a plan or the trial.
    usePlus();
    // Sixteen weeks: busy days, then a headache within two days most of
    // the time, and now and then a headache out of nowhere.
    await tester.runAsync(() async {
      await getIt<SettingsRepository>().saveProfile(
        const UserProfile(name: 'Ilse', onboardingComplete: true),
      );
      final r = Random(1);
      const days = 112;
      final busy = <int>{}, headache = <int>{};
      for (var d = 0; d < days; d++) {
        if (r.nextDouble() < 0.22) busy.add(d);
      }
      for (final b in busy) {
        if (r.nextDouble() < 0.85) headache.add(b + 1 + r.nextInt(2));
      }
      for (var d = 0; d < days; d++) {
        if (r.nextDouble() < 0.06) headache.add(d);
      }
      final today = DateTime.now();
      for (var d = 0; d < days; d++) {
        final at = DateTime(today.year, today.month, today.day - days + d, 20);
        final ache = headache.contains(d);
        final text = [
          if (busy.contains(d)) 'Office day, then dinner with friends.',
          if (ache) 'Headache tonight.',
          if (!busy.contains(d) && !ache) 'Quiet day.',
        ].join(' ');
        final chat = await Database.createChat(
          title: ache ? 'Headache' : 'Day',
          createdAt: at,
        );
        await Database.updateChat(
          chat.copyWith(
            domainId: ache ? 'headache' : 'general',
            tag: ache ? 'Headache' : 'Day',
            severity: ache ? 5 : null,
          ),
        );
        await Database.createMessage(
          chatId: chat.id,
          content: text,
          isByUser: true,
          timestamp: at,
        );
      }
    });
    await pumpApp(tester);
    await openTrends(tester);
    await tester.scrollUntilVisible(
      find.text('See every symptom'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tapAndSettle(tester, find.text('See every symptom'));
    final list = find
        .descendant(
          of: find.byType(SymptomsPage),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Passed the checks'),
      300,
      scrollable: list,
    );
    expect(
      find.textContaining('busy days, you logged headache within 2 days'),
      findsOneWidget,
    );
    // The days behind it, on request.
    await tester.scrollUntilVisible(
      find.text('See the days'),
      100,
      scrollable: list,
    );
    await tapAndSettle(tester, find.text('See the days'));
    expect(find.text('Hide the days'), findsOneWidget);
  });

  testWidgets('All symptoms lists every mention and counts patterns', (
    tester,
  ) async {
    usePlus();
    await tester.runAsync(() async {
      await getIt<SettingsRepository>().saveProfile(
        const UserProfile(name: 'Sam', onboardingComplete: true),
      );
      for (final (days, text) in [
        (1, 'Throbbing headache this afternoon, lots of coffee'),
        (3, 'Headache again after coffee'),
        (5, 'Stiff back and a headache'),
      ]) {
        final at = DateTime.now().subtract(Duration(days: days));
        final chat = await Database.createChat(
          title: 'Headache',
          createdAt: at,
        );
        await Database.updateChat(
          chat.copyWith(domainId: 'headache', tag: 'Headache', severity: 3),
        );
        await Database.createMessage(
          chatId: chat.id,
          content: text,
          isByUser: true,
          timestamp: at,
        );
      }
    });
    await pumpApp(tester);
    await openTrends(tester);
    await tester.scrollUntilVisible(
      find.text('See every symptom'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tapAndSettle(tester, find.text('See every symptom'));
    expect(find.text('All (3)'), findsOneWidget);
    expect(find.text('Patterns across your symptoms'), findsOneWidget);
    expect(
      find.text(
        'Symptoms on 3 of the 3 days you wrote in the journal (30-day period).',
      ),
      findsOneWidget,
    );
    // Three days are not enough to claim a pattern over time: it says so.
    await tester.scrollUntilVisible(
      find.textContaining('Nothing reliable yet'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(SymptomsPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Patterns over time'), findsOneWidget);
    expect(find.textContaining('Nothing reliable yet'), findsOneWidget);
    expect(find.text('Track a hunch'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byType(TextField).first,
      -300,
      scrollable: find
          .descendant(
            of: find.byType(SymptomsPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.enterText(find.byType(TextField).first, 'coffee');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('2 entries'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(SymptomsPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('2 entries'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('Headache again after coffee'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(SymptomsPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.textContaining('Stiff back'), findsNothing);
  });

  testWidgets(
    'Medicines today: one tap to mark taken, no dose check on a repeat',
    (tester) async {
      final repo = getIt<MedicineRepository>();
      await tester.runAsync(() async {
        await getIt<SettingsRepository>().saveProfile(
          const UserProfile(name: 'Sam', onboardingComplete: true),
        );
        await repo.save(
          Medicine(
            id: 'para',
            name: 'Paracetamol',
            dose: '500 mg',
            kind: MedicineKind.asNeeded,
            added: DateTime.now().subtract(const Duration(days: 2)),
          ),
        );
        await repo.take(
          repo.byId('para')!,
          at: DateTime.now().subtract(const Duration(hours: 1)),
        );
      });
      await pumpApp(tester);
      expect(find.text('Medicines today'), findsOneWidget);
      await tester.ensureVisible(find.text('Paracetamol 500 mg'));
      // Clear of the floating tab bar.
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('Paracetamol 500 mg'));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
      // Logged as it happened: no dialog about the gap between doses.
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.textContaining('Leave at least 4 hours'), findsNothing);
      expect(repo.doses(), hasLength(2));
    },
  );

  testWidgets('Appointment list from own entries, edited, shown large', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await getIt<SettingsRepository>().saveProfile(
        const UserProfile(name: 'Sam', onboardingComplete: true),
      );
      for (final (days, text) in [
        (2, 'Headache behind my eyes'),
        (6, 'Headache again. Should I worry about these headaches?'),
      ]) {
        final at = DateTime.now().subtract(Duration(days: days));
        final chat = await Database.createChat(
          title: 'Headache',
          createdAt: at,
        );
        await Database.updateChat(
          chat.copyWith(domainId: 'headache', tag: 'Headache', severity: 3),
        );
        await Database.createMessage(
          chatId: chat.id,
          content: text,
          isByUser: true,
          timestamp: at,
        );
      }
    });
    await pumpApp(tester);
    await tapAndSettle(tester, tab('Doctor'));
    await tester.tap(find.text('My questions'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // The list is built from the entries on disk: let that finish.
    for (
      var i = 0;
      i < 10 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
    }
    await tester.pumpAndSettle();
    expect(find.text('Appointment list'), findsOneWidget);
    expect(find.textContaining('Headache: on 2 days'), findsOneWidget);
    expect(find.text('Should I worry about these headaches?'), findsOneWidget);
    final idea = find.text('Do I need any tests?');
    await tester.ensureVisible(idea);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(idea);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(AppointmentPreps.load()!.points.last.text, 'Do I need any tests?');
    await tapAndSettle(tester, find.byIcon(Icons.text_increase).first);
    expect(find.text('To discuss'), findsOneWidget);
    expect(find.text('3.'), findsOneWidget);
  });

  testWidgets('Move is a tab, Write sits between the tabs', (tester) async {
    await tester.runAsync(
      () => getIt<SettingsRepository>().saveProfile(
        const UserProfile(name: 'Sam', onboardingComplete: true),
      ),
    );
    await pumpApp(tester);
    expect(Routes.tabs, [
      Routes.overview,
      Routes.history,
      Routes.doctor,
      Routes.move,
    ]);
    for (final name in ['Home', 'History', 'Write', 'Doctor', 'Move']) {
      expect(tab(name), findsOneWidget);
    }
    expect(find.byType(MovePage, skipOffstage: false), findsOneWidget);
    refreshAll(tester.element(find.byType(HomePage)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  Future<void> openNewEntry(WidgetTester tester, SpeechInput speech) async {
    getIt.unregister<SpeechInput>();
    getIt.registerLazySingleton<SpeechInput>(() => speech);
    await tester.runAsync(
      () => getIt<SettingsRepository>().saveProfile(
        const UserProfile(name: 'Sam', onboardingComplete: true),
      ),
    );
    await pumpApp(tester);
    unawaited(openLog(tester.element(find.byType(HomePage))));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('speaking an entry fills the field; nothing is sent', (
    tester,
  ) async {
    final speech = _FakeSpeech(supported: true);
    await openNewEntry(tester, speech);
    expect(speech.asked, contains('en_GB'));

    await tapAndSettle(tester, find.byTooltip('Speak instead of typing'));
    expect(find.byTooltip('Stop listening'), findsOneWidget);
    speech.words!('my knee hurts', false);
    await tester.pump();
    speech.words!('my knee hurts since yesterday', true);
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField).last);
    expect(field.controller!.text, 'my knee hurts since yesterday');

    await tapAndSettle(tester, find.byTooltip('Stop listening'));
    expect(find.byTooltip('Speak instead of typing'), findsOneWidget);
    // Still only in the field: the user sends it.
    expect(find.text('my knee hurts since yesterday'), findsOneWidget);
  });

  testWidgets('a pause does not cut a spoken entry off; stop does', (
    tester,
  ) async {
    final speech = _FakeSpeech(supported: true);
    await openNewEntry(tester, speech);
    await tapAndSettle(tester, find.byTooltip('Speak instead of typing'));
    speech.words!('did a leg session at the gym', true);
    await tester.pump();

    // The recognizer stops by itself after a pause: it carries on.
    speech.stopped!();
    await tester.pump(const Duration(milliseconds: 500));
    expect(speech.starts, 2);
    expect(find.byTooltip('Stop listening'), findsOneWidget);
    speech.words!('then walked the dog', true);
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField).last);
    expect(
      field.controller!.text,
      'did a leg session at the gym then walked the dog',
    );

    await tapAndSettle(tester, find.byTooltip('Stop listening'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(speech.starts, 2);
    expect(find.byTooltip('Speak instead of typing'), findsOneWidget);
  });

  testWidgets('no microphone where the phone cannot recognise speech itself', (
    tester,
  ) async {
    await openNewEntry(tester, _FakeSpeech(supported: false));
    expect(find.byTooltip('Speak instead of typing'), findsNothing);
  });
}
