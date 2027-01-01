import 'dart:async';

import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/pages/plus/plus_page.dart';
import 'package:advice_log/pages/trackers/today_trackers_card.dart';
import 'package:advice_log/pages/trackers/tracker_page.dart';
import 'package:advice_log/pages/trackers/tracker_widgets.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/challenges/challenge_autofill.dart';
import 'package:advice_log/services/challenges/challenge_finder.dart';
import 'package:advice_log/services/challenges/challenge_progress.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/llm/ai_engine_router.dart';
import 'package:advice_log/services/tracker_stats.dart';
import 'package:advice_log/theme.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

part 'challenge_today.dart';

/// Fills in what the app knows of the running challenges, after this frame.
void _fillInSoon() => WidgetsBinding.instance.addPostFrameCallback((_) {
  if (getIt.isRegistered<ChallengeAutofill>()) {
    unawaited(getIt<ChallengeAutofill>().refresh());
  }
});

String _number(BuildContext context, double n) =>
    TrackerSummary.number(n, context.locale.toString());

/// "No sugar, every day" / "Steps: 10,000 steps a day".
String challengeWhat(
  BuildContext context, {
  required String name,
  required TrackerKind kind,
  double? target,
  String unit = '',
}) {
  if (kind == TrackerKind.yesNo || target == null) {
    return 'challenges.every_day'.tr(namedArgs: {'name': name});
  }
  final goal = [_number(context, target), if (unit.isNotEmpty) unit].join(' ');
  return 'challenges.a_day'.tr(namedArgs: {'name': name, 'goal': goal});
}

String _date(BuildContext context, DateTime d) =>
    DateFormat('d MMM', context.locale.toString()).format(d);

/// "30 days, until 18 Jan".
String challengeLength(BuildContext context, int days, DateTime end) =>
    'challenges.length'.tr(
      namedArgs: {'days': '$days', 'date': _date(context, end)},
    );

/// Changes a challenge before it is made: name, how long, the daily goal.
/// Returns the changed idea, or null when cancelled.
/// With [fixedLength] (a part of a named challenge) its length stays.
Future<ChallengeIdea?> editChallenge(
  BuildContext context,
  ChallengeIdea idea, {
  bool fixedLength = false,
}) => showModalBottomSheet<ChallengeIdea>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => ChallengeEditor(idea: idea, fixedLength: fixedLength),
);

class ChallengeEditor extends StatefulWidget {
  const ChallengeEditor({
    super.key,
    required this.idea,
    this.fixedLength = false,
  });

  final ChallengeIdea idea;
  final bool fixedLength;

  @override
  State<ChallengeEditor> createState() => _ChallengeEditorState();
}

class _ChallengeEditorState extends State<ChallengeEditor> {
  late final TextEditingController _name = TextEditingController(
    text: widget.idea.name,
  );
  late final TextEditingController _goal = TextEditingController(
    text: widget.idea.target == null
        ? ''
        : TrackerSummary.number(widget.idea.target!, 'en'),
  );
  late final TextEditingController _unit = TextEditingController(
    text: widget.idea.unit,
  );
  late int _days = widget.idea.days;
  late TrackerKind _kind = widget.idea.kind == TrackerKind.score
      ? TrackerKind.yesNo
      : widget.idea.kind;

  static const List<int> _lengths = [7, 14, 21, 30, 60, 90];

  @override
  void dispose() {
    _name.dispose();
    _goal.dispose();
    _unit.dispose();
    super.dispose();
  }

  String get _nameText => _name.text.trim();

  bool get _canSave =>
      _nameText.isNotEmpty &&
      !ChallengeFinder.blocked(_nameText) &&
      // A reading the app keeps already (blood pressure), unless the
      // challenge is to go without it ("Geen suiker").
      (TrackerRepository.readingFor(_nameText) == null ||
          RegExp(
            r'^(no|without|geen|zonder)\b',
            caseSensitive: false,
          ).hasMatch(_nameText));

  void _save() {
    final goal = ChallengeFinder.parseNumber(_goal.text.trim());
    Navigator.of(context).pop(
      ChallengeIdea(
        name: _nameText,
        kind: _kind,
        days: _days,
        icon: widget.idea.icon,
        target: _kind == TrackerKind.yesNo || goal == null || goal <= 0
            ? null
            : goal,
        unit: _kind == TrackerKind.number ? _unit.text.trim() : '',
        words: {
          ...widget.idea.words,
          ...ChallengeFinder.wordsOf(_nameText),
        }.toList(),
        // Still filled in by the app, unless it counts something else now.
        auto: _kind == widget.idea.kind ? widget.idea.auto : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final lengths = {..._lengths, widget.idea.days}.toList()..sort();
    final end = Days.add(Days.start(clock.now()), _days - 1);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            0,
            AppSpacing.md,
            AppSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'challenges.edit_title'.tr(),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _name,
                textCapitalization: TextCapitalization.sentences,
                maxLength: 30,
                decoration: InputDecoration(labelText: 'challenges.name'.tr()),
                onChanged: (_) => setState(() {}),
              ),
              if (ChallengeFinder.blocked(_nameText))
                Text(
                  'challenges.not_this'.tr(),
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                'challenges.kind'.tr(),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: AppSpacing.xs),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                children: [
                  for (final k in const [
                    TrackerKind.yesNo,
                    TrackerKind.count,
                    TrackerKind.number,
                  ])
                    ChoiceChip(
                      label: Text('challenges.kind_${k.name}'.tr()),
                      selected: _kind == k,
                      onSelected: (_) => setState(() => _kind = k),
                    ),
                ],
              ),
              if (_kind != TrackerKind.yesNo) ...[
                const SizedBox(height: AppSpacing.sm),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _goal,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: 'challenges.goal'.tr(),
                          hintText: 'challenges.goal_hint'.tr(),
                        ),
                      ),
                    ),
                    if (_kind == TrackerKind.number) ...[
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: TextField(
                          controller: _unit,
                          maxLength: 10,
                          decoration: InputDecoration(
                            labelText: 'challenges.unit'.tr(),
                            counterText: '',
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              if (!widget.fixedLength) ...[
                Text(
                  'challenges.how_long'.tr(),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: AppSpacing.xs),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  children: [
                    for (final n in lengths)
                      ChoiceChip(
                        label: Text(
                          'challenges.n_days'.tr(namedArgs: {'n': '$n'}),
                        ),
                        selected: _days == n,
                        onSelected: (_) => setState(() => _days = n),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
              ],
              Text(
                '${'challenges.starts_today'.tr()} '
                '${challengeLength(context, _days, end)}',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: AppSpacing.lg),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: _canSave ? _save : null,
                child: Text('common.save'.tr()),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Under an entry's receipt: the offer to track a challenge the entry
/// starts ("Track this as a challenge?"), or, when it talks about one that
/// is running, one tap to note today. Nothing is made or noted without a
/// tap. The offer comes from rules; the on-device model, when it is
/// there, reads freer wording once per entry.
class ChallengeOfferCard extends StatefulWidget {
  const ChallengeOfferCard({
    super.key,
    required this.entryId,
    required this.text,
    required this.day,
    this.urgent = false,
  });

  final String entryId;

  /// What the user wrote.
  final String text;

  /// The entry's day.
  final DateTime day;

  /// The entry got an urgent-help message: nothing about challenges then.
  final bool urgent;

  @override
  State<ChallengeOfferCard> createState() => _ChallengeOfferCardState();
}

class _ChallengeOfferCardState extends State<ChallengeOfferCard> {
  ChallengeIdea? _idea;

  /// A running challenge the entry talks about.
  Tracker? _running;
  double? _amount;
  String? _state;
  Tracker? _added;

  /// A named challenge the entry starts ("75 Hard"): its parts, each
  /// ticked or not.
  NamedChallenge? _named;
  List<ChallengeIdea> _parts = const [];
  List<bool> _on = const [];

  /// The parts of a running named challenge, for an entry of today;
  /// [_groupNamed] when the entry names it.
  List<Tracker>? _runningGroup;
  bool _groupNamed = false;

  TrackerRepository get _repo => getIt<TrackerRepository>();

  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Once: the entry's language is read from the context.
    if (_loaded) return;
    _loaded = true;
    _load();
  }

  bool get _isToday => Days.start(widget.day) == Days.start(clock.now());

  void _load() {
    if (widget.urgent || !getIt.isRegistered<TrackerRepository>()) return;
    _fillInSoon();
    _state = ChallengeOffers.state(widget.entryId);
    if (_state != null) return;
    final now = clock.now();
    final made = ChallengeOffers.state('made|${widget.entryId}');
    List<Tracker>? quiet;
    // A running challenge the entry talks about: offered for today only.
    if (_isToday) {
      final groups = <String, List<Tracker>>{};
      for (final t in _repo.challenges(now: now)) {
        if (t.group case final g? when ChallengeProgress.covers(t, now)) {
          groups.putIfAbsent(g, () => []).add(t);
        }
      }
      for (final MapEntry(key: title, value: parts) in groups.entries) {
        if (ChallengeFinder.mentionsGroup(title, widget.text) &&
            !parts.any((t) => t.id == made)) {
          _runningGroup = parts;
          _groupNamed = true;
          return;
        }
      }
      for (final parts in groups.values) {
        if (parts.any((t) => t.id == made)) continue;
        if (ChallengeFinder.allMentioned(parts, widget.text).isNotEmpty) {
          _runningGroup = parts;
          return;
        }
        // Nothing to ask, but the entry itself is a part of it.
        if (parts.any((t) => t.auto == TrackerAuto.entry)) quiet ??= parts;
      }
      final running = ChallengeFinder.mentioned(
        _repo
            .challenges(now: now)
            .where(
              (t) =>
                  t.group == null &&
                  ChallengeProgress.covers(t, now) &&
                  _repo.valueOn(t.id) == null &&
                  // Not the one this entry just made.
                  t.id != made,
            ),
        widget.text,
      );
      if (running != null) {
        _running = running;
        _amount = ChallengeFinder.amountFor(running, widget.text);
        return;
      }
    }
    final lang = context.locale.languageCode;
    if (ChallengeFinder.named(widget.text, languageCode: lang) case final c?) {
      // Running already: nothing to start.
      if (_repo.challenges(now: now).any((t) => t.group == c.title)) {
        _runningGroup = quiet;
        return;
      }
      final taken = {for (final t in _repo.all()) t.name.toLowerCase()};
      final parts = [
        for (final p in c.parts)
          if (!taken.contains(p.idea.name.toLowerCase())) p,
      ];
      if (parts.isEmpty) return;
      _named = c;
      _parts = [for (final p in parts) p.idea];
      _on = [for (final p in parts) p.on];
      return;
    }
    final rules = ChallengeFinder.rules(
      widget.text,
      now: now,
      languageCode: lang,
    );
    final read = ChallengeOffers.model(widget.entryId);
    _idea = _fresh(
      read.read ? ChallengeIdea.fromJson(read.idea) ?? rules : rules,
    );
    if (_idea == null) _runningGroup = quiet;
    final engine = getIt.isRegistered<AiEngineRouter>()
        ? getIt<AiEngineRouter>().engine
        : null;
    if (!read.read && engine != null && ChallengeFinder.signal(widget.text)) {
      unawaited(
        ChallengeFinder.withModel(engine, widget.text, now: now).then((
          idea,
        ) async {
          await ChallengeOffers.setModel(widget.entryId, idea?.toJson());
          if (idea != null && mounted && _state == null) {
            setState(() {
              _idea = _fresh(idea);
              if (_idea != null) _runningGroup = null;
            });
          }
        }),
      );
    }
  }

  /// [idea], unless a tracker with its name is there already.
  ChallengeIdea? _fresh(ChallengeIdea? idea) {
    if (idea == null) return null;
    final taken = {for (final t in _repo.all()) t.name.toLowerCase()};
    return taken.contains(idea.name.toLowerCase()) ? null : idea;
  }

  Future<void> _add() async {
    final idea = _idea;
    if (idea == null) return;
    if (!await ensureCanLog(context, reason: 'trackers.reason')) return;
    final t = idea.toTracker(clock.now());
    await _repo.save(t);
    await ChallengeOffers.setState('made|${widget.entryId}', t.id);
    await ChallengeOffers.setState(widget.entryId, 'added');
    if (mounted) {
      setState(() {
        _state = 'added';
        _added = t;
      });
    }
  }

  Future<void> _addNamed() async {
    final c = _named;
    if (c == null || !_on.contains(true)) return;
    if (!await ensureCanLog(context, reason: 'trackers.reason')) return;
    // "Day 5 of 75 Hard": it began four days ago.
    final now = Days.add(Days.start(clock.now()), 1 - c.dayNow);
    final made = [
      for (var i = 0; i < _parts.length; i++)
        if (_on[i]) _parts[i].toTracker(now, group: c.title),
    ];
    for (final t in made) {
      await _repo.save(t);
    }
    if (getIt.isRegistered<ChallengeAutofill>()) {
      await getIt<ChallengeAutofill>().refresh();
    }
    await ChallengeOffers.setState('made|${widget.entryId}', made.first.id);
    await ChallengeOffers.setState(widget.entryId, 'added');
    if (mounted) {
      setState(() {
        _state = 'added';
        _added = made.first;
      });
    }
  }

  Future<void> _changePart(int i) async {
    final changed = await editChallenge(context, _parts[i], fixedLength: true);
    if (changed == null || !mounted) return;
    setState(() {
      _parts = [..._parts]..[i] = changed;
      _on = [..._on]..[i] = true;
    });
  }

  Future<void> _change() async {
    final idea = _idea;
    if (idea == null) return;
    final changed = await editChallenge(context, idea);
    if (changed == null || !mounted) return;
    setState(() => _idea = changed);
    await _add();
  }

  Future<void> _close(String state) async {
    await ChallengeOffers.setState(widget.entryId, state);
    if (mounted) setState(() => _state = state);
  }

  Future<void> _note(double? value) async {
    final t = _running;
    if (t == null) return;
    var v = value;
    if (v == null && t.kind != TrackerKind.yesNo) {
      v = await askTrackerValue(context, t);
      if (v == null || v == clearedValue || !mounted) return;
    }
    await _repo.setValue(t.id, v ?? 1);
    await _close('noted');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (_state == 'added' && _added != null) {
      final t = _added!;
      return _Line(
        icon: Icons.flag_outlined,
        text: 'challenges.added'.tr(
          namedArgs: {
            'name': t.group ?? t.name,
            'date': _date(context, ChallengeProgress.end(t)),
          },
        ),
      );
    }
    if (_state == 'noted' && _runningGroup != null) {
      final parts = _runningGroup!;
      final p = ChallengeProgress.ofGroup(parts, {
        for (final t in parts) t.id: _repo.values(trackerId: t.id),
      }, clock.now());
      return _Line(
        icon: Icons.check_circle_outline,
        text: 'challenges.noted'.tr(
          namedArgs: {'day': '${p.day}', 'total': '${p.total}'},
        ),
      );
    }
    if (_state == 'noted' && _running != null) {
      final p = ChallengeProgress.of(
        _running!,
        _repo.values(trackerId: _running!.id),
        clock.now(),
      );
      return _Line(
        icon: Icons.check_circle_outline,
        text: 'challenges.noted'.tr(
          namedArgs: {'day': '${p.day}', 'total': '${p.total}'},
        ),
      );
    }
    if (_state != null) return const SizedBox.shrink();

    if (_runningGroup case final parts?) {
      return ChallengeTodayCard(
        entryId: widget.entryId,
        text: widget.text,
        parts: parts,
        onDone: _groupNamed ? () => _close('noted') : null,
      );
    }

    if (_running case final t?) {
      final String question;
      final List<Widget> buttons;
      if (t.kind == TrackerKind.yesNo) {
        question = 'challenges.kept_q'.tr(namedArgs: {'name': t.name});
        buttons = [
          FilledButton.tonal(
            onPressed: () => _note(1),
            child: Text('challenges.yes'.tr()),
          ),
          TextButton(
            onPressed: () => _close('dismissed'),
            child: Text('challenges.not_today'.tr()),
          ),
        ];
      } else if (_amount case final a?) {
        question = 'challenges.amount_q'.tr(
          namedArgs: {
            'name': t.name,
            'amount': trackerValueText(context, t, a),
          },
        );
        buttons = [
          FilledButton.tonal(
            onPressed: () => _note(a),
            child: Text('challenges.note'.tr()),
          ),
          TextButton(
            onPressed: () => _close('dismissed'),
            child: Text('challenges.not_now'.tr()),
          ),
        ];
      } else {
        question = 'challenges.ask_q'.tr(namedArgs: {'name': t.name});
        buttons = [
          FilledButton.tonal(
            onPressed: () => _note(null),
            child: Text('challenges.note_ask'.tr()),
          ),
          TextButton(
            onPressed: () => _close('dismissed'),
            child: Text('challenges.not_now'.tr()),
          ),
        ];
      }
      return _Box(icon: t.iconData, title: question, buttons: buttons);
    }

    if (_named case final c?) {
      final end = Days.add(Days.start(clock.now()), c.days - c.dayNow);
      return _Box(
        icon: Icons.flag_outlined,
        title: 'challenges.named_title'.tr(namedArgs: {'name': c.title}),
        lines: [
          challengeLength(context, c.days, end),
          if (c.dayNow > 1)
            'challenges.day_of'.tr(
              namedArgs: {'day': '${c.dayNow}', 'total': '${c.days}'},
            ),
          'challenges.tick_parts'.tr(),
        ],
        body: [
          for (var i = 0; i < _parts.length; i++)
            Row(
              children: [
                Checkbox(
                  value: _on[i],
                  onChanged: (v) =>
                      setState(() => _on = [..._on]..[i] = v ?? false),
                ),
                Expanded(
                  child: InkWell(
                    onTap: () => setState(() => _on = [..._on]..[i] = !_on[i]),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(
                        challengeWhat(
                          context,
                          name: _parts[i].name,
                          kind: _parts[i].kind,
                          target: _parts[i].target,
                          unit: _parts[i].unit,
                        ),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'challenges.change'.tr(),
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  onPressed: () => _changePart(i),
                ),
              ],
            ),
        ],
        buttons: [
          FilledButton.tonal(
            onPressed: _on.contains(true) ? _addNamed : null,
            child: Text('challenges.add'.tr()),
          ),
          TextButton(
            onPressed: () => _close('dismissed'),
            style: TextButton.styleFrom(
              foregroundColor: scheme.onSurfaceVariant,
            ),
            child: Text('challenges.not_now'.tr()),
          ),
        ],
      );
    }

    final idea = _idea;
    if (idea == null) return const SizedBox.shrink();
    final end = Days.add(Days.start(clock.now()), idea.days - 1);
    return _Box(
      icon: Icons.flag_outlined,
      title: 'challenges.offer_title'.tr(),
      lines: [
        challengeWhat(
          context,
          name: idea.name,
          kind: idea.kind,
          target: idea.target,
          unit: idea.unit,
        ),
        challengeLength(context, idea.days, end),
      ],
      buttons: [
        FilledButton.tonal(onPressed: _add, child: Text('challenges.add'.tr())),
        TextButton(onPressed: _change, child: Text('challenges.change'.tr())),
        TextButton(
          onPressed: () => _close('dismissed'),
          style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant),
          child: Text('challenges.not_now'.tr()),
        ),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: scheme.primary),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({
    required this.icon,
    required this.title,
    required this.buttons,
    this.lines = const [],
    this.body = const [],
  });

  final IconData icon;
  final String title;
  final List<String> lines;

  /// Under the lines: the parts of a named challenge.
  final List<Widget> body;
  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.sm,
        AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(icon, size: 20, color: scheme.primary),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    for (final l in lines) Text(l),
                  ],
                ),
              ),
            ],
          ),
          ...body,
          Wrap(
            spacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: buttons,
          ),
        ],
      ),
    );
  }
}

/// Home: each running challenge with its day, the run of kept days and
/// one tap for today; a finished one with how it went, until put away.
class ChallengesCard extends StatefulWidget {
  const ChallengesCard({super.key});

  @override
  State<ChallengesCard> createState() => _ChallengesCardState();
}

class _ChallengesCardState extends State<ChallengesCard> {
  HealthRepository? _health;

  @override
  void initState() {
    super.initState();
    _fillInSoon();
    // New workouts from the watch.
    if (getIt.isRegistered<HealthRepository>()) {
      _health = getIt<HealthRepository>()..updates.addListener(_fillInSoon);
    }
  }

  @override
  void dispose() {
    _health?.updates.removeListener(_fillInSoon);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!getIt.isRegistered<TrackerRepository>()) {
      return const SizedBox.shrink();
    }
    final repo = getIt<TrackerRepository>();
    return ValueListenableBuilder<int>(
      valueListenable: repo.changes,
      builder: (context, _, _) {
        final now = clock.now();
        bool show(Tracker t) =>
            !ChallengeProgress.isOver(t, now) ||
            (Days.between(ChallengeProgress.end(t), Days.start(now)) <= 7 &&
                !ChallengeOffers.summaryDone(t.id));
        // One row per challenge; the parts of a named one together, in the
        // place of its first part.
        final rows = <Widget>[];
        final groups = <String, List<Tracker>>{};
        for (final t in repo.challenges(now: now, includeOver: true)) {
          if (!show(t)) continue;
          if (t.group case final g?) {
            final key = '$g|${t.endDay}';
            if (!groups.containsKey(key)) {
              groups[key] = [];
              rows.add(_GroupRow(key: ValueKey(key), parts: groups[key]!));
            }
            groups[key]!.add(t);
          } else {
            rows.add(
              _ChallengeRow(
                progress: ChallengeProgress.of(
                  t,
                  repo.values(trackerId: t.id),
                  now,
                ),
              ),
            );
          }
        }
        if (rows.isEmpty) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        return Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.md),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.sm,
                AppSpacing.sm,
                AppSpacing.sm,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.flag_outlined, color: scheme.primary),
                      const SizedBox(width: AppSpacing.sm),
                      Text(
                        'challenges.card_title'.tr(),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  ...rows,
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ChallengeRow extends StatelessWidget {
  const _ChallengeRow({required this.progress});

  final ChallengeProgress progress;

  @override
  Widget build(BuildContext context) {
    final p = progress;
    final t = p.tracker;
    final scheme = Theme.of(context).colorScheme;
    final repo = getIt<TrackerRepository>();
    void open() => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => TrackerPage(trackerId: t.id)),
    );
    if (p.over) {
      return Padding(
        padding: const EdgeInsets.only(top: AppSpacing.sm),
        child: Row(
          children: [
            Icon(t.iconData, color: scheme.onSurfaceVariant),
            const SizedBox(width: AppSpacing.sm + 4),
            Expanded(
              child: InkWell(
                onTap: open,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(t.name),
                    Text(
                      'challenges.finished'.tr(
                        namedArgs: {'kept': '${p.kept}', 'total': '${p.total}'},
                      ),
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ),
            TextButton(
              onPressed: () async {
                await ChallengeOffers.putSummaryAway(t.id);
                repo.changes.value++;
              },
              child: Text('challenges.put_away'.tr()),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TrackerRow(
            tracker: t,
            value: repo.valueOn(t.id),
            onChanged: () {},
            onOpen: open,
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 36),
            child: _Progress(progress: p, goal: _goal(context, t)),
          ),
        ],
      ),
    );
  }
}

/// "Day 4 of 75 · 3 days in a row" and a bar of the days kept.
class _Progress extends StatelessWidget {
  const _Progress({required this.progress, this.goal});

  final ChallengeProgress progress;
  final String? goal;

  @override
  Widget build(BuildContext context) {
    final p = progress;
    final scheme = Theme.of(context).colorScheme;
    final details = [
      'challenges.day_of'.tr(
        namedArgs: {'day': '${p.day}', 'total': '${p.total}'},
      ),
      if (p.streak >= 2)
        'challenges.in_a_row'.tr(namedArgs: {'n': '${p.streak}'}),
      ?goal,
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          details,
          style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: AppSpacing.xs),
        Semantics(
          label: 'challenges.kept_days'.tr(
            namedArgs: {'kept': '${p.kept}', 'day': '${p.day}'},
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: p.kept / p.total,
              minHeight: 6,
            ),
          ),
        ),
      ],
    );
  }
}

/// "goal 90 min · from your exercise", "from your entries".
String? _goal(BuildContext context, Tracker t) {
  final goal = t.target;
  final parts = [
    if (goal != null && t.kind != TrackerKind.yesNo)
      'challenges.goal_short'.tr(
        namedArgs: {
          'goal': [
            TrackerSummary.number(goal, context.locale.toString()),
            if (t.unit.isNotEmpty) t.unit,
          ].join(' '),
        },
      ),
    if (t.auto case final a?) 'challenges.from_${a.name}'.tr(),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// A named challenge on Home: its title and day, one tap per part for
/// today, and a day counted as kept when every part was.
class _GroupRow extends StatelessWidget {
  const _GroupRow({super.key, required this.parts});

  final List<Tracker> parts;

  @override
  Widget build(BuildContext context) {
    final repo = getIt<TrackerRepository>();
    final scheme = Theme.of(context).colorScheme;
    final p = ChallengeProgress.ofGroup(parts, {
      for (final t in parts) t.id: repo.values(trackerId: t.id),
    }, clock.now());
    final title = parts.first.group!;
    void open(Tracker t) => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => TrackerPage(trackerId: t.id)),
    );
    if (p.over) {
      return Padding(
        padding: const EdgeInsets.only(top: AppSpacing.sm),
        child: Row(
          children: [
            Icon(Icons.flag_outlined, color: scheme.onSurfaceVariant),
            const SizedBox(width: AppSpacing.sm + 4),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title),
                  Text(
                    'challenges.finished_group'.tr(
                      namedArgs: {'kept': '${p.kept}', 'total': '${p.total}'},
                    ),
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () async {
                for (final t in parts) {
                  await ChallengeOffers.putSummaryAway(t.id);
                }
                repo.changes.value++;
              },
              child: Text('challenges.put_away'.tr()),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          _Progress(progress: p),
          for (final t in parts) ...[
            TrackerRow(
              tracker: t,
              value: repo.valueOn(t.id),
              onChanged: () {},
              onOpen: () => open(t),
            ),
            if (_goal(context, t) case final g?)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 36),
                child: Text(
                  g,
                  style: TextStyle(
                    fontSize: 13,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
