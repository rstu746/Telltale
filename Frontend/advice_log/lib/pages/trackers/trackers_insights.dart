import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/pages/insights/bloc/insights_bloc.dart';
import 'package:advice_log/pages/insights/widgets/charts.dart';
import 'package:advice_log/pages/trackers/tracker_page.dart';
import 'package:advice_log/pages/trackers/tracker_widgets.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Insights: a chart per own tracker over the period, what it shows in a
/// line, and the complaints on days with and without it (counts only).
class TrackersInsights extends StatelessWidget {
  const TrackersInsights({
    super.key,
    required this.trackers,
    required this.onChanged,
  });

  final List<TrackerInsight> trackers;

  /// A tracker was made, changed or deleted: load Insights again.
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (trackers.isEmpty) {
      return Card(
        margin: const EdgeInsets.only(top: AppSpacing.md - 4),
        child: ListTile(
          leading: Icon(Icons.checklist, color: scheme.primary),
          title: Text('trackers.insights_title'.tr()),
          subtitle: Text('trackers.invite_body'.tr()),
          trailing: const Icon(Icons.add),
          onTap: () async {
            if (await addTracker(context) != null) onChanged();
          },
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final t in trackers)
          _TrackerCard(insight: t, onChanged: onChanged),
      ],
    );
  }
}

class _TrackerCard extends StatelessWidget {
  const _TrackerCard({required this.insight, required this.onChanged});

  final TrackerInsight insight;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = insight.summary;
    final t = s.tracker;
    String translate(String k, {Map<String, String>? args}) =>
        k.tr(namedArgs: args);
    final values = [
      for (final v in s.perDay)
        switch (t.kind) {
          // Days with a yes or a count; the rest stay empty.
          TrackerKind.yesNo ||
          TrackerKind.count => v != null && v > 0 ? v : null,
          _ => v,
        },
    ];
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md - 4),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(AppRadius.sm),
                onTap: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => TrackerPage(trackerId: t.id),
                    ),
                  );
                  onChanged();
                },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(
                    children: [
                      Icon(t.iconData, color: scheme.primary),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          t.name,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const Icon(Icons.chevron_right),
                    ],
                  ),
                ),
              ),
              Text(
                s.describe(translate, locale: context.locale.toString()),
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              if (!s.isEmpty) ...[
                const SizedBox(height: AppSpacing.md - 4),
                MetricBars(
                  values: values,
                  end: Days.add(s.start, s.spanDays - 1),
                  color: scheme.primary,
                  format: (v) => trackerValueText(context, t, v),
                  average:
                      t.kind == TrackerKind.score ||
                          t.kind == TrackerKind.number
                      ? s.average
                      : null,
                ),
              ],
              if (insight.comparisons.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.md),
                for (final c in insight.comparisons)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(c.describe(translate, t.name)),
                  ),
                const SizedBox(height: 4),
                Text(
                  'trackers.compare_note'.tr(),
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
