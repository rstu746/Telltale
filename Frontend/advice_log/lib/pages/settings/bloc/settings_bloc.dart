import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/llm/ai_engine_router.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:advice_log/services/reminder_service.dart';
import 'package:advice_log/services/understanding/understanding_model_service.dart';
import 'package:advice_log/service_locator.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

part 'settings_event.dart';
part 'settings_state.dart';

class SettingsBloc extends Bloc<SettingsEvent, SettingsState> {
  final SettingsRepository _settingsRepository;
  final OnDeviceModelService _onDeviceModels;
  final HealthRepository? _healthRepository;
  final ReminderService? _reminders;

  SettingsBloc(
    this._settingsRepository,
    AiEngineRouter router, {
    HealthRepository? health,
    this._reminders,
  }) : _onDeviceModels = router.onDeviceModels,
       _healthRepository = health,
       super(SettingsLoadingState()) {
    on<LoadSettingsEvent>((event, emit) async => emit(await _load()));
    on<SyncHealthEvent>((event, emit) async {
      final health = _healthRepository;
      if (health == null) return;
      emit(await _load(healthSyncing: true));
      if (event.full) {
        await health.rereadAll();
      } else {
        await health.sync(force: true);
      }
      emit(await _load());
    });
    on<DisconnectHealthEvent>((event, emit) async {
      await _healthRepository?.disconnect();
      emit(await _load());
    });
    on<UpdateNameEvent>((event, emit) async {
      await _settingsRepository.saveProfile(
        _settingsRepository.getProfile().copyWith(name: event.name.trim()),
      );
      emit(await _load());
    });
    on<ClearHealthDataEvent>((event, emit) async {
      await _settingsRepository.clearHealthData();
      // Device data is a copy: it is imported again from scratch while the
      // connection stays on.
      await _healthRepository?.resetSync();
      emit(await _load());
    });
    on<ResetAppEvent>((event, emit) async {
      // A full reset also removes the downloaded model.
      if (_onDeviceModels.state.value.model != null) {
        await _onDeviceModels.uninstall();
      }
      if (getIt.isRegistered<UnderstandingModelService>() &&
          _settingsRepository.understandingInstalled) {
        await getIt<UnderstandingModelService>().uninstall();
      }
      await _settingsRepository.resetAll();
      emit(SettingsResetState());
    });
  }

  Future<SettingsLoadedState> _load({bool healthSyncing = false}) async =>
      SettingsLoadedState(
        profile: _settingsRepository.getProfile(),
        stats: Database.getDatabaseStats(),
        appLock: Database.getSetting<bool>('appLockEnabled') ?? false,
        dailyReminder: _reminders?.dailyEnabled ?? false,
        dailyReminderTime: _reminders == null
            ? '20:00'
            : '${_reminders.dailyTime.hour.toString().padLeft(2, '0')}:'
                  '${_reminders.dailyTime.minute.toString().padLeft(2, '0')}',
        followUps: _reminders?.followUpsEnabled ?? false,
        health: await _healthRepository?.overview(),
        healthSyncing: healthSyncing,
      );
}
