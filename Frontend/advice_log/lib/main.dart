import 'dart:async';

import 'package:advice_log/services/share_files.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:advice_log/pages/chat/chat_page.dart';
import 'package:advice_log/pages/exercise/bloc/exercise_bloc.dart';
import 'package:advice_log/pages/home/bloc/home_bloc.dart';
import 'package:advice_log/pages/insights/bloc/insights_bloc.dart';
import 'package:advice_log/pages/insights/insights_page.dart';
import 'package:advice_log/pages/journal/bloc/journal_bloc.dart';
import 'package:advice_log/pages/medicines/medicines_page.dart';
import 'package:advice_log/pages/onboarding/onboarding_page.dart';
import 'package:advice_log/pages/report/report_page.dart';
import 'package:advice_log/pages/settings/bloc/settings_bloc.dart';
import 'package:advice_log/pages/shell/shell_page.dart';
import 'package:advice_log/pages/start/start_problem_page.dart';
import 'package:advice_log/pages/write/write_sheet.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/repositories/programme_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/routes.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/plan_moments.dart';
import 'package:advice_log/services/app_lock_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/journal_files.dart';
import 'package:advice_log/services/llm/ai_engine_router.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:advice_log/services/reminder_service.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/app_lock_gate.dart';
import 'package:advice_log/widgets/keyboard_dismiss.dart';
import 'package:flutter/foundation.dart';
import 'package:advice_log/services/noticed_feed.dart';
import 'package:advice_log/services/patterns/pattern_work.dart';
import 'package:advice_log/services/piece_edits.dart';
import 'package:flutter/material.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

Widget _localized(Widget child) => EasyLocalization(
  path: 'assets/translations',
  // British English: "Friday 4 December", the NHS's own spelling.
  supportedLocales: const [Locale('en', 'GB'), Locale('nl', 'NL')],
  fallbackLocale: const Locale('en', 'GB'),
  useFallbackTranslations: true,
  useOnlyLangCode: true,
  child: child,
);

/// What a tapped notification opens: a follow-up its entry, a medicine
/// reminder Medicines, the daily check-in Write, and the weekly one Trends
/// and charts over the last 7 days. Waits until the app is on screen (it
/// may only just be starting) and, with the app lock on, is unlocked.
void openFromNotification(String? payload) {
  if (payload == null) return;
  whenAppIsOpen((navigator) => unawaited(_openPayload(navigator, payload)));
}

/// Runs [run] once the app's pages are there and not behind the app lock.
void whenAppIsOpen(void Function(NavigatorState navigator) run) {
  final navigator = appNavigatorKey.currentState;
  if (navigator == null) {
    // Still starting: the frame that shows the app comes back here.
    WidgetsBinding.instance.addPostFrameCallback((_) => whenAppIsOpen(run));
    return;
  }
  final locked = getIt<AppLockService>().locked;
  if (!locked.value) return run(navigator);
  void unlocked() {
    if (locked.value) return;
    locked.removeListener(unlocked);
    whenAppIsOpen(run);
  }

  locked.addListener(unlocked);
}

Future<void> _openPayload(NavigatorState navigator, String payload) async {
  if (!getIt<SettingsRepository>().getProfile().onboardingComplete) return;
  final context = navigator.context;
  if (payload.startsWith(ReminderService.chatPayloadPrefix)) {
    final chatId = payload.substring(ReminderService.chatPayloadPrefix.length);
    // A follow-up for an entry deleted since (or all data deleted): the
    // app just opens, not an empty entry.
    if (Database.getChatById(chatId) == null) return;
    await navigator.pushNamed(
      Routes.chat.path,
      arguments: ChatPageArgs(chatId: chatId),
    );
  } else if (payload == ReminderService.medicinesPayload) {
    await navigator.push(
      MaterialPageRoute<void>(builder: (_) => const MedicinesPage()),
    );
  } else if (payload == ReminderService.checkInPayload) {
    // Already writing: leave the words there as they are.
    if (_isWriting(context)) return;
    // Refreshes the tabs itself.
    return showWriteSheet(context);
  } else if (payload == ReminderService.weekPayload) {
    context.read<InsightsBloc>().add(LoadInsightsEvent(periodDays: 7));
    await navigator.push(
      // ignore: prefer_const_constructors
      MaterialPageRoute<void>(builder: (_) => InsightsPage()),
    );
  } else {
    return;
  }
  if (context.mounted) refreshAll(context);
}

/// Whether the Write sheet is open anywhere in the app.
bool _isWriting(BuildContext context) {
  var found = false;
  void visit(Element e) {
    if (found) return;
    if (e.widget is WriteSheet) {
      found = true;
    } else {
      e.visitChildElements(visit);
    }
  }

  context.visitChildElements(visit);
  return found;
}

Future<void> main() async {
  // Nothing in a release build writes to the device log: messages there can
  // be read with a cable and developer tools.
  if (kReleaseMode) debugPrint = (String? message, {int? wrapWidth}) {};
  WidgetsFlutterBinding.ensureInitialized();
  await EasyLocalization.ensureInitialized();
  // Day and month names in every language ("23 nov", not "23 Nov").
  await initializeDateFormatting();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  await startApp();
}

/// Opens the journal and shows the app. When the journal can't be opened,
/// a screen says so instead, with nothing changed; its buttons come back
/// here.
Future<void> startApp({
  Future<void> Function() openJournal = Database.init,
}) async {
  try {
    await openJournal();
  } catch (e) {
    debugPrint('The journal could not be opened: $e');
    runApp(
      _localized(
        StartProblemApp(
          locked: e is JournalLockedException,
          openJournal: openJournal,
          onRetry: () => startApp(openJournal: openJournal),
        ),
      ),
    );
    return;
  }
  await setupDependencies(initDatabase: false);
  // A corrected entry the app was closed in the middle of.
  await getIt<ChatRepository>().finishChanges();
  // The first day of use, and whether the trial offer shows today.
  await PlanMoments.startRun();
  // Shared files left from a share the app was closed during, and the copies
  // share_plus keeps on Android.
  ShareFiles.clear(atLaunch: true);
  final reminders = getIt<ReminderService>();
  try {
    await reminders.init(openFromNotification);
  } catch (e) {
    debugPrint('Reminders unavailable: $e');
  }
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    openFromNotification(await reminders.launchPayload());
    // A weekly reminder set by an earlier version named a screen that is
    // gone and opened nothing. In the app's language, so once it is loaded.
    whenAppIsOpen((_) => unawaited(reminders.renewWeekly()));
  });
  // Loading the AI on this phone takes from seconds to over a minute the
  // first time: start it in the background once the app is up, so the
  // first read doesn't wait for it. Only when it is turned on and its file
  // is there; nothing waits for this, not the screen and not a save.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    Timer(const Duration(seconds: 2), getIt<OnDeviceModelService>().warmUp);
    // The AI reads across the journal at most once a day: while the phone
    // charges, or once the app has been open a moment.
    PatternWork.watchPower();
    PatternWork.appOpened();
    AppLifecycleListener(onResume: PatternWork.appOpened);
  });
  runApp(_localized(const MainApp()));
}

class MainApp extends StatelessWidget {
  const MainApp({super.key});

  @override
  Widget build(BuildContext context) {
    final profile = getIt<SettingsRepository>().getProfile();
    // Dates written without a locale ("21 nov" in a summary) follow the
    // app's language.
    Intl.defaultLocale = context.locale.languageCode;

    return MultiBlocProvider(
      providers: [
        BlocProvider(
          create: (_) => HomeBloc(
            getIt<ChatRepository>(),
            getIt<CheckInRepository>(),
            getIt<SettingsRepository>(),
            health: getIt<HealthRepository>(),
            reminders: getIt<ReminderService>(),
            noticed: getIt<NoticedFeed>(),
          )..add(InitializeHomeEvent()),
        ),
        BlocProvider(
          create: (_) =>
              JournalBloc(getIt<ChatRepository>())..add(LoadJournalEvent()),
        ),
        BlocProvider(
          create: (_) => InsightsBloc(
            getIt<ChatRepository>(),
            getIt<CheckInRepository>(),
            health: getIt<HealthRepository>(),
            exercise: getIt<ExerciseRepository>(),
          )..add(LoadInsightsEvent()),
        ),
        BlocProvider(
          create: (_) => ExerciseBloc(
            getIt<ExerciseRepository>(),
            getIt<ChatRepository>(),
            getIt<CheckInRepository>(),
            health: getIt<HealthRepository>(),
            programmes: getIt<ProgrammeRepository>(),
          )..add(LoadExerciseEvent(languageCode: context.locale.languageCode)),
        ),
        BlocProvider(
          create: (_) => SettingsBloc(
            getIt<SettingsRepository>(),
            getIt<AiEngineRouter>(),
            health: getIt<HealthRepository>(),
            reminders: getIt<ReminderService>(),
          )..add(LoadSettingsEvent()),
        ),
      ],
      child: MaterialApp(
        theme: themeData,
        darkTheme: darkThemeData,
        themeMode: ThemeMode.system,
        locale: context.locale,
        supportedLocales: context.supportedLocales,
        localizationsDelegates: context.localizationDelegates,
        debugShowCheckedModeBanner: false,
        navigatorKey: appNavigatorKey,
        onGenerateTitle: (_) => 'app_title'.tr(),
        navigatorObservers: [KeyboardDismissObserver()],
        builder: (context, child) => TapOutsideToHideKeyboard(
          child: AppLockGate(service: getIt<AppLockService>(), child: child!),
        ),
        initialRoute: profile.onboardingComplete
            ? Routes.home.path
            : Routes.onboarding.path,
        routes: {
          Routes.onboarding.path: (_) => const OnboardingPage(),
          Routes.home.path: (_) => const ShellPage(),
          Routes.report.path: (_) => const ReportPage(),
        },
        onGenerateRoute: (settings) {
          if (settings.name == Routes.chat.path) {
            final args = settings.arguments as ChatPageArgs?;
            return MaterialPageRoute(
              settings: settings,
              builder: (_) => ChatPage(
                chatId: args?.chatId,
                draft: args?.draft,
                send: args?.send ?? false,
                at: args?.at,
                things: args?.things ?? const [],
                pieces: args?.pieces ?? const EntryDraft([]),
                firstLine: args?.firstLine ?? false,
              ),
            );
          }
          return null;
        },
      ),
    );
  }
}
