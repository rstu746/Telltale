import 'package:advice_log/services/local_format.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/pages/exercise/widgets/exercise_cards.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/services/training_insights.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Activity chips shared by the log and goal sheets.
class ActivityPicker extends StatelessWidget {
  const ActivityPicker({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final Activity selected;
  final ValueChanged<Activity> onSelected;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: AppSpacing.sm,
    runSpacing: AppSpacing.sm,
    children: [
      for (final a in Activity.values)
        ChoiceChip(
          avatar: Icon(a.icon, size: 18),
          label: Text(a.labelKey.tr()),
          selected: a == selected,
          onSelected: (_) => onSelected(a),
        ),
    ],
  );
}

/// Logs a session; pops with the personal bests it set.
class LogSheet extends StatefulWidget {
  const LogSheet({
    super.key,
    required this.repo,
    required this.platformName,
    this.activity,
    this.day,
    this.distanceKm,
  });

  final ExerciseRepository repo;

  /// Where sleep comes from ("Apple Health", "Health Connect").
  final String platformName;

  /// Filled in from a journal entry.
  final Activity? activity;
  final DateTime? day;
  final double? distanceKm;

  @override
  State<LogSheet> createState() => _LogSheetState();
}

class _LogSheetState extends State<LogSheet> {
  late Activity _activity = widget.activity ?? Activity.walk;
  Effort _effort = Effort.moderate;
  int _minutes = 30;
  late DateTime _day = widget.day == null
      ? _today
      : DateTime(widget.day!.year, widget.day!.month, widget.day!.day);
  final _note = TextEditingController();
  final bool _miles = ExerciseRepository.miles;
  late final _distance = TextEditingController(
    text: widget.distanceKm == null
        ? ''
        : LocalFormat.decimal(
            DistanceUnit.fromKm(widget.distanceKm!, miles: _miles),
          ),
  );
  final _weight = TextEditingController();
  final _reps = TextEditingController();
  int? _feel;
  int? _soreness;

  static double? _number(String s) =>
      double.tryParse(s.trim().replaceAll(',', '.'));

  static DateTime get _today {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  @override
  void dispose() {
    _note.dispose();
    _distance.dispose();
    _weight.dispose();
    _reps.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      fontSize: 13,
    );
    final kcal = ExerciseRepository.estimateKcal(
      _activity,
      _minutes,
      _effort,
      widget.repo.weightKg,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        MediaQuery.of(context).viewInsets.bottom +
            MediaQuery.of(context).padding.bottom +
            AppSpacing.md,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'exercise.log_title'.tr(),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: AppSpacing.md),
            ActivityPicker(
              selected: _activity,
              onSelected: (a) => setState(() => _activity = a),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'exercise.minutes_value'.plural(
                _minutes,
                namedArgs: {'minutes': '$_minutes'},
              ),
            ),
            Slider(
              value: _minutes.toDouble(),
              min: 5,
              max: 180,
              divisions: 35,
              label: '$_minutes min',
              onChanged: (v) => setState(() => _minutes = v.round()),
            ),
            Text('exercise.how_hard'.tr()),
            const SizedBox(height: AppSpacing.xs),
            SegmentedButton<Effort>(
              showSelectedIcon: false,
              segments: [
                for (final e in Effort.values)
                  ButtonSegment(value: e, label: Text(e.labelKey.tr())),
              ],
              selected: {_effort},
              onSelectionChanged: (s) => setState(() => _effort = s.first),
            ),
            const SizedBox(height: AppSpacing.md),
            Text('exercise.when'.tr()),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final (label, daysAgo) in [
                  ('exercise.today', 0),
                  ('exercise.yesterday', 1),
                ])
                  ChoiceChip(
                    label: Text(label.tr()),
                    selected:
                        _day ==
                        DateTime(
                          _today.year,
                          _today.month,
                          _today.day - daysAgo,
                        ),
                    onSelected: (_) => setState(
                      () => _day = DateTime(
                        _today.year,
                        _today.month,
                        _today.day - daysAgo,
                      ),
                    ),
                  ),
                ChoiceChip(
                  avatar: const Icon(Icons.calendar_month_outlined, size: 18),
                  label: Text(
                    _day.isBefore(
                          DateTime(_today.year, _today.month, _today.day - 1),
                        )
                        ? DateFormat(
                            'EEE d MMM',
                            context.locale.toString(),
                          ).format(_day)
                        : 'exercise.other_day'.tr(),
                  ),
                  selected: _day.isBefore(
                    DateTime(_today.year, _today.month, _today.day - 1),
                  ),
                  onSelected: (_) async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: _day,
                      firstDate: _today.subtract(const Duration(days: 365)),
                      lastDate: _today,
                    );
                    if (picked != null) setState(() => _day = picked);
                  },
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            // Performance: how far, or how heavy.
            if (_activity.hasDistance)
              TextField(
                controller: _distance,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  // The unit in the label: a suffix only shows once typing.
                  labelText:
                      '${'training.distance'.tr()} (${_miles ? 'mi' : 'km'})',
                  suffixText: _miles ? 'mi' : 'km',
                ),
              )
            else if (_activity == Activity.strength)
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _weight,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: 'training.weight'.tr(),
                        suffixText: 'kg',
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: TextField(
                      controller: _reps,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: 'training.reps'.tr(),
                      ),
                    ),
                  ),
                ],
              ),
            const SizedBox(height: AppSpacing.md),
            Text('training.feel'.tr()),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: 6,
              children: [
                for (var f = 1; f <= 5; f++)
                  ChoiceChip(
                    label: Text(feelKey(f).tr()),
                    selected: _feel == f,
                    onSelected: (on) => setState(() => _feel = on ? f : null),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Text('training.soreness_question'.tr()),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: 6,
              children: [
                for (var s = 0; s <= 2; s++)
                  ChoiceChip(
                    label: Text('training.soreness_$s'.tr()),
                    selected: _soreness == s,
                    onSelected: (on) =>
                        setState(() => _soreness = on ? s : null),
                  ),
              ],
            ),
            Text(
              'training.readiness_hint_platform'.tr(
                namedArgs: {'platform': widget.platformName},
              ),
              style: muted,
            ),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: _note,
              decoration: InputDecoration(
                labelText: 'exercise.note'.tr(),
                hintText: 'exercise.note_hint'.tr(),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            if (ExerciseRepository.showCalories)
              Text(
                'exercise.kcal_estimate'.tr(
                  namedArgs: {'kcal': LocalFormat.whole(kcal)},
                ),
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 13,
                ),
              ),
            const SizedBox(height: AppSpacing.md),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () async {
                  final now = DateTime.now();
                  final earlier = widget.repo.allSessions();
                  final session = await widget.repo.log(
                    activity: _activity,
                    minutes: _minutes,
                    effort: _effort,
                    note: _note.text,
                    // Today: now; another day: midday.
                    at: _day == _today
                        ? now
                        : _day.add(const Duration(hours: 12)),
                    distanceKm:
                        _activity.hasDistance && _number(_distance.text) != null
                        ? DistanceUnit.toKm(
                            _number(_distance.text)!,
                            miles: _miles,
                          )
                        : null,
                    liftKg: _activity == Activity.strength
                        ? _number(_weight.text)
                        : null,
                    reps: _activity == Activity.strength
                        ? int.tryParse(_reps.text.trim())
                        : null,
                    feel: _feel,
                    soreness: _soreness,
                  );
                  if (context.mounted) {
                    Navigator.pop(
                      context,
                      TrainingInsights.newBests(session, earlier),
                    );
                  }
                },
                child: Text('exercise.save'.tr()),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
