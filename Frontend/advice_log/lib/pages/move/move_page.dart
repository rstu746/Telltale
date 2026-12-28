import 'dart:math' as math;

import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/pages/exercise/bloc/exercise_bloc.dart';
import 'package:advice_log/pages/exercise/exercise_page.dart';
import 'package:advice_log/pages/exercise/widgets/exercise_cards.dart';
import 'package:advice_log/pages/home/bloc/home_bloc.dart';
import 'package:advice_log/pages/home/home_page.dart';
import 'package:advice_log/pages/move/move_week.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/noticed_feed.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/health_widgets.dart';
import 'package:advice_log/widgets/soft_card.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// How far back the bars go.
enum MoveRange { week, month, quarter }

/// Move: two rings for this week, bars over a week, a month or three, one
/// thing the app noticed about moving, and the body data from the health
/// app. The full lists and personal bests are one tap further.
class MovePage extends StatefulWidget {
  const MovePage({super.key});

  @override
  State<MovePage> createState() => _MovePageState();
}

class _MovePageState extends State<MovePage> {
  MoveRange _range = MoveRange.week;
  int? _bar;

  void _reload() {
    if (!mounted) return;
    context.read<ExerciseBloc>().add(
      LoadExerciseEvent(languageCode: context.locale.languageCode),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('move.title'.tr())),
      body: BlocBuilder<ExerciseBloc, ExerciseState>(
        builder: (context, state) {
          if (state is! ExerciseReadyState) {
            return const Center(child: CircularProgressIndicator());
          }
          return RefreshIndicator(
            onRefresh: () async {
              if (getIt.isRegistered<HealthRepository>()) {
                final health = getIt<HealthRepository>();
                if (health.isConnected) await health.sync(force: true);
              }
              _reload();
            },
            child: _content(context, state),
          );
        },
      ),
    );
  }

  Widget _content(BuildContext context, ExerciseReadyState s) {
    final buckets = MoveBuckets.of(s.all, _range, clock.now());
    final selected = _bar == null || _bar! >= buckets.length
        ? null
        : buckets[_bar!];
    final paused = MoveWeek.paused(s.week.start);
    final date = DateFormat('EEE d MMM', context.locale.toString());
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.xs,
        AppSpacing.md,
        120,
      ),
      children: [
        if (s.alarm case final alarm?)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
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
                  _reload();
                },
                child: Text('exercise.alarm_checked'.tr()),
              ),
            ),
          ),
        _Rings(state: s, paused: paused),
        const SizedBox(height: AppSpacing.md),
        SoftCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<MoveRange>(
                showSelectedIcon: false,
                // At large text the three sit under each other: side by
                // side their words break in two.
                direction: MediaQuery.textScalerOf(context).scale(10) > 11.5
                    ? Axis.vertical
                    : Axis.horizontal,
                // A tall stack in a pill shape would cut into the words.
                style: MediaQuery.textScalerOf(context).scale(10) > 11.5
                    ? SegmentedButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                        ),
                      )
                    : null,
                segments: [
                  ButtonSegment(
                    value: MoveRange.week,
                    label: Text('move.range_week'.tr()),
                  ),
                  ButtonSegment(
                    value: MoveRange.month,
                    label: Text('move.range_month'.tr()),
                  ),
                  ButtonSegment(
                    value: MoveRange.quarter,
                    label: Text('move.range_quarter'.tr()),
                  ),
                ],
                selected: {_range},
                onSelectionChanged: (v) => setState(() {
                  _range = v.first;
                  _bar = null;
                }),
              ),
              const SizedBox(height: AppSpacing.md),
              MoveBars(
                buckets: buckets,
                selected: _bar,
                onTap: (i) => setState(() => _bar = _bar == i ? null : i),
                miles: s.miles,
              ),
              if (selected != null) ...[
                const Divider(height: AppSpacing.lg),
                _BucketSessions(bucket: selected, miles: s.miles),
              ] else
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Text(
                    'move.tap_bar'.tr(),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 13,
                    ),
                  ),
                ),
            ],
          ),
        ),
        SectionTitle(title: 'move.noticed_title'.tr()),
        const _MoveNoticed(),
        const SizedBox(height: AppSpacing.md),
        SoftCard(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          child: SwitchListTile(
            key: const Key('pause_goal'),
            value: paused,
            secondary: Icon(
              Icons.self_improvement,
              color: TopicColor.sleep.of(context),
            ),
            title: Text(
              'move.pause'.tr(),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text('move.pause_body'.tr()),
            onChanged: (on) async {
              await MoveWeek.setPaused(s.week.start, on);
              if (!mounted) return;
              setState(() {});
              // Home's ring follows.
              _reload();
            },
          ),
        ),
        const SizedBox(height: AppSpacing.sm + 4),
        SoftCard(
          padding: EdgeInsets.zero,
          child: ListTile(
            minTileHeight: 64,
            leading: Icon(
              Icons.emoji_events_outlined,
              color: TopicColor.mood.of(context),
            ),
            title: Text(
              'move.all_activities'.tr(),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text('move.all_activities_body'.tr()),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                // ignore: prefer_const_constructors
                builder: (_) => ExercisePage(),
              ),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm + 4),
        const _BodyRow(),
      ],
    );
  }
}

/// Active days against the weekly goal, and distance against last week.
class _Rings extends StatelessWidget {
  const _Rings({required this.state, required this.paused});

  final ExerciseReadyState state;
  final bool paused;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final goal = MoveWeek.goalDays(state.plan);
    final done = MoveWeek.activeDays(state.week);
    final km = state.week.distanceKm;
    final last = state.lastWeekKm;
    final green = TopicColor.move.of(context);
    final blue = TopicColor.drink.of(context);
    final distanceValue = last > 0 ? km / last : (km > 0 ? 1.0 : 0.0);
    Widget ring({
      required double value,
      required Color color,
      required IconData icon,
      required String big,
      required String label,
      required String sub,
    }) => Expanded(
      child: Semantics(
        label: '$label: $big. $sub',
        excludeSemantics: true,
        child: Column(
          children: [
            ActivityRing(
              value: value,
              color: color,
              size: 104,
              stroke: 13,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: color, size: 20),
                  // Inside the ring's opening, also at large text.
                  SizedBox(
                    width: 62,
                    height: 28,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        big,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            Text(
              sub,
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
            ),
          ],
        ),
      ),
    );
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.sm,
        AppSpacing.lg - 4,
        AppSpacing.sm,
        AppSpacing.md + 2,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ring(
            value: paused ? 0 : done / goal,
            color: green,
            icon: paused ? Icons.pause_rounded : Icons.directions_run,
            big: '$done/$goal',
            label: 'move.active_days'.tr(),
            sub: paused
                ? 'move.paused_short'.tr()
                : 'move.days_of'.tr(
                    namedArgs: {'done': '$done', 'goal': '$goal'},
                  ),
          ),
          ring(
            value: distanceValue,
            color: blue,
            icon: Icons.route_outlined,
            big: DistanceUnit.format(km, miles: state.miles),
            label: 'move.distance'.tr(),
            sub: last > 0
                ? 'move.last_week'.tr(
                    namedArgs: {
                      'distance': DistanceUnit.format(last, miles: state.miles),
                    },
                  )
                : 'move.this_week'.tr(),
          ),
        ],
      ),
    );
  }
}

/// Active minutes in one stretch of time: a day, or a week.
class MoveBucket {
  MoveBucket(this.start, this.end, this.label, this.sessions);

  final DateTime start;

  /// The day after the last day.
  final DateTime end;
  final String label;
  final List<ExerciseSession> sessions;

  int get minutes => sessions.fold(0, (a, s) => a + s.minutes);
  double get distanceKm => sessions.fold(0, (a, s) => a + (s.distanceKm ?? 0));

  /// Something was done, but no minutes were noted.
  bool get noTime => minutes == 0 && sessions.isNotEmpty;
}

abstract final class MoveBuckets {
  /// A week: Monday to Sunday by day. A month: the last 5 weeks. Three
  /// months: the last 13 weeks.
  static List<MoveBucket> of(
    List<ExerciseSession> all,
    MoveRange range,
    DateTime now,
  ) {
    final today = Days.start(now);
    final monday = Days.add(today, -(today.weekday - 1));
    List<ExerciseSession> within(DateTime a, DateTime b) => [
      for (final s in all)
        if (!s.at.isBefore(a) && s.at.isBefore(b)) s,
    ];
    if (range == MoveRange.week) {
      return [
        for (var i = 0; i < 7; i++)
          MoveBucket(
            Days.add(monday, i),
            Days.add(monday, i + 1),
            DateFormat('EEEEE').format(Days.add(monday, i)),
            within(Days.add(monday, i), Days.add(monday, i + 1)),
          ),
      ];
    }
    final weeks = range == MoveRange.month ? 5 : 13;
    return [
      for (var w = weeks - 1; w >= 0; w--)
        MoveBucket(
          Days.add(monday, -7 * w),
          Days.add(monday, -7 * w + 7),
          DateFormat('d/M').format(Days.add(monday, -7 * w)),
          within(Days.add(monday, -7 * w), Days.add(monday, -7 * w + 7)),
        ),
    ];
  }
}

/// One bar per day or week; tap one for what was done then.
class MoveBars extends StatelessWidget {
  const MoveBars({
    super.key,
    required this.buckets,
    required this.selected,
    required this.onTap,
    this.miles = false,
  });

  final List<MoveBucket> buckets;
  final int? selected;
  final ValueChanged<int> onTap;
  final bool miles;

  /// The height of a bar for something done without minutes: an open bar
  /// of its own, always the same, as its length says nothing.
  static const double noTimeHeight = 28;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final green = TopicColor.move.of(context);
    final most = buckets.fold<int>(0, (a, b) => math.max(a, b.minutes));
    final many = buckets.length > 7;
    final locale = context.locale.toString();
    final bars = SizedBox(
      height: 150,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final (i, b) in buckets.indexed)
            Expanded(
              child: Semantics(
                button: true,
                selected: selected == i,
                label: b.noTime
                    ? 'move.bar_no_time'.tr(
                        namedArgs: {
                          'when': DateFormat(
                            'EEEE d MMMM',
                            locale,
                          ).format(b.start),
                          'what': [
                            for (final a in {
                              for (final s in b.sessions) s.activity,
                            })
                              a.labelKey.tr(),
                            if (b.distanceKm > 0)
                              DistanceUnit.format(b.distanceKm, miles: miles),
                          ].join(', '),
                        },
                      )
                    : 'move.bar_label'.tr(
                        namedArgs: {
                          'when': DateFormat(
                            'EEEE d MMMM',
                            locale,
                          ).format(b.start),
                          'minutes': HealthFormat.minutes(b.minutes),
                        },
                      ),
                excludeSemantics: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => onTap(i),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: FractionallySizedBox(
                            heightFactor: b.noTime
                                ? null
                                : most == 0
                                ? 0.04
                                : math.max(0.04, b.minutes / most),
                            child: Container(
                              key: b.noTime ? Key('bar_no_time_$i') : null,
                              height: b.noTime ? noTimeHeight : null,
                              margin: EdgeInsets.symmetric(
                                horizontal: many ? 2 : 6,
                              ),
                              decoration: BoxDecoration(
                                color: b.noTime
                                    ? green.withValues(alpha: 0.12)
                                    : selected == null || selected == i
                                    ? (b.minutes == 0
                                          ? scheme.outlineVariant
                                          : green)
                                    : green.withValues(alpha: 0.35),
                                border: b.noTime
                                    ? Border.all(
                                        color: selected == null || selected == i
                                            ? green
                                            : green.withValues(alpha: 0.35),
                                        width: 2,
                                      )
                                    : null,
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      SizedBox(
                        height: 16,
                        child: FittedBox(
                          child: Text(
                            many && i % 2 == 1 && buckets.length > 7
                                ? ''
                                : b.label,
                            style: TextStyle(
                              fontSize: 11,
                              color: scheme.onSurfaceVariant,
                              fontWeight: selected == i
                                  ? FontWeight.w800
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    if (!buckets.any((b) => b.noTime)) return bars;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        bars,
        const SizedBox(height: AppSpacing.sm),
        Text(
          'move.bar_no_time_key'.tr(),
          textAlign: TextAlign.center,
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
        ),
      ],
    );
  }
}

class _BucketSessions extends StatelessWidget {
  const _BucketSessions({required this.bucket, required this.miles});

  final MoveBucket bucket;
  final bool miles;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final locale = context.locale.toString();
    final days = Days.between(bucket.start, bucket.end);
    final title = days <= 1
        ? DateFormat('EEEE d MMMM', locale).format(bucket.start)
        : '${DateFormat('d MMM', locale).format(bucket.start)} – '
              '${DateFormat('d MMM', locale).format(Days.add(bucket.end, -1))}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: AppSpacing.xs),
        if (bucket.sessions.isEmpty)
          Text(
            'move.nothing_then'.tr(),
            style: TextStyle(color: scheme.onSurfaceVariant),
          )
        else
          for (final s in bucket.sessions.take(8))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(
                    s.activity.icon,
                    size: 20,
                    color: TopicColor.move.of(context),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      [
                        s.activity.labelKey.tr(),
                        if (days > 1) DateFormat('EEE', locale).format(s.at),
                      ].join(' · '),
                    ),
                  ),
                  Text(
                    [
                      if (s.minutes > 0) HealthFormat.minutes(s.minutes),
                      if ((s.distanceKm ?? 0) > 0)
                        DistanceUnit.format(s.distanceKm!, miles: miles),
                    ].join(' · '),
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}

/// One thing the app noticed about moving, from the same feed as Home.
class _MoveNoticed extends StatelessWidget {
  const _MoveNoticed();

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<HomeBloc, HomeState>(
      builder: (context, state) {
        final noticed = state is HomeInitializedState ? state.noticed : null;
        final items = noticed?.items ?? const <NoticedItem>[];
        final item = items.where((i) => i.topic == TopicColor.move).firstOrNull;
        if (item == null) {
          final scheme = Theme.of(context).colorScheme;
          return SoftCard(
            child: Row(
              children: [
                Icon(Icons.visibility_outlined, color: scheme.primary),
                const SizedBox(width: AppSpacing.sm + 4),
                Expanded(
                  child: Text(
                    'move.noticed_none'.tr(),
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          );
        }
        return InsightCard(
          topic: TopicColor.move,
          text: item.sentence,
          badge: item.inReport ? 'noticed.in_report'.tr() : null,
          onTap: noticed == null ? null : () => openNoticed(context, noticed),
        );
      },
    );
  }
}

/// Sleep, steps and resting heart rate from the health app, in one row.
class _BodyRow extends StatelessWidget {
  const _BodyRow();

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<HomeBloc, HomeState>(
      builder: (context, state) {
        final health = state is HomeInitializedState ? state.health : null;
        if (health == null) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        if (!health.connected) {
          if (health.promptDismissed) return const SizedBox.shrink();
          return SoftCard(
            padding: EdgeInsets.zero,
            child: ListTile(
              minTileHeight: 64,
              leading: Icon(Icons.watch_outlined, color: scheme.primary),
              title: Text(
                'health.connect'.tr(
                  namedArgs: {'platform': health.platformName},
                ),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text('move.body_invite'.tr()),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => connectHealth(context),
            ),
          );
        }
        final today = health.today;
        final sleep = today?.sleepMinutes ?? health.yesterday?.sleepMinutes;
        final steps = today?.steps ?? health.yesterday?.steps;
        final heart =
            today?.restingHeartRate ?? health.yesterday?.restingHeartRate;
        Widget cell(IconData icon, Color color, String label, String? value) =>
            Expanded(
              child: Semantics(
                label: '$label: ${value ?? '–'}',
                excludeSemantics: true,
                child: Column(
                  children: [
                    Icon(icon, color: color, size: 22),
                    const SizedBox(height: 4),
                    FittedBox(
                      child: Text(
                        value ?? '–',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                        ),
                      ),
                    ),
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            );
        return SoftCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'move.body_title'.tr(
                  namedArgs: {'platform': health.platformName},
                ),
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: AppSpacing.md - 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  cell(
                    Icons.bedtime_outlined,
                    TopicColor.sleep.of(context),
                    'move.body_sleep'.tr(),
                    sleep == null ? null : HealthFormat.duration(sleep),
                  ),
                  cell(
                    Icons.directions_walk,
                    TopicColor.move.of(context),
                    'move.body_steps'.tr(),
                    steps == null ? null : HealthFormat.steps(steps, context),
                  ),
                  cell(
                    Icons.favorite_border,
                    TopicColor.pain.of(context),
                    'move.body_heart'.tr(),
                    heart == null ? null : HealthFormat.bpm(heart),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
