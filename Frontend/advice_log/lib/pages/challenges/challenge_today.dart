part of 'challenge_widgets.dart';

/// Under an entry, while a named challenge runs: which day it is, how much
/// is done today, and a question for each part the entry talks about ("read
/// my book, drank lots of water"). Parts the app fills in itself (the diary
/// entry, exercise) are shown, not asked. Only a tap notes an answer.
class ChallengeTodayCard extends StatefulWidget {
  const ChallengeTodayCard({
    super.key,
    required this.entryId,
    required this.text,
    required this.parts,
    this.onDone,
  });

  final String entryId;
  final String text;
  final List<Tracker> parts;

  /// The entry names the challenge: every part is shown at once, with a
  /// "Done" button.
  final VoidCallback? onDone;

  @override
  State<ChallengeTodayCard> createState() => _ChallengeTodayCardState();
}

class _ChallengeTodayCardState extends State<ChallengeTodayCard> {
  TrackerRepository get _repo => getIt<TrackerRepository>();
  late bool _all = widget.onDone != null;

  bool get _healthConnected =>
      getIt.isRegistered<HealthRepository>() &&
      getIt<HealthRepository>().isConnected;

  Future<void> _note(Tracker t, double value) async {
    await _repo.setValue(t.id, value);
  }

  Future<void> _enter(Tracker t) async {
    final v = await askTrackerValue(context, t);
    if (v == null || v == clearedValue || !mounted) return;
    await _note(t, v);
  }

  Future<void> _skip(Tracker t) async {
    await ChallengeOffers.skip(widget.entryId, t.id);
    if (mounted) setState(() {});
  }

  /// The parts to ask about: in the entry, and not known or put away yet.
  List<Tracker> _asks() {
    final skipped = ChallengeOffers.skipped(widget.entryId);
    return [
      for (final t in ChallengeFinder.allMentioned(widget.parts, widget.text))
        if (_repo.valueOn(t.id) == null &&
            !skipped.contains(t.id) &&
            // The watch tells how long it was, maybe a little later.
            !(t.auto == TrackerAuto.exercise && _healthConnected))
          t,
    ];
  }

  Widget _question(Tracker t) {
    final goal = t.target == null
        ? null
        : trackerValueText(context, t, t.target!);
    final amount = ChallengeFinder.amountFor(t, widget.text);
    Widget yes(String label, double value) => FilledButton.tonal(
      onPressed: () => _note(t, value),
      child: Text(label),
    );
    final other = TextButton(
      onPressed: () => _enter(t),
      child: Text('challenges.other_amount'.tr()),
    );
    final ask = ChallengeFinder.askFor(t);
    final String question;
    final List<Widget> buttons;
    if (amount != null) {
      question = 'challenges.amount_q'.tr(
        namedArgs: {
          'name': t.name,
          'amount': trackerValueText(context, t, amount),
        },
      );
      buttons = [yes('challenges.note'.tr(), amount), other];
    } else {
      switch (ask) {
        case ChallengeAsk.kept || ChallengeAsk.eating:
          question = ask == ChallengeAsk.eating
              ? 'challenges.ask_eating'.tr()
              : 'challenges.kept_q'.tr(namedArgs: {'name': t.name});
          buttons = [yes('challenges.yes'.tr(), 1)];
        case ChallengeAsk.litres:
          question = 'challenges.ask_litres'.tr();
          final steps = {1.0, 2.0, ?t.target}.toList()..sort();
          buttons = [
            for (final l in steps) yes(trackerValueText(context, t, l), l),
            other,
          ];
        case ChallengeAsk.pages || ChallengeAsk.goal:
          question = ask == ChallengeAsk.pages
              ? 'challenges.ask_pages'.tr(namedArgs: {'goal': goal!})
              : 'challenges.ask_goal'.tr(
                  namedArgs: {'goal': goal!, 'name': t.name},
                );
          buttons = [yes('challenges.yes'.tr(), t.target!), other];
        case ChallengeAsk.minutes || ChallengeAsk.amount:
          question = ask == ChallengeAsk.minutes
              ? 'challenges.ask_minutes'.tr()
              : 'challenges.ask_q'.tr(namedArgs: {'name': t.name});
          buttons = [
            FilledButton.tonal(
              onPressed: () => _enter(t),
              child: Text('challenges.note_ask'.tr()),
            ),
          ];
      }
    }
    return Padding(
      key: ValueKey('ask|${t.id}'),
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(question),
          Wrap(
            spacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ...buttons,
              TextButton(
                onPressed: () => _skip(t),
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(
                    context,
                  ).colorScheme.onSurfaceVariant,
                ),
                child: Text('challenges.not_today'.tr()),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// "Diary entry: done" and "Exercise: 30 of 90 min", for what the app
  /// filled in.
  List<String> _known() => [
    for (final t in widget.parts)
      if (t.auto == TrackerAuto.entry && (_repo.valueOn(t.id) ?? 0) > 0)
        'challenges.part_done'.tr(namedArgs: {'name': t.name})
      else if (t.auto == TrackerAuto.exercise)
        if (_repo.valueOn(t.id) case final v?)
          'challenges.part_so_far'.tr(
            namedArgs: {
              'name': t.name,
              'amount': TrackerSummary.number(v, context.locale.toString()),
              'goal': trackerValueText(context, t, t.target ?? v),
            },
          )
        else if (_healthConnected &&
            ChallengeFinder.allMentioned([t], widget.text).isNotEmpty)
          'challenges.part_waiting'.tr(namedArgs: {'name': t.name}),
  ];

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: _repo.changes,
    builder: (context, _, _) {
      final parts = widget.parts;
      final p = ChallengeProgress.ofGroup(parts, {
        for (final t in parts) t.id: _repo.values(trackerId: t.id),
      }, clock.now());
      final done = parts
          .where((t) => ChallengeProgress.keeps(t, _repo.valueOn(t.id)))
          .length;
      final asks = _all ? const <Tracker>[] : _asks();
      return _Box(
        icon: Icons.flag_outlined,
        title: 'challenges.group_today'.tr(
          namedArgs: {'name': parts.first.group!},
        ),
        lines: [
          [
            'challenges.day_of'.tr(
              namedArgs: {'day': '${p.day}', 'total': '${p.total}'},
            ),
            done == parts.length
                ? 'challenges.all_done'.tr()
                : 'challenges.done_today'.tr(
                    namedArgs: {'n': '$done', 'total': '${parts.length}'},
                  ),
          ].join(' · '),
          if (!_all) ..._known(),
        ],
        body: [
          for (final t in asks) _question(t),
          if (_all)
            for (final t in parts)
              TrackerRow(
                tracker: t,
                value: _repo.valueOn(t.id),
                onChanged: () {},
                onOpen: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => TrackerPage(trackerId: t.id),
                  ),
                ),
              ),
        ],
        buttons: [
          if (widget.onDone case final done?)
            FilledButton.tonal(
              onPressed: done,
              child: Text('challenges.put_away'.tr()),
            )
          else
            TextButton(
              onPressed: () => setState(() => _all = !_all),
              child: Text(
                (_all ? 'challenges.show_less' : 'challenges.show_all').tr(),
              ),
            ),
        ],
      );
    },
  );
}
