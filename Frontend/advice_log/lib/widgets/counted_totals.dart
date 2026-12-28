import 'package:advice_log/services/symptom_log.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// One complaint as counted in a period: on how many days, in how many
/// entries.
typedef CountedTotal = ({String name, int days, int entries});

/// The complaints in [log], most often first, with their days.
List<CountedTotal> countedTotals(SymptomLog log) => [
  for (final c in log.complaints)
    (
      name: c.label,
      days: {
        for (final m in log.mentions)
          if (m.keys.contains(c.key)) DateTime(m.at.year, m.at.month, m.at.day),
      }.length,
      entries: c.count,
    ),
];

/// What was counted: "Logged on 9 of 30 days", then each complaint with
/// its number of days. Only counts, never a cause.
class CountedTotalsCard extends StatelessWidget {
  const CountedTotalsCard({
    super.key,
    required this.title,
    required this.totals,
    this.coverage,
    this.limit = 5,
    this.onSeeAll,
    this.margin = EdgeInsets.zero,
  });

  final String title;
  final List<CountedTotal> totals;

  /// "Logged on X of Y days", when shown here.
  final String? coverage;
  final int limit;
  final VoidCallback? onSeeAll;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(color: scheme.onSurfaceVariant);
    return Card(
      margin: margin,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
            if (coverage case final text?) ...[
              const SizedBox(height: 2),
              Text(text, style: muted),
            ],
            const SizedBox(height: AppSpacing.sm),
            if (totals.isEmpty)
              Text('shell.month_empty'.tr(), style: muted)
            else
              for (final c in totals.take(limit))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: Text(c.name)),
                      const SizedBox(width: AppSpacing.sm),
                      Text(
                        'shell.month_days'.plural(c.days),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
            if (onSeeAll != null && totals.isNotEmpty)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  onPressed: onSeeAll,
                  child: Text('shell.see_all_symptoms'.tr()),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
