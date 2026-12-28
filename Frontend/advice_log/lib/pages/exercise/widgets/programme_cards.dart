import 'package:advice_log/models/programme.dart';
import 'package:advice_log/services/programmes.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// "1 min", "90 s", "2 min 30 s".
String timeText(int seconds) {
  if (seconds < 60 || (seconds < 120 && seconds % 60 != 0)) {
    return '$seconds s';
  }
  final m = seconds ~/ 60;
  final s = seconds % 60;
  return s == 0 ? '$m min' : '$m min $s s';
}

/// "4:05": what is left on the timer.
String clockText(int seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

/// "Week 3 of 9, session 2 of 3".
String progressText(Programme p, ProgrammeProgress progress) =>
    'programmes.progress'.tr(
      namedArgs: {
        'week': '${progress.week + 1}',
        'weeks': '${p.weeks.length}',
        'session': '${progress.session + 1}',
        'sessions': '${p.weeks[progress.week].sessions.length}',
      },
    );

/// "9 weeks · 3 sessions a week".
String lengthText(Programme p) => 'programmes.length'.tr(
  namedArgs: {'weeks': '${p.weeks.length}', 'sessions': '${p.sessionsPerWeek}'},
);

/// One line of a session in words: "8 × run 1 min, walk 90 s".
String partText(SessionPart part) => switch (part) {
  TimedPart(role: PartRole.warmUp) =>
    'programmes.part.warm_up_${part.pace.id}'.tr(
      namedArgs: {'time': timeText(part.work)},
    ),
  TimedPart(role: PartRole.coolDown) => 'programmes.part.cool_down'.tr(
    namedArgs: {'time': timeText(part.work)},
  ),
  TimedPart(isIntervals: true) => 'programmes.part.intervals'.tr(
    namedArgs: {
      'times': '${part.repeats}',
      'run': timeText(part.work),
      'walk': timeText(part.recover),
    },
  ),
  TimedPart() => 'programmes.part.${part.pace.id}'.tr(
    namedArgs: {'time': timeText(part.work)},
  ),
  MovePart(hold: final hold?) => 'programmes.part.sets_hold'.tr(
    namedArgs: {'sets': '${part.sets}', 'seconds': '$hold'},
  ),
  MovePart() =>
    (part.eachSide
            ? 'programmes.part.sets_reps_side'
            : 'programmes.part.sets_reps')
        .tr(namedArgs: {'sets': '${part.sets}', 'reps': '${part.reps}'}),
};

/// The parts of a session, numbered, in [style]: a strength exercise with
/// its name, sets and how to do it.
class SessionLines extends StatelessWidget {
  const SessionLines({super.key, required this.session, this.style});

  final ProgrammeSession session;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final base = style ?? Theme.of(context).textTheme.bodyLarge;
    final muted = base?.copyWith(
      color: scheme.onSurfaceVariant,
      fontSize: (base.fontSize ?? 16) * 0.85,
    );
    final hasMoves = session.parts.any((p) => p is MovePart);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, part) in session.parts.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: (base?.fontSize ?? 16) * 1.8,
                  child: Text('${i + 1}.', style: muted),
                ),
                Expanded(
                  child: part is MovePart
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${part.move.nameKey.tr()}: ${partText(part)}',
                              style: base?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(part.move.howKey.tr(), style: muted),
                          ],
                        )
                      : Text(partText(part), style: base),
                ),
              ],
            ),
          ),
        if (hasMoves) Text('programmes.part.rest_sets'.tr(), style: muted),
      ],
    );
  }
}

/// The three programmes, for choosing one: a Plus badge on each when they
/// are locked. Tapping one shows what it is and its first session.
class ProgrammeList extends StatelessWidget {
  const ProgrammeList({super.key, required this.locked, required this.onOpen});

  final bool locked;
  final void Function(Programme) onOpen;

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Text('programmes.intro'.tr(), style: muted),
        ),
        for (final p in Programmes.all)
          Card(
            child: ListTile(
              leading: Icon(p.activity.icon),
              title: Text(p.titleKey.tr()),
              subtitle: Text(lengthText(p)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => onOpen(p),
            ),
          ),
      ],
    );
  }
}

/// What a programme is and its first session, readable by everyone; the
/// button starts it, or opens Plus when [locked]. Pops with true when the
/// button was tapped.
class ProgrammePreview extends StatelessWidget {
  const ProgrammePreview({
    super.key,
    required this.programme,
    required this.locked,
  });

  final Programme programme;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final first = programme.at(0, 0);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        MediaQuery.of(context).padding.bottom + AppSpacing.md,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(programme.titleKey.tr(), style: theme.textTheme.titleLarge),
            const SizedBox(height: AppSpacing.xs),
            Text(
              lengthText(programme),
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(programme.summaryKey.tr()),
            const SizedBox(height: AppSpacing.md),
            Text(
              'programmes.first_session'.tr(
                namedArgs: {'minutes': '${first.minutes}'},
              ),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: AppSpacing.sm),
            SessionLines(session: first),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'programmes.stop_if'.tr(),
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.md),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text('programmes.start'.tr()),
            ),
          ],
        ),
      ),
    );
  }
}

/// The programme being followed: where the user is, and today's session,
/// paused or a walk instead when the journal says so.
class ProgrammeTodayCard extends StatelessWidget {
  const ProgrammeTodayCard({
    super.key,
    required this.programme,
    required this.progress,
    required this.status,
    required this.onOpen,
    required this.onRepeatWeek,
    required this.onBackWeek,
    required this.onStop,
    this.restUntil,
    this.pain,
    this.freshInjury,
    this.alarm = false,
  });

  final Programme programme;
  final ProgrammeProgress progress;
  final ProgrammeStatus status;
  final VoidCallback onOpen;
  final VoidCallback onRepeatWeek;
  final VoidCallback onBackWeek;
  final VoidCallback onStop;

  /// The day the next session is best done, when it is not today.
  final DateTime? restUntil;

  /// The leg, hip or foot pain behind a pause ("Knee pain").
  final String? pain;

  /// The fresh sprain or strain behind a pause, if that is the reason.
  final String? freshInjury;

  /// Whether an alarm (have it checked first) is behind the pause.
  final bool alarm;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final finished = Programmes.isFinished(programme, progress);
    final done = finished
        ? programme.totalSessions
        : [
                for (final w in programme.weeks.take(progress.week))
                  w.sessions.length,
              ].fold(0, (a, b) => a + b) +
              progress.session;
    final session = Programmes.current(programme, progress);
    final day = DateFormat('EEEE d MMMM', context.locale.toString());
    final complaint = freshInjury ?? pain;
    final note = switch (status) {
      ProgrammeStatus.paused when !alarm && complaint != null =>
        'programmes.paused_pain'.tr(
          namedArgs: {'complaint': TextUtils.inSentence(complaint)},
        ),
      ProgrammeStatus.paused => 'programmes.paused_alarm'.tr(),
      ProgrammeStatus.ready => null,
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.xs,
          AppSpacing.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(programme.activity.icon, color: scheme.primary),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    programme.titleKey.tr(),
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'programmes.options'.tr(),
                  onSelected: (v) => switch (v) {
                    'repeat' => onRepeatWeek(),
                    'back' => onBackWeek(),
                    _ => onStop(),
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'repeat',
                      child: Text(
                        (finished
                                ? 'programmes.repeat_last_week'
                                : 'programmes.repeat_week')
                            .tr(),
                      ),
                    ),
                    if (progress.week > 0 && !finished)
                      PopupMenuItem(
                        value: 'back',
                        child: Text('programmes.back_week'.tr()),
                      ),
                    PopupMenuItem(
                      value: 'stop',
                      child: Text('programmes.stop'.tr()),
                    ),
                  ],
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    finished
                        ? 'programmes.finished'.tr(
                            namedArgs: {'programme': programme.titleKey.tr()},
                          )
                        : progressText(programme, progress),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  LinearProgressIndicator(
                    value: done / programme.totalSessions,
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  if (note != null) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Text(note),
                  ],
                  if (session != null && status != ProgrammeStatus.paused) ...[
                    if (restUntil != null) ...[
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        'programmes.rest_day'.tr(
                          namedArgs: {'day': day.format(restUntil!)},
                        ),
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      'programmes.today_minutes'.tr(
                        namedArgs: {'minutes': '${session.minutes}'},
                      ),
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    FilledButton.icon(
                      onPressed: onOpen,
                      icon: const Icon(Icons.play_arrow),
                      label: Text('programmes.open'.tr()),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
