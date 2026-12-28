import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/pages/exercise/bloc/exercise_bloc.dart';
import 'package:advice_log/pages/exercise/widgets/exercise_cards.dart';
import 'package:advice_log/services/training_insights.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/empty_state.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Minutes per week, distance per week with the pains that started in it,
/// personal bests, and how sessions felt next to sleep, soreness and mood
/// beforehand.
class TrainingProgress extends StatelessWidget {
  const TrainingProgress({super.key, required this.state});

  final ExerciseReadyState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(color: scheme.onSurfaceVariant, fontSize: 12);
    final weeks = state.weeklyMinutes;
    final top = weeks.map((w) => w.$2).fold(1, (a, b) => a > b ? a : b);
    final date = DateFormat('d MMM', context.locale.toString());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(title: 'training.progress'.tr()),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('training.weeks'.tr(), style: muted),
                const SizedBox(height: AppSpacing.sm),
                SizedBox(
                  height: 90,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (final (start, minutes) in weeks)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Text('$minutes', style: muted),
                                const SizedBox(height: 2),
                                // Shrinks rather than overflow when the
                                // labels take more room (a full week).
                                Flexible(
                                  child: Container(
                                    height: 50 * minutes / top + 2,
                                    decoration: BoxDecoration(
                                      color: scheme.primary,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  date.format(start),
                                  style: muted.copyWith(fontSize: 10),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                ..._distanceChart(context, muted),
                if (state.bests.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.md),
                  Text('training.bests'.tr(), style: muted),
                  for (final b in state.bests)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: Icon(
                        Icons.emoji_events_outlined,
                        color: scheme.primary,
                      ),
                      title: Text(bestTitle(b)),
                      subtitle: Text(date.format(b.at)),
                      trailing: Text(
                        TrainingInsights.format(b, miles: state.miles),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                ],
                if (state.readiness.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text('training.readiness_scale'.tr(), style: muted),
                  for (final r in state.readiness)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('•  $r'),
                    ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Distance per week with the pains and injuries that started in each
  /// week (legs, hips and back), and what came before them: described,
  /// never explained.
  List<Widget> _distanceChart(BuildContext context, TextStyle muted) {
    final weeks = state.weeklyDistance;
    if (weeks.isEmpty) return const [];
    final scheme = Theme.of(context).colorScheme;
    final miles = state.miles;
    final top = weeks.map((w) => w.$2).fold(0.1, (a, b) => a > b ? a : b);
    final marked = state.markedWeeks;
    final date = DateFormat('d MMM', context.locale.toString());
    String short(double km) =>
        DistanceUnit.fromKm(km, miles: miles).round().toString();
    return [
      const SizedBox(height: AppSpacing.md),
      Text(
        'training.weekly_distance'.tr(namedArgs: {'unit': miles ? 'mi' : 'km'}),
        style: muted,
      ),
      const SizedBox(height: AppSpacing.sm),
      Semantics(
        label: [
          for (final (start, km, _) in weeks)
            '${date.format(start)}: ${DistanceUnit.format(km, miles: miles)}',
        ].join(', '),
        child: ExcludeSemantics(
          child: SizedBox(
            height: 116,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final (i, (start, km, _)) in weeks.indexed)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          SizedBox(
                            height: 16,
                            child: marked.contains(i)
                                ? Icon(
                                    Icons.healing,
                                    size: 14,
                                    color: scheme.error,
                                  )
                                : null,
                          ),
                          Text(short(km), style: muted),
                          const SizedBox(height: 2),
                          Container(
                            height: 50 * km / top + 2,
                            decoration: BoxDecoration(
                              color: scheme.tertiary,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            date.format(start),
                            style: muted.copyWith(fontSize: 10),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      if (state.loadComplaints.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xs),
          child: Text(
            'training.complaints_marked'.tr(
              namedArgs: {
                'list': andList([
                  for (final (label, at) in state.loadComplaints)
                    '$label (${date.format(at)})',
                ]),
              },
            ),
            style: muted,
          ),
        ),
      for (final l in state.loadLines)
        Padding(padding: const EdgeInsets.only(top: 4), child: Text('•  $l')),
      if (!state.isPlus)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('training.distance_weeks_free'.tr(), style: muted),
        ),
    ];
  }
}

/// "Fastest run pace", "Longest walk".
String bestTitle(PersonalBest b) => 'training.best_${b.kind}'.tr(
  namedArgs: {'activity': midSentence(b.activity.labelKey.tr())},
);
