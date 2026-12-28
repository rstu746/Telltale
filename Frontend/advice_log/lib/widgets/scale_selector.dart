import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

enum ScaleKind { mood, energy }

/// Row of five tappable icons for mood or energy (1..5).
class ScaleSelector extends StatelessWidget {
  const ScaleSelector({
    super.key,
    required this.kind,
    required this.value,
    required this.onChanged,
  });

  final ScaleKind kind;
  final int? value;
  final ValueChanged<int> onChanged;

  static const _moodIcons = [
    Icons.sentiment_very_dissatisfied,
    Icons.sentiment_dissatisfied,
    Icons.sentiment_neutral,
    Icons.sentiment_satisfied,
    Icons.sentiment_very_satisfied,
  ];

  static const _energyIcons = [
    Icons.battery_0_bar,
    Icons.battery_2_bar,
    Icons.battery_4_bar,
    Icons.battery_5_bar,
    Icons.battery_full,
  ];

  static IconData iconFor(ScaleKind kind, int value) => (kind == ScaleKind.mood
      ? _moodIcons
      : _energyIcons)[(value - 1).clamp(0, 4)];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: List.generate(5, (i) {
        final level = i + 1;
        final selected = value == level;
        final color = MainColors.forScale(level);
        return Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: Semantics(
              button: true,
              selected: selected,
              label: 'home.scale_value'.tr(
                namedArgs: {
                  'name':
                      (kind == ScaleKind.mood
                              ? 'home.checkin_mood'
                              : 'home.checkin_energy')
                          .tr(),
                  'level': '$level',
                },
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadius.sm),
                onTap: () => onChanged(level),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  height: 48,
                  decoration: BoxDecoration(
                    color: selected
                        ? color.withValues(alpha: 0.2)
                        : scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    border: Border.all(
                      color: selected ? color : Colors.transparent,
                      width: 1.5,
                    ),
                  ),
                  child: Icon(
                    iconFor(kind, level),
                    color: selected ? color : scheme.onSurfaceVariant,
                    size: 26,
                  ),
                ),
              ),
            ),
          ),
        );
      }),
    );
  }
}
