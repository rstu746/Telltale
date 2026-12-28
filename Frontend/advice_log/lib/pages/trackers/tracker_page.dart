import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/pages/trackers/tracker_widgets.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/tracker_stats.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/empty_state.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// One tracker: today, the last 30 days in a line, and every day noted,
/// to change or delete. The tracker itself can be renamed or deleted.
class TrackerPage extends StatefulWidget {
  const TrackerPage({super.key, required this.trackerId});

  final String trackerId;

  @override
  State<TrackerPage> createState() => _TrackerPageState();
}

class _TrackerPageState extends State<TrackerPage> {
  TrackerRepository get _repo => getIt<TrackerRepository>();

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _edit(Tracker t) async {
    final changed = await showModalBottomSheet<Tracker>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => TrackerEditor(tracker: t),
    );
    if (changed == null) return;
    await _repo.save(changed);
    _refresh();
  }

  Future<void> _delete(Tracker t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('trackers.delete_title'.tr(namedArgs: {'name': t.name})),
        content: Text('trackers.delete_body'.tr()),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('common.cancel'.tr()),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text('common.delete'.tr()),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _repo.delete(t.id);
    if (mounted) Navigator.of(context).pop();
  }

  /// Changes (or clears) what was noted on [day].
  Future<void> _change(Tracker t, DateTime day, double? current) async {
    if (t.kind == TrackerKind.yesNo) {
      await _repo.setValue(t.id, (current ?? 0) > 0 ? null : 1, day: day);
      _refresh();
      return;
    }
    final v = await askTrackerValue(context, t, current: current);
    if (v == null) return;
    await _repo.setValue(
      t.id,
      v == clearedValue || (t.kind == TrackerKind.count && v == 0) ? null : v,
      day: day,
    );
    _refresh();
  }

  Future<void> _addDay(Tracker t) async {
    final now = clock.now();
    final day = await showDatePicker(
      context: context,
      firstDate: Days.start(t.added).isBefore(DateTime(2020))
          ? Days.start(t.added)
          : DateTime(2020),
      lastDate: now,
      initialDate: Days.add(now, -1),
    );
    if (day == null || !mounted) return;
    await _change(t, day, _repo.valueOn(t.id, day: day));
  }

  @override
  Widget build(BuildContext context) {
    final t = _repo.byId(widget.trackerId);
    if (t == null) {
      return Scaffold(appBar: AppBar());
    }
    final scheme = Theme.of(context).colorScheme;
    final now = clock.now();
    final history = _repo.values(trackerId: t.id).reversed.toList();
    final month = TrackerSummary.of(
      t,
      history,
      from: Days.add(now, -29),
      to: now,
      today: now,
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(t.name),
        actions: [
          IconButton(
            tooltip: 'common.edit'.tr(),
            onPressed: () => _edit(t),
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            tooltip: 'trackers.delete'.tr(),
            onPressed: () => _delete(t),
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(t.iconData, color: scheme.primary),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          'common.today'.tr(),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      TrackerControl(
                        tracker: t,
                        value: _repo.valueOn(t.id),
                        onChanged: _refresh,
                      ),
                    ],
                  ),
                  if (month != null) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      'trackers.last_30'.tr(
                        namedArgs: {
                          'summary': month.describe(
                            (k, {args}) => k.tr(namedArgs: args),
                            locale: context.locale.toString(),
                          ),
                        },
                      ),
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
          ),
          SectionHeader(
            title: 'trackers.history'.tr(),
            action: TextButton.icon(
              onPressed: () => _addDay(t),
              icon: const Icon(Icons.add, size: 18),
              label: Text('trackers.add_day'.tr()),
            ),
          ),
          if (history.isEmpty)
            Text(
              'trackers.history_empty'.tr(),
              style: TextStyle(color: scheme.onSurfaceVariant),
            )
          else
            Card(
              child: Column(
                children: [
                  for (final v in history)
                    ListTile(
                      title: Text(
                        DateFormat(
                          'EEE d MMM yyyy',
                          context.locale.toString(),
                        ).format(v.date),
                      ),
                      subtitle: Text(trackerValueText(context, t, v.value)),
                      // A yes is cleared with the bin, not by a tap.
                      onTap: t.kind == TrackerKind.yesNo
                          ? null
                          : () => _change(t, v.date, v.value),
                      trailing: IconButton(
                        tooltip: 'common.delete'.tr(),
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          await _repo.setValue(t.id, null, day: v.date);
                          _refresh();
                        },
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
