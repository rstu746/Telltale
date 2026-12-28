import 'package:advice_log/services/local_format.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/services/training_insights.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/health_widgets.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// "Knee pain", "Knee pain and Back pain", "A, B and C".
String andList(List<String> items) => items.length == 1
    ? items.first
    : '${items.take(items.length - 1).join(', ')} '
          '${'exercise.and'.tr()} ${items.last}';

/// The word for how a session felt, 1 to 5. 1 is not "heavy": that word
/// belongs to how hard it was.
String feelKey(int feel) =>
    feel == 1 ? 'training.feel_sluggish' : 'training.feel_$feel';

/// A note above the plan: urgent (an alarm) or a pain to go easy on.
class ExerciseNote extends StatelessWidget {
  const ExerciseNote({
    super.key,
    required this.icon,
    required this.text,
    this.urgent = false,
    this.action,
  });

  final IconData icon;
  final String text;
  final bool urgent;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: urgent
          ? scheme.errorContainer
          : scheme.tertiaryContainer.withValues(alpha: 0.5),
      child: ListTile(
        leading: Icon(icon, color: urgent ? scheme.error : scheme.tertiary),
        title: Text(
          text,
          style: urgent ? TextStyle(color: scheme.onErrorContainer) : null,
        ),
        subtitle: action == null
            ? null
            : Align(alignment: Alignment.centerLeft, child: action),
      ),
    );
  }
}

/// This week in four numbers: kcal, minutes, sessions and steps.
class WeekCard extends StatelessWidget {
  const WeekCard({super.key, required this.week, required this.showKcal});

  final ExerciseWeek week;
  final bool showKcal;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget stat(IconData icon, Color color, String value, String label) =>
        Expanded(
          child: Column(
            children: [
              Icon(icon, color: color),
              const SizedBox(height: AppSpacing.xs),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
              ),
            ],
          ),
        );
    final kcal = week.activeKcal;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showKcal)
              stat(
                Icons.local_fire_department_outlined,
                HealthColors.energy,
                kcal == null
                    ? '–'
                    : '${week.kcalEstimated ? '≈' : ''}${LocalFormat.whole((kcal / 10).round() * 10)}',
                'exercise.kcal'.tr(),
              ),
            stat(
              Icons.timer_outlined,
              HealthColors.active,
              '${week.minutes}',
              'exercise.minutes_of'.tr(namedArgs: {'goal': '150'}),
            ),
            stat(
              Icons.check_circle_outline,
              scheme.primary,
              '${week.sessions.length}',
              'exercise.sessions'.plural(week.sessions.length),
            ),
            stat(
              Icons.directions_walk,
              HealthColors.steps,
              week.steps == null
                  ? '–'
                  : HealthFormat.steps(week.steps!, context),
              'exercise.steps'.tr(),
            ),
          ],
        ),
      ),
    );
  }
}

/// Ready-made weekly plans to start from, or one of your own.
class PlanTemplates extends StatelessWidget {
  const PlanTemplates({
    super.key,
    required this.onPick,
    required this.onCustom,
    this.gentleOnly = false,
  });

  final void Function(List<(Activity, int, int)>) onPick;
  final VoidCallback onCustom;

  /// After an alarm or with pain logged: only the gentle starts.
  final bool gentleOnly;

  /// Gentle starts: a short walk to build up from (after pain, a baby or a
  /// long break), and the WHO's 150 minutes a week by walking.
  static const List<(String, List<(Activity, int, int)>)> gentle = [
    ('exercise.template_gentle', [(Activity.walk, 3, 15)]),
    ('exercise.template_active', [(Activity.walk, 5, 30)]),
  ];

  /// Harder routines: "Start running" builds up with shorter runs;
  /// "Strength" adds the twice-weekly strength work; "Sport" is training
  /// and a match for a team sport.
  static const List<(String, List<(Activity, int, int)>)> harder = [
    (
      'exercise.template_runner',
      [(Activity.run, 3, 20), (Activity.strength, 2, 30)],
    ),
    (
      'exercise.template_strength',
      [(Activity.strength, 2, 30), (Activity.walk, 4, 30)],
    ),
    (
      'exercise.template_sport',
      [(Activity.sport, 2, 60), (Activity.run, 1, 30)],
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              (gentleOnly
                      ? 'exercise.plan_empty_gentle'
                      : 'exercise.plan_empty')
                  .tr(),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final (label, goals) in [
                  ...gentle,
                  if (!gentleOnly) ...harder,
                ])
                  ActionChip(
                    avatar: Icon(goals.first.$1.icon, size: 18),
                    label: Text(label.tr()),
                    onPressed: () => onPick(goals),
                  ),
                ActionChip(
                  avatar: Icon(
                    Icons.edit_outlined,
                    size: 18,
                    color: scheme.primary,
                  ),
                  label: Text('exercise.template_own'.tr()),
                  onPressed: onCustom,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One goal of the plan and how far this week is.
class GoalCard extends StatelessWidget {
  const GoalCard({
    super.key,
    required this.goal,
    required this.done,
    required this.onEdit,
    this.paused = false,
  });

  final PlanGoal goal;
  final int done;
  final bool paused;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final complete = !paused && done >= goal.perWeek;
    return Card(
      child: ListTile(
        onTap: onEdit,
        leading: Icon(goal.activity.icon, color: scheme.primary),
        title: Text(
          'exercise.goal_line'.tr(
            namedArgs: {
              'activity': goal.activity.labelKey.tr(),
              'times': '${goal.perWeek}',
              'minutes': goal.minutes == null ? '' : ' · ${goal.minutes} min',
            },
          ),
        ),
        subtitle: paused
            ? Text('exercise.goal_paused'.tr())
            : Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Row(
                  children: [
                    Expanded(
                      child: LinearProgressIndicator(
                        value: (done / goal.perWeek).clamp(0, 1).toDouble(),
                        minHeight: 6,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Text(
                      'exercise.done_of'.tr(
                        namedArgs: {'done': '$done', 'goal': '${goal.perWeek}'},
                      ),
                    ),
                  ],
                ),
              ),
        trailing: complete
            ? Icon(Icons.emoji_events_outlined, color: scheme.primary)
            : null,
      ),
    );
  }
}

/// The last seven days in a few lines: per activity how often and how
/// long, then the total.
class LastWeekCard extends StatelessWidget {
  const LastWeekCard({super.key, required this.sessions});

  final List<ExerciseSession> sessions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final per = <Activity, (int, int)>{};
    for (final s in sessions) {
      final (n, m) = per[s.activity] ?? (0, 0);
      per[s.activity] = (n + 1, m + s.minutes);
    }
    final rows = per.entries.toList()
      ..sort((a, b) => b.value.$2.compareTo(a.value.$2));
    final total = sessions.fold(0, (m, s) => m + s.minutes);
    String time(int minutes) =>
        minutes < 60 ? '$minutes min' : HealthFormat.duration(minutes);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: sessions.isEmpty
            ? Text('exercise.nothing_last_7'.tr())
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final e in rows)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                      child: Row(
                        children: [
                          Icon(e.key.icon, size: 20, color: scheme.primary),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(child: Text(e.key.labelKey.tr())),
                          Text(
                            '${e.value.$1}× · ${time(e.value.$2)}',
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  const Divider(),
                  Text(
                    (sessions.length == 1
                            ? 'exercise.last_7_total_one'
                            : 'exercise.last_7_total')
                        .tr(
                          namedArgs: {
                            'count': '${sessions.length}',
                            'time': time(total),
                          },
                        ),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
      ),
    );
  }
}

/// One session: what, when, how long and how it felt.
class SessionTile extends StatelessWidget {
  const SessionTile({
    super.key,
    required this.session,
    required this.showKcal,
    this.onDelete,
  });

  final ExerciseSession session;
  final bool showKcal;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final date = DateFormat('EEE d MMM', context.locale.toString());
    final miles = ExerciseRepository.miles;
    final details = [
      if (session.minutes > 0) '${session.minutes} min',
      if (session.distanceKm != null)
        DistanceUnit.format(session.distanceKm!, miles: miles),
      if (session.distanceKm != null &&
          session.distanceKm! >= 1 &&
          session.minutes > 0)
        TrainingInsights.format(
          PersonalBest(
            'pace',
            session.activity,
            session.paceMinPerKm!,
            session.at,
          ),
          miles: miles,
        ),
      if (session.weightKg != null)
        '${LocalFormat.decimal(session.weightKg!, digits: session.weightKg! % 1 == 0 ? 0 : 1)} kg'
            '${session.reps == null ? '' : ' × ${session.reps}'}',
      if (session.feel != null) feelKey(session.feel!).tr(),
      if (showKcal && session.kcal != null)
        '≈${HealthFormat.kcal(session.kcal!)}',
      if (!session.fromHealth && !session.fromJournal)
        session.effort.labelKey.tr(),
      if (session.fromHealth) 'exercise.from_health'.tr(),
      if (session.fromJournal) 'exercise.from_journal_label'.tr(),
    ].join(' · ');
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: scheme.primaryContainer,
        child: Icon(session.activity.icon, color: scheme.onPrimaryContainer),
      ),
      title: Text(
        '${session.activity.labelKey.tr()} · ${date.format(session.at)}',
      ),
      subtitle: Text(
        session.note.isEmpty ? details : '$details\n${session.note}',
      ),
      isThreeLine: session.note.isNotEmpty,
      trailing: onDelete == null
          ? null
          : IconButton(
              tooltip: 'exercise.delete'.tr(),
              icon: const Icon(Icons.delete_outline),
              onPressed: onDelete,
            ),
    );
  }
}
