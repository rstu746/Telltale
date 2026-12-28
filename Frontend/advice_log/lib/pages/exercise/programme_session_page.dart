import 'dart:async';

import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/models/programme.dart';
import 'package:advice_log/pages/exercise/widgets/programme_cards.dart';
import 'package:advice_log/repositories/programme_repository.dart';
import 'package:advice_log/services/programmes.dart';
import 'package:advice_log/theme.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Today's session of a programme in large text, with an optional
/// interval timer and a Done button that logs it. Pops with what was
/// logged and the progress before it (for undo), or null.
class ProgrammeSessionPage extends StatefulWidget {
  const ProgrammeSessionPage({
    super.key,
    required this.repo,
    required this.programme,
    required this.progress,
  });

  final ProgrammeRepository repo;
  final Programme programme;
  final ProgrammeProgress progress;

  @override
  State<ProgrammeSessionPage> createState() => _ProgrammeSessionPageState();
}

class _ProgrammeSessionPageState extends State<ProgrammeSessionPage> {
  bool _saving = false;

  ProgrammeSession get _session =>
      Programmes.current(widget.programme, widget.progress)!;

  Future<void> _done() async {
    setState(() => _saving = true);
    final p = widget.progress;
    final title = widget.programme.titleKey.tr();
    final result = await widget.repo.complete(
      note: 'programmes.log_note'.tr(
        namedArgs: {
          'programme': title,
          'week': '${p.week + 1}',
          'session': '${p.session + 1}',
        },
      ),
    );
    if (mounted) Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = _session;
    final large = theme.textTheme.titleLarge;
    return Scaffold(
      appBar: AppBar(title: Text(widget.programme.titleKey.tr())),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(AppSpacing.md),
                children: [
                  Text(
                    progressText(widget.programme, widget.progress),
                    style: theme.textTheme.headlineSmall,
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'programmes.about_minutes'.tr(
                      namedArgs: {'minutes': '${session.minutes}'},
                    ),
                    style: large?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  SessionLines(session: session, style: large),
                  if (session.hasTimer) ...[
                    const SizedBox(height: AppSpacing.md),
                    IntervalTimer(session: session),
                  ],
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'programmes.stop_if'.tr(),
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(56),
                    textStyle: large,
                  ),
                  onPressed: _saving ? null : _done,
                  icon: const Icon(Icons.check),
                  label: Text('programmes.done'.tr()),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Counts down the timed parts of a session one after the other ("Run
/// 0:42"), with a buzz at each change. It goes by the clock, so it stays
/// right when the phone was locked for a while.
class IntervalTimer extends StatefulWidget {
  const IntervalTimer({super.key, required this.session});

  final ProgrammeSession session;

  @override
  State<IntervalTimer> createState() => _IntervalTimerState();
}

class _IntervalTimerState extends State<IntervalTimer> {
  Timer? _ticker;
  DateTime? _startedAt;
  DateTime? _pausedAt;
  Duration _paused = Duration.zero;

  /// Seconds skipped with "Next".
  int _skipped = 0;
  int? _index;

  bool get _running => _startedAt != null && _pausedAt == null;

  int get _elapsed {
    final start = _startedAt;
    if (start == null) return 0;
    final now = _pausedAt ?? clock.now();
    return now.difference(start).inSeconds - _paused.inSeconds + _skipped;
  }

  void _start() {
    setState(() {
      if (_startedAt == null) {
        _startedAt = clock.now();
      } else if (_pausedAt != null) {
        _paused += clock.now().difference(_pausedAt!);
        _pausedAt = null;
      }
    });
    _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void _pause() {
    setState(() => _pausedAt = clock.now());
    _ticker?.cancel();
    _ticker = null;
  }

  void _skip() {
    final at = widget.session.timerAt(_elapsed);
    if (at == null) return;
    setState(() => _skipped += at.$2);
    _tick();
  }

  void _tick() {
    final at = widget.session.timerAt(_elapsed);
    if (at?.$1 != _index) {
      _index = at?.$1;
      // A buzz and a sound at each change: run, walk, done.
      HapticFeedback.heavyImpact();
      SystemSound.play(SystemSoundType.alert);
    }
    if (at == null) {
      _ticker?.cancel();
      _ticker = null;
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final timeline = widget.session.timeline;
    final started = _startedAt != null;
    final at = widget.session.timerAt(_elapsed);
    final finished = started && at == null;
    final (pace, left) = at == null
        ? timeline.first
        : (timeline[at.$1].$1, at.$2);
    final next = at == null || at.$1 + 1 >= timeline.length
        ? null
        : timeline[at.$1 + 1];
    return Card(
      color: pace == Pace.run && started && !finished
          ? scheme.primaryContainer
          : scheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!started)
              Text(
                'programmes.timer_hint'.tr(),
                style: theme.textTheme.bodyLarge,
              )
            else if (finished)
              Text(
                'programmes.timer_done'.tr(),
                style: theme.textTheme.titleLarge,
                textAlign: TextAlign.center,
              )
            else ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  pace.labelKey.tr(),
                  style: theme.textTheme.displaySmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
              Text(
                clockText(left),
                style: theme.textTheme.displayLarge?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
                textAlign: TextAlign.center,
              ),
              if (next != null)
                Text(
                  'programmes.timer_next'.tr(
                    namedArgs: {
                      'what': next.$1.labelKey.tr(),
                      'time': timeText(next.$2),
                    },
                  ),
                  style: theme.textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
            ],
            const SizedBox(height: AppSpacing.sm),
            if (!finished)
              Wrap(
                alignment: WrapAlignment.center,
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: _running ? _pause : _start,
                    icon: Icon(_running ? Icons.pause : Icons.timer_outlined),
                    label: Text(
                      (_running
                              ? 'programmes.timer_pause'
                              : started
                              ? 'programmes.timer_resume'
                              : 'programmes.timer_start')
                          .tr(),
                    ),
                  ),
                  if (started)
                    OutlinedButton.icon(
                      onPressed: _skip,
                      icon: const Icon(Icons.skip_next),
                      label: Text('programmes.timer_skip'.tr()),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// What a finished session counts as, for the snack bar.
String loggedText(ExerciseSession s) => 'programmes.logged'.tr(
  namedArgs: {'activity': s.activity.labelKey.tr(), 'minutes': '${s.minutes}'},
);
