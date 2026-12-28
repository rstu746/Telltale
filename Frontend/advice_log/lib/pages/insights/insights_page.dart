import 'package:advice_log/services/access.dart';
import 'package:advice_log/services/levels.dart';
import 'package:advice_log/services/local_format.dart';
import 'package:advice_log/widgets/help_line.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/pages/insights/widgets/charts.dart';
import 'package:advice_log/pages/insights/widgets/readings_card.dart';
import 'package:advice_log/pages/plus/plus_page.dart';
import 'package:advice_log/pages/symptoms/symptoms_page.dart';
import 'package:advice_log/pages/trackers/trackers_insights.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/services/insights_calculator.dart';
import 'package:advice_log/services/translator.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/empty_state.dart';
import 'package:advice_log/widgets/counted_totals.dart';
import 'package:advice_log/widgets/patterns_over_time.dart';
import 'package:advice_log/services/patterns/pattern_finder.dart';
import 'package:advice_log/widgets/health_widgets.dart';
import 'package:advice_log/services/health/health_patterns.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/what_helps.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'bloc/insights_bloc.dart';

/// The Patterns tab: how much was logged, the counts, readings, and what
/// the pattern finder found over the months (with the user's hunches).
class InsightsPage extends StatelessWidget {
  const InsightsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('noticed.trends'.tr())),
      body: BlocBuilder<InsightsBloc, InsightsState>(
        builder: (context, state) => switch (state) {
          InsightsLoadedState() => _buildContent(
            context,
            state.data,
            state.health,
            state.helps,
            state.helpSources,
            state.summary,
            state.exercise,
            state.counts,
            state.finder,
            state.readings,
            state.glucoseCondition,
            state.trackers,
          ),
          _ => const Center(child: CircularProgressIndicator()),
        },
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    InsightsData data,
    HealthInsights? health,
    List<HelpLine> helps,
    bool helpSources,
    List<String> summary,
    ({int sessions, int minutes})? exercise,
    List<CountedTotal> counts,
    PatternRun? finder,
    List<ReadingSummary> readings,
    String? glucoseCondition,
    List<TrackerInsight>? trackers,
  ) {
    // The user's own trackers: a chart each, or a way to make one.
    final ownTrackers = trackers == null
        ? null
        : TrackersInsights(
            trackers: trackers,
            onChanged: () =>
                context.read<InsightsBloc>().add(LoadInsightsEvent()),
          );
    final scheme = Theme.of(context).colorScheme;
    final brightness = Theme.of(context).brightness;
    final shown = health;
    final whatHelps = Access.has;

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        AppSpacing.xl,
      ),
      children: [
        // The same period chips as All symptoms and the report.
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            for (final days in const [7, 30, 90])
              ChoiceChip(
                label: Text('insights.days'.tr(namedArgs: {'days': '$days'})),
                selected: data.periodDays == days,
                onSelected: (_) => context.read<InsightsBloc>().add(
                  LoadInsightsEvent(periodDays: days),
                ),
              ),
          ],
        ),
        // Coverage first: what every count below is out of.
        if (!data.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              'shell.coverage'.tr(
                namedArgs: {
                  'logged': '${data.entriesPerDay.where((n) => n > 0).length}',
                  'days': '${data.periodDays}',
                },
              ),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
        const SizedBox(height: AppSpacing.md),
        if (data.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xl),
            child: EmptyState(
              icon: Icons.insights_outlined,
              title: 'insights.empty_title'.tr(),
              subtitle: 'insights.empty_body'.tr(),
            ),
          )
        else ...[
          // Counted totals: each complaint with its days, then the numbers.
          CountedTotalsCard(
            title: 'shell.counted'.tr(),
            totals: counts,
            margin: const EdgeInsets.only(bottom: AppSpacing.sm + 4),
            onSeeAll: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => SymptomsPage(days: data.periodDays),
              ),
            ),
          ),
          // Rows that grow with the text (large accessibility sizes too).
          for (final row in [
            [
              _StatCard(
                label: 'insights.stat_entries'.tr(),
                value: '${data.totalEntries}',
              ),
              _StatCard(
                label: 'shell.stat_days_logged'.tr(),
                value: 'shell.days_of'.tr(
                  namedArgs: {
                    'n': '${data.entriesPerDay.where((n) => n > 0).length}',
                    'of': '${data.periodDays}',
                  },
                ),
              ),
            ],
          ])
            // Two per row; one per row at very large text, where half the
            // width breaks words like "Gemiddelde".
            if (MediaQuery.textScalerOf(context).scale(10) > 16)
              for (final tile in row)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm + 4),
                  child: tile,
                )
            else
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm + 4),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: row[0]),
                      const SizedBox(width: AppSpacing.sm + 4),
                      Expanded(child: row[1]),
                    ],
                  ),
                ),
              ),
          _StatCard(
            label: 'insights.stat_mood'.tr(),
            value: data.averageMood == null
                ? null
                : '${LocalFormat.decimal(data.averageMood!, locale: context.locale.toString())} / ${Levels.max}',
            empty: 'insights.no_checkins'.tr(),
          ),
          const SizedBox(height: AppSpacing.sm + 4),
          _SeverityCard(
            severities: data.severities,
            anyRated: data.ratedEntries > 0,
          ),
          const SizedBox(height: AppSpacing.sm + 4),
          // Readings written in the journal (free, like the rest of the
          // journal): only when there are some in the period.
          if (readings.isNotEmpty)
            ReadingsCard(
              readings: readings,
              from: DateTime(
                DateTime.now().year,
                DateTime.now().month,
                DateTime.now().day - (data.periodDays - 1),
              ),
              to: DateTime.now(),
              glucoseCondition: glucoseCondition,
            ),
          Card(
            margin: const EdgeInsets.only(top: AppSpacing.md),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              // What the app noticed is on "Everything noticed"; here the
              // counted patterns over time and the user's own hunches.
              child: PatternsOverTime(
                run: finder,
                onAddHunch: (h) =>
                    context.read<InsightsBloc>().add(AddHunchEvent(h)),
                onRemoveHunch: (h) =>
                    context.read<InsightsBloc>().add(RemoveHunchEvent(h)),
              ),
            ),
          ),
          // The period in words, the way the doctor report puts it.
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.md),
            child: _SummaryCard(
              summary: summary,
              health: shown,
              exercise: exercise,
            ),
          ),
          _ChartCard(
            title: 'insights.mood_energy'.tr(),
            trailing: Wrap(
              spacing: AppSpacing.md - 4,
              children: [
                LegendDot(
                  color: ChartColors.mood(brightness),
                  label: 'home.checkin_mood'.tr(),
                ),
                LegendDot(
                  color: ChartColors.energy(brightness),
                  label: 'home.checkin_energy'.tr(),
                ),
              ],
            ),
            child: data.checkIns.isEmpty
                ? Text(
                    'insights.no_checkins'.tr(),
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  )
                : MoodEnergyChart(checkIns: data.checkIns),
          ),
          _ChartCard(
            title: 'insights.by_domain'.tr(),
            child: data.domainCounts.isEmpty && data.conditionCounts.isEmpty
                ? Text(
                    'insights.no_entries'.tr(),
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  )
                : HorizontalBarList(
                    rows: [
                      // Long-term conditions first, as the user set them.
                      for (final e in data.conditionCounts)
                        (
                          icon: Icons.favorite,
                          iconColor: scheme.primary,
                          label: e.key,
                          value: e.value,
                        ),
                      for (final e in data.domainCounts)
                        (
                          icon: e.key.icon,
                          iconColor: e.key.color,
                          label: e.key.labelKey.tr(),
                          value: e.value,
                        ),
                    ],
                  ),
          ),
          _ChartCard(
            title: 'insights.activity'.tr(),
            child: ActivityBars(
              perDay: data.entriesPerDay,
              end: DateTime.now(),
            ),
          ),
          if (shown != null) _BodySection(health: shown),
          ?ownTrackers,
          // How complaints went after medicines and activities, from the
          // user's own notes (with a plan or the trial; without, one line
          // shows what it is).
          if (helps.isNotEmpty || (whatHelps && helpSources))
            _HelpSection(
              helps: helps,
              plus: whatHelps,
              patterns: shown?.patterns ?? const [],
            ),
          if (data.topTags.isNotEmpty)
            _ChartCard(
              title: 'insights.top_tags'.tr(),
              child: Column(
                children: [
                  // A row that grows with the text (a ListTile has a fixed
                  // height and overflows at the largest sizes).
                  for (final (i, tag) in data.topTags.indexed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CircleAvatar(
                            radius: 14,
                            backgroundColor: scheme.primaryContainer,
                            child: Text(
                              '${i + 1}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: scheme.onPrimaryContainer,
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm + 4),
                          Expanded(child: Text(tag.key)),
                          const SizedBox(width: AppSpacing.sm),
                          Flexible(
                            child: Text(
                              // "5 days, 6 entries": every count with its unit.
                              i < data.topTagDays.length
                                  ? daysAndEntries(
                                      defaultTranslate,
                                      days: data.topTagDays[i],
                                      entries: tag.value,
                                    )
                                  : pluralOf(
                                      defaultTranslate,
                                      'levels.count_entries',
                                      tag.value,
                                    ),
                              textAlign: TextAlign.end,
                              style: TextStyle(color: scheme.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
        if (data.isEmpty && shown != null) _BodySection(health: shown),
        // Trackers noted on days without entries.
        if (data.isEmpty && (trackers?.isNotEmpty ?? false)) ownTrackers!,
      ],
    );
  }
}

/// The period in a few sentences, with the body's averages when the
/// health app has them.
class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.summary,
    required this.health,
    required this.exercise,
  });

  final List<String> summary;
  final HealthInsights? health;
  final ({int sessions, int minutes})? exercise;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final a = health != null && health!.hasData ? health!.averages : null;
    final lines = <String>[
      ...summary,
      if (exercise case final e?)
        // No minutes logged: say so by leaving them out, not "0 minutes".
        ('insights.summary_exercise${e.minutes == 0 ? '_untimed' : ''}'
                '${e.sessions == 1 ? '_one' : ''}')
            .tr(
              namedArgs: {
                'sessions': '${e.sessions}',
                'minutes': '${e.minutes}',
              },
            ),
    ];
    lines.addAll([
      if (a?.activeEnergyKcal != null && ExerciseRepository.showCalories)
        'insights.summary_kcal'.tr(
          namedArgs: {'kcal': HealthFormat.kcal(a!.activeEnergyKcal!)},
        ),
      if (a?.steps != null)
        'insights.summary_steps'.tr(
          namedArgs: {'steps': HealthFormat.steps(a!.steps!, context)},
        ),
      if (a?.sleepMinutes != null)
        'insights.summary_sleep'.tr(
          namedArgs: {'sleep': HealthFormat.duration(a!.sleepMinutes!)},
        ),
    ]);
    if (lines.isEmpty) return const SizedBox.shrink();
    return Card(
      color: scheme.primaryContainer.withValues(alpha: 0.45),
      margin: const EdgeInsets.only(bottom: AppSpacing.sm + 4),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.summarize_outlined, color: scheme.primary),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  'insights.summary'.tr(),
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            // One sentence per line: easier to scan than a paragraph.
            for (final line in lines)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 7, right: 8),
                      child: Icon(Icons.circle, size: 6, color: scheme.primary),
                    ),
                    Expanded(child: Text(line)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({required this.label, required this.value, this.empty});

  final String label;

  /// Null when there is nothing yet: [empty] says so in words, not "–".
  final String? value;
  final String? empty;

  @override
  Widget build(BuildContext context) {
    final value = this.value;
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: '$label: ${value ?? empty ?? ''}',
      excludeSemantics: true,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm + 2,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (value == null)
                Text(
                  empty ?? '',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: scheme.onSurfaceVariant,
                  ),
                )
              else
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              const SizedBox(height: 2),
              Text(
                label,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({required this.title, required this.child, this.trailing});

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md - 4),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(height: AppSpacing.sm),
                trailing!,
              ],
              const SizedBox(height: AppSpacing.md - 4),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

/// Device data from Apple Health / Health Connect for the same period, and
/// how it differs on days with log entries.
class _BodySection extends StatelessWidget {
  const _BodySection({required this.health});

  final HealthInsights health;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final platform = health.platformName;
    final children = <Widget>[
      // Apple Health data is part of Plus: labelled, with Plus on too.
      SectionHeader(title: 'health.section_title'.tr()),
    ];

    if (!health.connected) {
      children.add(
        Card(
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            leading: Icon(Icons.watch_outlined, color: scheme.primary),
            title: Text(
              'health.insights_invite'.tr(),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              'health.invite_body'.tr(namedArgs: {'platform': platform}),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => connectHealth(context),
          ),
        ),
      );
      return Column(children: children);
    }
    if (!health.hasData) {
      children.add(
        Text(
          'health.no_data'.tr(namedArgs: {'platform': platform}),
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      );
    }

    final end = DateTime.now();
    final averages = health.averages;
    List<double?> series(num? Function(DailyMetrics d) pick) => [
      for (final d in health.perDay) d == null ? null : pick(d)?.toDouble(),
    ];
    final sleep = series((d) => d.sleepMinutes);
    final steps = series((d) => d.steps);
    final heart = series((d) => d.restingHeartRate);
    final active = series((d) => d.activeMinutes);
    final kcal = series((d) => d.activeEnergyKcal);

    children.addAll([
      Text(
        'health.section_source'.tr(namedArgs: {'platform': platform}),
        style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
      ),
      if (sleep.any((v) => v != null))
        _ChartCard(
          title: 'health.sleep'.tr(),
          child: MetricBars(
            values: sleep,
            end: end,
            color: HealthColors.sleep,
            format: HealthFormat.duration,
            average: averages.sleepMinutes,
          ),
        ),
      if (steps.any((v) => v != null))
        _ChartCard(
          title: 'health.steps'.tr(),
          child: MetricBars(
            values: steps,
            end: end,
            color: HealthColors.steps,
            format: (v) => HealthFormat.steps(v, context),
            average: averages.steps,
          ),
        ),
      if (active.any((v) => v != null))
        _ChartCard(
          title: 'health.active_minutes'.tr(),
          trailing: health.workouts == 0
              ? null
              : Text(
                  'health.workouts'.plural(health.workouts),
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 13,
                  ),
                ),
          child: MetricBars(
            values: active,
            end: end,
            color: HealthColors.active,
            format: HealthFormat.minutes,
            average: averages.activeMinutes,
          ),
        ),
      if (kcal.any((v) => v != null) && ExerciseRepository.showCalories)
        _ChartCard(
          title: 'health.active_kcal'.tr(),
          child: MetricBars(
            values: kcal,
            end: end,
            color: HealthColors.energy,
            format: HealthFormat.kcal,
            average: averages.activeEnergyKcal,
          ),
        ),
      if (heart.any((v) => v != null))
        _ChartCard(
          title: 'health.resting_hr'.tr(),
          child: MetricBars(
            values: heart,
            end: end,
            color: HealthColors.heart,
            format: HealthFormat.bpm,
            average: averages.restingHeartRate,
          ),
        ),
      if (health.patterns.isNotEmpty)
        _ChartCard(
          title: 'health.patterns_title'.tr(),
          trailing: Text(
            'health.patterns_note'.tr(),
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
          ),
          child: Column(
            children: [
              for (final p in health.patterns.take(5)) _PatternRow(pattern: p),
            ],
          ),
        ),
    ]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }
}

class _PatternRow extends StatelessWidget {
  const _PatternRow({required this.pattern});

  final HealthPattern pattern;

  @override
  Widget build(BuildContext context) {
    final p = pattern;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(p.domain.icon, size: 20, color: p.domain.color),
          const SizedBox(width: AppSpacing.sm + 2),
          Expanded(child: _PatternText(pattern: p, bold: false)),
          Icon(
            p.difference < 0 ? Icons.arrow_downward : Icons.arrow_upward,
            size: 18,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

class _HelpSection extends StatelessWidget {
  const _HelpSection({
    required this.helps,
    required this.plus,
    required this.patterns,
  });

  final List<HelpLine> helps;

  /// Whether "What helps" is unlocked; free sees one line as a teaser.
  final bool plus;
  final List<HealthPattern> patterns;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    Widget subheading(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        text,
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );
    final ownNotes = plus || helps.isNotEmpty;
    return _ChartCard(
      title: 'helps.title'.tr(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (ownNotes) ...[
            subheading('helps.from_notes'.tr()),
            if (plus) ...[
              if (helps.isEmpty)
                Text('helps.empty'.tr(), style: muted)
              else
                for (final h in helps.take(8)) HelpLineRow(line: h),
              if (helps.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text('helps.note'.tr(), style: muted),
                const SizedBox(height: 4),
                Text('helps.scope'.tr(), style: muted),
              ],
            ] else
              HelpTeaser(
                line: helps.first,
                intro: 'helps.teaser'.tr(),
                onPlus: () async {
                  final bloc = context.read<InsightsBloc>();
                  if (await showPlus(context, reason: 'helps.reason')) {
                    bloc.add(LoadInsightsEvent());
                  }
                },
              ),
          ],
        ],
      ),
    );
  }
}

class _PatternText extends StatelessWidget {
  const _PatternText({required this.pattern, this.bold = true});

  final HealthPattern pattern;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final p = pattern;
    final format = switch (p.metric) {
      PatternMetric.sleep => HealthFormat.duration,
      PatternMetric.steps => (double v) => HealthFormat.steps(v, context),
      PatternMetric.restingHeartRate => HealthFormat.bpm,
    };
    final metric = switch (p.metric) {
      PatternMetric.sleep => 'health.metric_sleep',
      PatternMetric.steps => 'health.metric_steps',
      PatternMetric.restingHeartRate => 'health.metric_rhr',
    }.tr();
    return Text(
      'health.pattern'.tr(
        namedArgs: {
          'domain': p.domain.labelKey.tr(),
          'metric': metric,
          'entry': format(p.entryAverage),
          'other': format(p.otherAverage),
        },
      ),
      style: TextStyle(
        height: 1.35,
        fontWeight: bold ? FontWeight.w600 : FontWeight.normal,
      ),
    );
  }
}

/// How bad each complaint was on average, by the user's own ratings. Never
/// one number over different complaints.
class _SeverityCard extends StatelessWidget {
  const _SeverityCard({required this.severities, required this.anyRated});

  final List<ComplaintAverage> severities;
  final bool anyRated;

  @override
  Widget build(BuildContext context) {
    final locale = context.locale.toString();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Card(
      key: const Key('severity_per_complaint'),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'insights.stat_severity'.tr(),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            if (severities.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  (anyRated ? 'insights.few_ratings' : 'insights.no_ratings')
                      .tr(),
                  style: TextStyle(color: muted),
                ),
              ),
            for (final s in severities.take(5))
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: MergeSemantics(
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(s.label),
                            Text(
                              'insights.severity_ratings'.tr(
                                namedArgs: {'n': '${s.ratings}'},
                              ),
                              style: TextStyle(fontSize: 12, color: muted),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Text(
                        '${LocalFormat.decimal(s.average, locale: locale)} / 10',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
