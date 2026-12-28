import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/pages/trackers/tracker_page.dart';
import 'package:advice_log/pages/trackers/tracker_widgets.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/challenges/challenge_progress.dart';
import 'package:advice_log/theme.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// A row per own tracker with one tap to note today (− and +, a switch, or
/// a score), in the Write sheet and under Me. Without trackers, under Me,
/// an invitation to make one.
class TodayTrackersCard extends StatefulWidget {
  const TodayTrackersCard({super.key, this.invite = true});

  /// Without trackers: the invitation to make one (Me), or nothing (the
  /// Write sheet).
  final bool invite;

  @override
  State<TodayTrackersCard> createState() => _TodayTrackersCardState();
}

class _TodayTrackersCardState extends State<TodayTrackersCard> {
  TrackerRepository get _repo => getIt<TrackerRepository>();

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _add() async {
    if (await addTracker(context) != null) _refresh();
  }

  Future<void> _open(Tracker t) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => TrackerPage(trackerId: t.id)),
    );
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    if (!getIt.isRegistered<TrackerRepository>()) {
      return const SizedBox.shrink();
    }
    // Finished challenges stay in their history, not in today's list.
    final now = clock.now();
    final trackers = [
      for (final t in _repo.all())
        if (!ChallengeProgress.isOver(t, now)) t,
    ];
    final scheme = Theme.of(context).colorScheme;
    if (trackers.isEmpty) {
      if (!widget.invite) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.md),
        child: Card(
          child: ListTile(
            contentPadding: const EdgeInsetsDirectional.only(
              start: AppSpacing.md,
              end: AppSpacing.xs,
            ),
            leading: Icon(Icons.checklist, color: scheme.primary),
            title: Text(
              'trackers.invite_title'.tr(),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text('trackers.invite_body'.tr()),
            onTap: _add,
            trailing: const Icon(Icons.add),
          ),
        ),
      );
    }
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
                  Icon(Icons.checklist, color: scheme.primary),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'trackers.today'.tr(),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        TextButton.icon(
                          onPressed: _add,
                          icon: const Icon(Icons.add, size: 18),
                          label: Text('trackers.add'.tr()),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              for (final t in trackers)
                TrackerRow(
                  tracker: t,
                  value: _repo.valueOn(t.id),
                  onChanged: _refresh,
                  onOpen: () => _open(t),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A tracker's icon and name (tap for its history) and today's control.
class TrackerRow extends StatelessWidget {
  const TrackerRow({
    super.key,
    required this.tracker,
    required this.value,
    required this.onChanged,
    required this.onOpen,
  });

  final Tracker tracker;
  final double? value;
  final VoidCallback onChanged;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = InkWell(
      borderRadius: BorderRadius.circular(AppRadius.sm),
      onTap: onOpen,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Icon(tracker.iconData, color: scheme.onSurfaceVariant),
            const SizedBox(width: AppSpacing.sm + 4),
            Flexible(child: Text(tracker.name)),
          ],
        ),
      ),
    );
    final control = TrackerControl(
      tracker: tracker,
      value: value,
      onChanged: onChanged,
    );
    // Large text: the control under the name, so the name never breaks
    // mid-word.
    if (MediaQuery.textScalerOf(context).scale(10) > 15) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          name,
          Align(alignment: AlignmentDirectional.centerEnd, child: control),
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: name),
        control,
      ],
    );
  }
}
