import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/insights_calculator.dart';
import 'package:advice_log/services/noticed_feed.dart';
import 'package:advice_log/services/reminder_service.dart';
import 'package:advice_log/services/symptom_log.dart';
import 'package:advice_log/widgets/counted_totals.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

part 'home_event.dart';
part 'home_state.dart';

class HomeBloc extends Bloc<HomeEvent, HomeState> {
  final ChatRepository _chatRepository;
  final CheckInRepository _checkInRepository;
  final SettingsRepository _settingsRepository;
  final HealthRepository? _healthRepository;
  final ReminderService? _reminders;
  final NoticedFeed? _noticedFeed;

  /// The last findings, kept while a new count runs in the background.
  NoticedSnapshot? _noticed;

  HomeBloc(
    this._chatRepository,
    this._checkInRepository,
    this._settingsRepository, {
    HealthRepository? health,
    this._reminders,
    NoticedFeed? noticed,
  }) : _healthRepository = health,
       _noticedFeed = noticed,
       super(InitialHomeState()) {
    on<InitializeHomeEvent>(_initialize);
    on<NoticedChangedEvent>((event, emit) async {
      if (await _loadNoticed()) emit(await _load());
    });
    _noticedFeed?.changed?.addListener(_noticedChanged);
    // New device data, whichever page fetched it (Move syncs on its own):
    // the sleep, steps and heart row reads this state.
    on<HealthChangedEvent>((event, emit) async => emit(await _load()));
    _healthRepository?.updates.addListener(_healthChanged);
    on<SaveCheckInEvent>(_saveCheckIn);
    on<CrisisCheckEvent>((event, emit) async {
      await _chatRepository.answerCrisisCheck(event.chatId, event.note);
      await _reminders?.markFollowedUp(event.chatId);
      emit(await _load());
    });
    on<FollowUpEvent>((event, emit) async {
      await _chatRepository.addFollowUp(event.chatId, event.note);
      await _reminders?.markFollowedUp(event.chatId);
      emit(await _load());
    });
    on<DismissHealthPromptEvent>((event, emit) async {
      await _healthRepository?.dismissPrompt();
      emit(await _load());
    });
  }

  Future<void> _initialize(
    InitializeHomeEvent event,
    Emitter<HomeState> emit,
  ) async {
    if (state is! HomeInitializedState) emit(LoadingHomeState());
    emit(await _load());

    // What the app noticed across entries: counted after Home shows, so
    // Home never waits for it.
    if (await _loadNoticed()) emit(await _load());

    // Import new device data in the background (at most every 30 minutes).
    // New days reload Home through [_healthChanged].
    final health = _healthRepository;
    if (health != null && health.isConnected) await health.sync();
  }

  void _noticedChanged() {
    if (!isClosed) add(NoticedChangedEvent());
  }

  void _healthChanged() {
    if (!isClosed) add(HealthChangedEvent());
  }

  /// Reads what was noticed; false when there is no feed or it failed.
  Future<bool> _loadNoticed() async {
    final feed = _noticedFeed;
    if (feed == null) return false;
    try {
      _noticed = await feed.load();
      return true;
    } catch (_) {
      // Nothing noticed this time; the next visit tries again.
      return false;
    }
  }

  @override
  Future<void> close() {
    _noticedFeed?.changed?.removeListener(_noticedChanged);
    _healthRepository?.updates.removeListener(_healthChanged);
    return super.close();
  }

  Future<void> _saveCheckIn(
    SaveCheckInEvent event,
    Emitter<HomeState> emit,
  ) async {
    await _checkInRepository.saveToday(mood: event.mood, energy: event.energy);
    emit(await _load());
  }

  Future<HomeInitializedState> _load() async {
    final chats = await _chatRepository.getAllChats();
    // After a remark about suicide or self-harm: a gentle "how are you
    // doing now?" with the crisis lines, never "Yesterday: poor sleep".
    final crisis = _chatRepository.crisisToCheck();
    final now = DateTime.now();
    final month = SymptomLog(
      chats,
      from: DateTime(now.year, now.month, now.day - 29),
      to: now,
      textOf: _chatRepository.userWords,
      alarmed: _chatRepository.isAlarm,
    );

    final entries = InsightsCalculator.journalEntries(chats);
    final latest = entries.firstOrNull;
    return HomeInitializedState(
      profile: _settingsRepository.getProfile(),
      recentChats: chats.take(3).toList(),
      latest: latest,
      latestWords: latest == null ? '' : _chatRepository.userWords(latest),
      noticed: _noticed,
      // Counted as Insights counts them: journal entries, the last 7
      // calendar days.
      totalEntries: entries.length,
      entriesThisWeek: InsightsCalculator.journalEntries(chats, days: 7).length,
      todayCheckIn: _checkInRepository.getToday(),
      monthCounts: countedTotals(month),
      monthDaysLogged: month.journalDays.length,
      health: await _healthRepository?.overview(),
      crisisCheck: crisis.firstOrNull,
      followUps: [
        for (final c in _reminders?.pendingFollowUps(chats) ?? const <Chat>[])
          if (_chatRepository.alarmOf(c)?.kind != 'crisis') c,
      ],
    );
  }
}
