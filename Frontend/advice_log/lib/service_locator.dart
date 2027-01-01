import 'dart:async';

import 'package:advice_log/services/speech_input.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/repositories/programme_repository.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/app_lock_service.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/auto_backup_service.dart';
import 'package:advice_log/services/backup_service.dart';
import 'package:advice_log/services/challenges/challenge_autofill.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/journal_exercise.dart';
import 'package:advice_log/services/health/health_plugin_source.dart';
import 'package:advice_log/services/health/health_source.dart';
import 'package:advice_log/services/llm/ai_engine_router.dart';
import 'package:advice_log/services/llm/on_device_llm_engine.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:advice_log/services/understanding/understanding_model_service.dart';
import 'package:advice_log/services/engagement_service.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:advice_log/services/noticed_feed.dart';
import 'package:advice_log/services/patterns/pattern_reader.dart';
import 'package:advice_log/services/patterns/pattern_work.dart';
import 'package:advice_log/services/patterns/thing_reader.dart';
import 'package:advice_log/services/reminder_service.dart';
import 'package:get_it/get_it.dart';

final getIt = GetIt.instance;

Future<void> setupDependencies({bool initDatabase = true}) async {
  if (initDatabase) await Database.init();
  registerServices();
  // Registers the on-device runtime and restores a downloaded model. Fast:
  // the model itself is only loaded into memory on first use.
  await getIt<OnDeviceModelService>().initialize();
  await getIt<UnderstandingModelService>().initialize();
  // Purchases and renewals the App Store reports, also at start-up.
  getIt<PlusService>().start();
}

/// `--dart-define=PLUS=on|off` forces Plus for tests and screenshots.
const String _plusOverride = String.fromEnvironment('PLUS');

void registerServices() {
  getIt.registerLazySingleton<SpeechInput>(() => DeviceSpeechInput());
  getIt.registerLazySingleton<PlusService>(
    () => PlusService(
      AppStoreGateway(),
      forced: switch (_plusOverride) {
        'on' => true,
        'off' => false,
        _ => null,
      },
    ),
  );
  getIt.registerLazySingleton<EngagementService>(
    () => EngagementService(
      getIt<PlusService>(),
      entryCount: () => Database.getAllChats().length,
    ),
  );
  getIt.registerLazySingleton<SettingsRepository>(() => SettingsRepository());
  getIt.registerLazySingleton<CheckInRepository>(() => CheckInRepository());
  getIt.registerLazySingleton<ExerciseRepository>(
    () => ExerciseRepository(
      healthDays: () => getIt<HealthRepository>().recent(count: 60),
      journalSessions: () {
        final chats = getIt<ChatRepository>();
        final since = DateTime.now().subtract(const Duration(days: 70));
        return JournalExercise.sessionsFrom(
          Database.getAllChats().where((c) => c.createdAt.isAfter(since)),
          textOf: chats.userWords,
          alarmed: chats.isAlarm,
        );
      },
      onChanged: () => unawaited(getIt<ChallengeAutofill>().refresh()),
    ),
  );
  // Programmes: week-by-week plans on the Exercise tab (Plus).
  getIt.registerLazySingleton<ProgrammeRepository>(
    () => ProgrammeRepository(getIt<ExerciseRepository>()),
  );
  getIt.registerLazySingleton<Authenticator>(() => DeviceAuthenticator());
  getIt.registerLazySingleton<BackupService>(() => BackupService());
  // A daily encrypted copy in a folder the user chose (iCloud Drive,
  // Google Drive): the journal is otherwise only on this phone.
  getIt.registerLazySingleton<AutoBackupService>(
    () => AutoBackupService(
      folder: ChannelBackupFolder(),
      secrets: SecureSecretStore(),
      create: (password) => getIt<BackupService>().createBackup(password),
    ),
  );
  getIt.registerLazySingleton<NotificationGateway>(
    () => LocalNotificationGateway(),
  );
  getIt.registerLazySingleton<MedicineRepository>(() => MedicineRepository());
  getIt.registerLazySingleton<TrackerRepository>(() => TrackerRepository());
  // The challenge parts the app knows by itself: a diary entry, exercise.
  getIt.registerLazySingleton<ChallengeAutofill>(
    () => ChallengeAutofill(
      getIt<TrackerRepository>(),
      entries: Database.getAllChats,
      sessions: () => getIt<ExerciseRepository>().allSessions(),
    ),
  );
  getIt.registerLazySingleton<ReminderService>(
    () => ReminderService(getIt<NotificationGateway>()),
  );
  getIt.registerLazySingleton<AppLockService>(
    () => AppLockService(getIt<Authenticator>()),
  );

  getIt.registerLazySingleton<OnDeviceModelService>(() {
    final settings = getIt<SettingsRepository>();
    return OnDeviceModelService(
      readSelectedId: () => settings.onDeviceModelId,
      writeSelectedId: settings.setOnDeviceModelId,
    );
  });
  getIt.registerLazySingleton<UnderstandingModelService>(() {
    final settings = getIt<SettingsRepository>();
    return UnderstandingModelService(
      models: getIt<OnDeviceModelService>(),
      readInstalled: () => settings.understandingInstalled,
      writeInstalled: settings.setUnderstandingInstalled,
    );
  });
  getIt.registerLazySingleton<AiEngineRouter>(
    () => AiEngineRouter(
      onDeviceModels: getIt<OnDeviceModelService>(),
      onDevice: OnDeviceLlmEngine(getIt<OnDeviceModelService>()),
    ),
  );
  getIt.registerLazySingleton<AssistantService>(
    () => AssistantService(
      // Replies and tags come from rules only; the downloaded model is
      // "Writing help" for the report summary.
      engine: () => null,
      writingHelp: () => getIt<AiEngineRouter>().engine,
      understand: getIt<UnderstandingModelService>().classify,
      answers: () async {
        try {
          return AnswerLibrary.fromJson(
            await rootBundle.loadString(AnswerLibrary.asset),
          );
        } catch (e) {
          debugPrint('Answer library unavailable: $e');
          return null;
        }
      },
    ),
  );
  // The on-device model reads each entry for anything that may matter for
  // a pattern, then reads across all entries for possible links. Without
  // it, the app's own word list and rules do the same, more simply.
  getIt.registerLazySingleton<ThingReader>(
    () => ThingReader(() => getIt<AiEngineRouter>().engine),
  );
  getIt.registerLazySingleton<PatternReader>(
    () => PatternReader(() => getIt<AiEngineRouter>().engine),
  );
  // What Home, Move and "Everything noticed" show of the links above.
  getIt.registerLazySingleton<NoticedFeed>(
    () => SpottedFeed(translate: (k, {args}) => k.tr(namedArgs: args)),
  );
  getIt.registerLazySingleton<HealthSource>(() => HealthPluginSource());
  getIt.registerLazySingleton<HealthRepository>(
    () => HealthRepository(getIt<HealthSource>()),
  );
  getIt.registerLazySingleton<ChatRepository>(
    () => ChatRepository(
      getIt<AssistantService>(),
      getIt<SettingsRepository>(),
      healthContext: () => getIt<HealthRepository>().promptContext(),
      onEntryLogged: (chat) {
        getIt<ReminderService>().scheduleFollowUp(chat);
        // What the model reads in the entry and across the entries comes
        // later, in the background: saving never waits for it.
        PatternWork.entryLogged(chat, getIt<ChatRepository>().userWords(chat));
        unawaited(getIt<ChallengeAutofill>().refresh());
      },
      onEntryDeleted: (id) async {
        await getIt<ReminderService>().cancelFollowUp(id);
        await getIt<ChallengeAutofill>().refresh();
      },
    ),
  );
}
