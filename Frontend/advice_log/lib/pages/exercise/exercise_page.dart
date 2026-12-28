import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/models/programme.dart';
import 'package:advice_log/pages/exercise/bloc/exercise_bloc.dart';
import 'package:advice_log/pages/exercise/widgets/exercise_cards.dart';
import 'package:advice_log/pages/exercise/widgets/goal_sheet.dart';
import 'package:advice_log/pages/exercise/programme_session_page.dart';
import 'package:advice_log/pages/exercise/widgets/log_sheet.dart';
import 'package:advice_log/pages/exercise/widgets/programme_cards.dart';
import 'package:advice_log/pages/exercise/widgets/training_progress.dart';
import 'package:advice_log/pages/plus/plus_page.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/repositories/programme_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/programmes.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:advice_log/services/training_insights.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/empty_state.dart';
import 'package:advice_log/widgets/health_widgets.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// What you did this week, your weekly goals, a programme to follow and
/// the sessions behind them.
/// Workouts from Apple Health / Health Connect count automatically; anything
/// else can be logged here, or picked up from the journal with one tap.
///
/// What it shows comes from [ExerciseBloc]; a change here (a session
/// logged, a goal) saves through [ExerciseRepository] and loads again.
class ExercisePage extends StatelessWidget {
  const ExercisePage({super.key});

  ExerciseRepository get _repo => getIt<ExerciseRepository>();
  ProgrammeRepository get _programmes => getIt<ProgrammeRepository>();

  void _reload(BuildContext context) {
    if (!context.mounted) return;
    context.read<ExerciseBloc>().add(
      LoadExerciseEvent(languageCode: context.locale.languageCode),
    );
  }

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ExerciseBloc, ExerciseState>(
        builder: (context, state) => state is ExerciseReadyState
            ? _page(context, state)
            : Scaffold(
                appBar: AppBar(title: Text('exercise.title'.tr())),
                body: const Center(child: CircularProgressIndicator()),
              ),
      );

  Widget _page(BuildContext context, ExerciseReadyState s) {
    final week = s.week;
    final plan = s.plan;
    final showKcal = s.showKcal;
    final miles = s.miles;
    final alarm = s.alarm;
    final fresh = s.freshInjury;
    final pains = s.pains;
    final lastWeek = s.lastWeekKm;
    final muted = TextStyle(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      fontSize: 12,
    );
    final date = DateFormat('EEE d MMM', context.locale.toString());
    return Scaffold(
      appBar: AppBar(
        title: Text('exercise.title'.tr()),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'exercise.options'.tr(),
            onSelected: (value) async {
              if (value == 'miles') {
                await ExerciseRepository.setMiles(!miles);
              } else {
                await ExerciseRepository.setShowCalories(!showKcal);
              }
              if (context.mounted) _reload(context);
            },
            itemBuilder: (_) => [
              CheckedPopupMenuItem(
                value: 'kcal',
                checked: showKcal,
                child: Text('exercise.show_kcal'.tr()),
              ),
              CheckedPopupMenuItem(
                value: 'miles',
                checked: miles,
                child: Text('exercise.use_miles'.tr()),
              ),
            ],
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          // Fetch the latest workouts and calories from the health app.
          final health = getIt<HealthRepository>();
          if (health.isConnected) await health.sync(force: true);
          if (context.mounted) _reload(context);
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            0,
            AppSpacing.md,
            AppSpacing.xl,
          ),
          children: [
            SectionHeader(title: 'exercise.this_week'.tr()),
            WeekCard(week: week, showKcal: showKcal),
            if (week.workMinutes > 0)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  'exercise.week_work'.tr(
                    namedArgs: {
                      'time': HealthFormat.duration(week.workMinutes),
                    },
                  ),
                  style: muted.copyWith(fontSize: 13),
                ),
              ),
            if (week.distanceKm > 0)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  [
                    'exercise.week_distance'.tr(
                      namedArgs: {
                        'distance': DistanceUnit.format(
                          week.distanceKm,
                          miles: miles,
                        ),
                        'longest': DistanceUnit.format(
                          week.longestKm,
                          miles: miles,
                        ),
                      },
                    ),
                    if (lastWeek > 0)
                      'exercise.vs_last_week'.tr(
                        namedArgs: {
                          'change':
                              '${week.distanceKm >= lastWeek ? '+' : '−'}'
                              '${((week.distanceKm / lastWeek - 1).abs() * 100).round()}',
                        },
                      ),
                  ].join(' · '),
                  style: muted.copyWith(fontSize: 13),
                ),
              ),
            if (showKcal && week.activeKcal != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  [
                    week.kcalEstimated
                        ? 'exercise.kcal_estimated'.tr()
                        : 'exercise.kcal_from'.tr(
                            namedArgs: {'platform': s.platformName},
                          ),
                    if (week.kcalEstimated && !s.weightKnown)
                      'exercise.weight_unknown'.tr(
                        namedArgs: {
                          'kg': '${ExerciseRepository.defaultWeightKg.round()}',
                        },
                      ),
                  ].join(' '),
                  style: muted,
                ),
              ),
            if (!s.healthConnected)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Text(
                  'exercise.health_hint'.tr(
                    namedArgs: {'platform': s.platformName},
                  ),
                  style: muted.copyWith(fontSize: 13),
                ),
              ),
            const SizedBox(height: AppSpacing.sm),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => _logSession(context, s),
                icon: const Icon(Icons.add),
                label: Text('exercise.log'.tr()),
              ),
            ),
            if (s.routines.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Text('exercise.again'.tr(), style: muted),
              const SizedBox(height: AppSpacing.xs),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                children: [
                  for (final (activity, minutes) in s.routines)
                    ActionChip(
                      avatar: Icon(activity.icon, size: 18),
                      label: Text(
                        'exercise.again_item'.tr(
                          namedArgs: {
                            'activity': activity.labelKey.tr(),
                            'minutes': '$minutes',
                          },
                        ),
                      ),
                      onPressed: () => _logAgain(context, activity, minutes),
                    ),
                ],
              ),
            ],
            if (s.fromJournal.isNotEmpty) ...[
              SectionHeader(title: 'exercise.from_journal'.tr()),
              Text('exercise.from_journal_hint'.tr(), style: muted),
              for (final j in s.fromJournal)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(j.activity.icon),
                  title: Text(
                    '${j.activity.labelKey.tr()} · ${date.format(j.at)}',
                  ),
                  subtitle: Text(
                    [
                      if (j.distanceKm != null)
                        DistanceUnit.format(j.distanceKm!, miles: miles),
                      j.minutes == 0
                          ? 'exercise.minutes_unknown'.tr()
                          : '${j.minutes} min',
                    ].join(' · '),
                  ),
                  trailing: TextButton(
                    onPressed: () => _addFromJournal(context, s, j),
                    child: Text('exercise.add'.tr()),
                  ),
                  onTap: () => _addFromJournal(context, s, j),
                ),
            ],
            SectionHeader(
              title: 'exercise.plan'.tr(),
              action: plan.isEmpty
                  ? null
                  : TextButton.icon(
                      onPressed: () => _editGoal(context),
                      icon: const Icon(Icons.add, size: 18),
                      label: Text('exercise.add_goal'.tr()),
                    ),
            ),
            if (alarm != null)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: ExerciseNote(
                  icon: Icons.medical_services_outlined,
                  urgent: true,
                  text: 'exercise.alarm_note'.tr(
                    namedArgs: {
                      'date': andList([
                        for (final (at, what) in s.alarms)
                          what.isEmpty
                              ? date.format(at)
                              : '${date.format(at)} ($what)',
                      ]),
                    },
                  ),
                  action: TextButton(
                    onPressed: () async {
                      await ExerciseRepository.setAlarmChecked(alarm);
                      if (context.mounted) _reload(context);
                    },
                    child: Text('exercise.alarm_checked'.tr()),
                  ),
                ),
              )
            // A pain or injury: noted, and training with it is for the GP
            // or a physio to say, not the app.
            else if (fresh != null || pains.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: ExerciseNote(
                  icon: Icons.healing_outlined,
                  text: 'exercise.pain_note'.tr(
                    namedArgs: {
                      'pain': andList([
                        for (final p in {?fresh, ...pains})
                          TextUtils.inSentence(p),
                      ]),
                    },
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Text('exercise.caution'.tr(), style: muted),
            ),
            if (plan.isEmpty)
              PlanTemplates(
                // After an alarm or with pain, only the gentle starts.
                gentleOnly: alarm != null || pains.isNotEmpty,
                onPick: (goals) => _applyTemplate(context, goals),
                onCustom: () => _editGoal(context),
              )
            else
              for (final g in plan)
                GoalCard(
                  goal: g,
                  done: week.progress[g.id] ?? 0,
                  // Have it checked, or rest a fresh sprain, before the
                  // plan counts again.
                  paused: alarm != null || fresh != null,
                  onEdit: () => _editGoal(context, goal: g),
                ),
            ..._programmeSection(context, s),
            if (s.all.isNotEmpty) TrainingProgress(state: s),
            // Not a long list: today and yesterday in full, then the week
            // before as a summary; everything else behind "All sessions".
            if (s.recent.isEmpty) ...[
              SectionHeader(title: 'exercise.recent'.tr()),
              EmptyState(
                icon: Icons.directions_run,
                title: 'exercise.empty_title'.tr(),
                subtitle: 'exercise.empty_body'.tr(),
              ),
            ] else ...[
              if (s.today.isNotEmpty) ...[
                SectionHeader(title: 'exercise.today'.tr()),
                for (final t in s.today) _tile(context, t, showKcal),
              ],
              SectionHeader(title: 'exercise.yesterday'.tr()),
              if (s.yesterday.isNotEmpty)
                for (final y in s.yesterday) _tile(context, y, showKcal)
              else
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Text('exercise.nothing_yesterday'.tr(), style: muted),
                ),
              // The same week as "This week" at the top, so the numbers agree.
              SectionHeader(title: 'exercise.week_by_activity'.tr()),
              LastWeekCard(sessions: week.sessions),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  icon: const Icon(Icons.list),
                  label: Text(
                    'exercise.all_sessions'.tr(
                      namedArgs: {'count': '${s.recent.length}'},
                    ),
                  ),
                  onPressed: () => _showAll(context, showKcal),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            Text('exercise.private'.tr(), style: muted),
          ],
        ),
      ),
    );
  }

  /// Programmes: today's session of the one being followed, or the three
  /// to choose from (Plus; the first session is a free preview).
  List<Widget> _programmeSection(BuildContext context, ExerciseReadyState s) {
    final programme = s.programme;
    final progress = s.programmeProgress;
    final following =
        s.programmesUnlocked && programme != null && progress != null;
    // No upsell under a safety note.
    if (!s.programmesUnlocked && s.alarm != null) return const [];
    return [
      SectionHeader(title: 'programmes.title'.tr()),
      if (following)
        ProgrammeTodayCard(
          programme: programme,
          progress: progress,
          status: s.statusOf(programme),
          pain: s.legPainLabel,
          freshInjury: s.freshInjury,
          alarm: s.alarm != null,
          restUntil: Programmes.restUntil(
            programme,
            progress,
            now: clock.now(),
          ),
          onOpen: () => _openSession(context, s, programme, progress),
          onRepeatWeek: () => _saveProgress(
            context,
            Programmes.repeatWeek(programme, progress),
          ),
          onBackWeek: () =>
              _saveProgress(context, Programmes.backWeek(programme, progress)),
          onStop: () async {
            await _programmes.stop();
            if (context.mounted) _reload(context);
          },
        )
      else
        ProgrammeList(
          locked: !s.programmesUnlocked,
          onOpen: (p) => _previewProgramme(context, s, p),
        ),
    ];
  }

  Future<void> _saveProgress(
    BuildContext context,
    ProgrammeProgress progress,
  ) async {
    await _programmes.save(progress);
    if (context.mounted) _reload(context);
  }

  /// What a programme is and its first session; starting it needs Plus.
  Future<void> _previewProgramme(
    BuildContext context,
    ExerciseReadyState s,
    Programme programme,
  ) async {
    final locked = !s.programmesUnlocked;
    final start = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ProgrammePreview(programme: programme, locked: locked),
    );
    if (start != true || !context.mounted) return;
    if (locked) {
      if (!await showPlus(context, reason: 'programmes.reason')) return;
    }
    await _programmes.start(programme);
    if (context.mounted) _reload(context);
  }

  /// Today's session in full screen; Done logs it, with undo.
  Future<void> _openSession(
    BuildContext context,
    ExerciseReadyState s,
    Programme programme,
    ProgrammeProgress progress,
  ) async {
    final result = await Navigator.of(context)
        .push<(ExerciseSession, ProgrammeProgress)?>(
          MaterialPageRoute(
            fullscreenDialog: true,
            builder: (_) => ProgrammeSessionPage(
              repo: _programmes,
              programme: programme,
              progress: progress,
            ),
          ),
        );
    if (result == null || !context.mounted) return;
    final (logged, before) = result;
    _reload(context);
    _undoBar(context, loggedText(logged), () async {
      await _programmes.undo(logged, before);
      if (context.mounted) _reload(context);
    });
  }

  Widget _tile(BuildContext context, ExerciseSession s, bool showKcal) =>
      SessionTile(
        session: s,
        showKcal: showKcal,
        onDelete: s.fromHealth
            ? null
            : () async {
                await _repo.deleteSession(s.id);
                if (!context.mounted) return;
                _reload(context);
                _undoBar(context, 'exercise.deleted'.tr(), () async {
                  await _repo.restore(s);
                  if (context.mounted) _reload(context);
                });
              },
      );

  /// Every session of the last 30 days, for looking back or deleting one.
  Future<void> _showAll(BuildContext context, bool showKcal) {
    final bloc = context.read<ExerciseBloc>();
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => BlocBuilder<ExerciseBloc, ExerciseState>(
        bloc: bloc,
        builder: (sheet, state) {
          final recent = state is ExerciseReadyState
              ? state.recent
              : const <ExerciseSession>[];
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.8,
            maxChildSize: 0.95,
            builder: (_, controller) => ListView(
              controller: controller,
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              children: [
                SectionHeader(title: 'exercise.recent'.tr()),
                for (final s in recent)
                  SessionTile(
                    session: s,
                    showKcal: showKcal,
                    onDelete: s.fromHealth
                        ? null
                        : () async {
                            await _repo.deleteSession(s.id);
                            bloc.add(LoadExerciseEvent());
                          },
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _undoBar(BuildContext context, String text, VoidCallback undo) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          action: SnackBarAction(label: 'exercise.undo'.tr(), onPressed: undo),
        ),
      );
  }

  /// Logs a usual session ("Walk · 30 min") as done now.
  Future<void> _logAgain(
    BuildContext context,
    Activity activity,
    int minutes,
  ) async {
    final saved = await _repo.log(activity: activity, minutes: minutes);
    if (!context.mounted) return;
    _reload(context);
    _undoBar(context, 'exercise.added'.tr(), () async {
      await _repo.deleteSession(saved.id);
      if (context.mounted) _reload(context);
    });
  }

  Future<void> _addFromJournal(
    BuildContext context,
    ExerciseReadyState state,
    ExerciseSession s,
  ) async {
    if (s.minutes == 0) {
      // How long is unknown: ask, with the activity and day filled in.
      await _logSession(
        context,
        state,
        activity: s.activity,
        day: s.at,
        distanceKm: s.distanceKm,
      );
      return;
    }
    final saved = await _repo.log(
      activity: s.activity,
      minutes: s.minutes,
      at: s.at,
      distanceKm: s.distanceKm,
    );
    if (!context.mounted) return;
    _reload(context);
    _undoBar(context, 'exercise.added'.tr(), () async {
      await _repo.deleteSession(saved.id);
      if (context.mounted) _reload(context);
    });
  }

  /// Starts a plan from a template: a common, safe weekly routine.
  Future<void> _applyTemplate(
    BuildContext context,
    List<(Activity, int, int)> goals,
  ) async {
    for (final (activity, perWeek, minutes) in goals) {
      await _repo.saveGoal(
        activity: activity,
        perWeek: perWeek,
        minutes: minutes,
      );
    }
    if (context.mounted) _reload(context);
  }

  Future<void> _logSession(
    BuildContext context,
    ExerciseReadyState state, {
    Activity? activity,
    DateTime? day,
    double? distanceKm,
  }) async {
    final bests = await showModalBottomSheet<List<PersonalBest>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => LogSheet(
        repo: _repo,
        platformName: state.platformName,
        activity: activity,
        day: day,
        distanceKm: distanceKm,
      ),
    );
    if (bests == null || !context.mounted) return;
    _reload(context);
    if (bests.isNotEmpty) {
      final b = bests.first;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'training.new_best'.tr(
              namedArgs: {
                'what': bestTitle(b),
                'value': TrainingInsights.format(
                  b,
                  miles: ExerciseRepository.miles,
                ),
              },
            ),
          ),
        ),
      );
    }
  }

  Future<void> _editGoal(BuildContext context, {PlanGoal? goal}) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => GoalSheet(repo: _repo, goal: goal),
    );
    if (changed == true && context.mounted) _reload(context);
  }
}
