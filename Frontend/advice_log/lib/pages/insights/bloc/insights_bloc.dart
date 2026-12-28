import 'package:advice_log/services/access.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/services/health/health_context.dart';
import 'package:advice_log/services/health/health_patterns.dart';
import 'package:advice_log/services/insights_calculator.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/period_summary.dart';
import 'package:advice_log/services/symptom_log.dart';
import 'package:advice_log/widgets/counted_totals.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/conditions.dart';
import 'package:advice_log/services/patterns/pattern_engine.dart';
import 'package:advice_log/services/patterns/pattern_finder.dart';
import 'package:advice_log/services/what_helps.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/services/tracker_stats.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

part 'insights_event.dart';
part 'insights_state.dart';

class InsightsBloc extends Bloc<InsightsEvent, InsightsState> {
  final ChatRepository _chatRepository;
  final CheckInRepository _checkInRepository;
  final HealthRepository? _healthRepository;
  final ExerciseRepository? _exerciseRepository;
  int _periodDays = 30;

  InsightsBloc(
    this._chatRepository,
    this._checkInRepository, {
    HealthRepository? health,
    JournalGuide? guide,
    ExerciseRepository? exercise,
  }) : _healthRepository = health,
       _exerciseRepository = exercise,
       super(InsightsLoadingState()) {
    on<LoadInsightsEvent>((event, emit) async {
      _periodDays = event.periodDays ?? _periodDays;
      final chats = await _chatRepository.getAllChats();
      emit(
        InsightsLoadedState(
          InsightsCalculator.calculate(
            textOf: _chatRepository.userWords,
            translate: (key) => key.tr(),
            alarmed: _chatRepository.isAlarm,
            chats: chats,
            checkIns: _checkInRepository.getAll(),
            periodDays: _periodDays,
          ),
          health: await _health(chats),
          // From all the notes, not only the period: it needs a few times.
          helps: WhatHelps.onPhone(
            translate: (key, {args}) => key.tr(namedArgs: args),
            chatRepository: _chatRepository,
            entries: chats,
          ),
          helpSources:
              (getIt.isRegistered<MedicineRepository>() &&
                  getIt<MedicineRepository>().all().isNotEmpty) ||
              (_exerciseRepository?.allSessions().isNotEmpty ?? false),
          summary: _summary(chats),
          exercise: _exercise(),
          counts: _counts(chats),
          finder: await _finder(),
          readings: _readings(chats),
          glucoseCondition: Readings.glucoseCondition(Conditions.all),
          trackers: _trackers(chats),
        ),
      );
    });
    on<AddHunchEvent>((event, emit) async {
      await Hunches.add(event.hunch);
      await _recount(emit);
    });
    on<RemoveHunchEvent>((event, emit) async {
      await Hunches.remove(event.hunch);
      await _recount(emit);
    });
  }

  /// The same days counted again with the hunches as stored now.
  Future<void> _recount(Emitter<InsightsState> emit) async {
    final s = state;
    if (s is! InsightsLoadedState) return;
    final run = s.finder;
    if (run == null) return;
    final again = await run.withHunches(Hunches.all());
    final now = state;
    if (now is InsightsLoadedState) emit(now.copyWith(finder: again));
  }

  /// Each complaint in the period with its days, as All symptoms counts.
  List<CountedTotal> _counts(List<Chat> chats) {
    final now = DateTime.now();
    return countedTotals(
      SymptomLog(
        chats,
        from: DateTime(now.year, now.month, now.day - (_periodDays - 1)),
        to: now,
        textOf: _chatRepository.userWords,
        alarmed: _chatRepository.isAlarm,
        translate: (key, {args}) => key.tr(namedArgs: args),
      ),
    );
  }

  /// The period summarised the way the doctor report does it: what came
  /// up most, what lasted or came back, severity, next-day updates.
  List<String> _summary(List<Chat> chats) {
    final now = DateTime.now();
    final start = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(Duration(days: _periodDays - 1));
    final entries = [
      for (final c in chats)
        if (!c.createdAt.isBefore(start) &&
            c.isClassified &&
            ComplaintCounts.isJournalEntry(c))
          c,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    if (entries.isEmpty) return const [];
    return PeriodSummary().localLines(
      PeriodFacts(
        from: start,
        to: now,
        entries: entries,
        allFollowUps: _chatRepository.allFollowUpOutcomes(entries),
        words: {for (final c in entries) c.id: _chatRepository.userWords(c)},
        alarmIds: {
          for (final c in entries)
            if (_chatRepository.isAlarm(c)) c.id,
        },
      ),
    );
  }

  /// The pattern finder over the last year (the period shown does not
  /// matter: slow patterns need months). Patterns need a plan or the
  /// trial: null without.
  Future<PatternRun?> _finder() async {
    if (!Access.has) return null;
    return PatternFinder.run(
      chats: _chatRepository,
      checkIns: _checkInRepository,
      health: _healthRepository,
      translate: (key, {args}) => key.tr(namedArgs: args),
    );
  }

  /// Each own tracker over the period, with the complaints on days with
  /// and without it; null without the tracker repository (tests).
  List<TrackerInsight>? _trackers(List<Chat> chats) {
    if (!getIt.isRegistered<TrackerRepository>()) return null;
    final repo = getIt<TrackerRepository>();
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day - (_periodDays - 1));
    final complaints = TrackerStats.complaintDays(
      [
        for (final c in chats)
          if (!c.createdAt.isBefore(start)) c,
      ],
      translate: (k, {args}) => k.tr(namedArgs: args),
      textOf: _chatRepository.userWords,
      alarmed: _chatRepository.isAlarm,
    );
    return [
      for (final t in repo.all())
        if (TrackerSummary.of(
              t,
              repo.valuesIn(t.id, start, now),
              from: start,
              to: now,
              today: now,
            )
            case final s?)
          TrackerInsight(s, TrackerStats.compare(s, complaints)),
    ];
  }

  /// The readings written in the period's entries, per kind.
  List<ReadingSummary> _readings(List<Chat> chats) {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day - (_periodDays - 1));
    return ReadingSummary.of(
      _chatRepository.readingsIn([
        for (final c in chats)
          if (!c.createdAt.isBefore(start)) c,
      ]),
    );
  }

  /// Sessions and minutes of exercise in the period, or null without any.
  ({int sessions, int minutes})? _exercise() {
    final repo = _exerciseRepository;
    if (repo == null) return null;
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day - (_periodDays - 1));
    final sessions = [
      for (final s in repo.allSessions())
        if (!s.at.isBefore(start)) s,
    ];
    if (sessions.isEmpty) return null;
    return (
      sessions: sessions.length,
      minutes: sessions.fold(0, (a, s) => a + s.minutes),
    );
  }

  Future<HealthInsights?> _health(List<Chat> chats) async {
    final repository = _healthRepository;
    if (repository == null) return null;
    final overview = await repository.overview(count: _periodDays);
    if (overview == null) return null;
    final now = DateTime.now();
    final days = overview.days;
    final start = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(Duration(days: _periodDays - 1));
    final byDay = {for (final d in days) d.day: d};
    final perDay = [
      for (var i = 0; i < _periodDays; i++)
        byDay[CheckIn.dayKey(start.add(Duration(days: i)))],
    ];
    return HealthInsights(
      connected: overview.connected,
      platformName: overview.platformName,
      perDay: perDay,
      averages: HealthBaseline.from(days),
      patterns: HealthPatterns.find(chats: chats, metrics: days),
      workouts: days.fold(0, (n, d) => n + d.workoutList.length),
    );
  }
}
