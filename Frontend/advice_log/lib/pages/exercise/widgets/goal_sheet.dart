import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/pages/exercise/widgets/log_sheet.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Adds or changes a goal of the plan; pops with true when it changed.
class GoalSheet extends StatefulWidget {
  const GoalSheet({super.key, required this.repo, this.goal});

  final ExerciseRepository repo;
  final PlanGoal? goal;

  @override
  State<GoalSheet> createState() => _GoalSheetState();
}

class _GoalSheetState extends State<GoalSheet> {
  late Activity _activity = widget.goal?.activity ?? Activity.run;
  late int _perWeek = widget.goal?.perWeek ?? 3;
  late int _minutes = widget.goal?.minutes ?? 30;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        MediaQuery.of(context).padding.bottom + AppSpacing.md,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              (widget.goal == null ? 'exercise.add_goal' : 'exercise.edit_goal')
                  .tr(),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: AppSpacing.md),
            ActivityPicker(
              selected: _activity,
              onSelected: (a) => setState(() => _activity = a),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'exercise.per_week'.plural(
                _perWeek,
                namedArgs: {'times': '$_perWeek'},
              ),
            ),
            Slider(
              value: _perWeek.toDouble(),
              min: 1,
              max: 7,
              divisions: 6,
              label: '$_perWeek',
              onChanged: (v) => setState(() => _perWeek = v.round()),
            ),
            Text(
              'exercise.minutes_value'.plural(
                _minutes,
                namedArgs: {'minutes': '$_minutes'},
              ),
            ),
            Slider(
              value: _minutes.toDouble(),
              min: 10,
              max: 120,
              divisions: 22,
              label: '$_minutes min',
              onChanged: (v) => setState(() => _minutes = v.round()),
            ),
            Text(
              'exercise.counts_rule'.tr(
                namedArgs: {'minutes': '${(_minutes * 2 / 3).ceil()}'},
              ),
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                if (widget.goal != null)
                  TextButton(
                    onPressed: () async {
                      await widget.repo.deleteGoal(widget.goal!.id);
                      if (context.mounted) Navigator.pop(context, true);
                    },
                    child: Text('exercise.delete'.tr()),
                  ),
                const Spacer(),
                FilledButton(
                  onPressed: () async {
                    await widget.repo.saveGoal(
                      id: widget.goal?.id,
                      activity: _activity,
                      perWeek: _perWeek,
                      minutes: _minutes,
                    );
                    if (context.mounted) Navigator.pop(context, true);
                  },
                  child: Text('exercise.save'.tr()),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
