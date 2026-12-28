import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/pages/plus/plus_page.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/tracker_stats.dart';
import 'package:advice_log/theme.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// [value] of [t] as the app shows it: "3", "Yes", "6/10", "6.1 kg".
String trackerValueText(BuildContext context, Tracker t, double value) {
  final n = TrackerSummary.number(value, context.locale.toString());
  return switch (t.kind) {
    TrackerKind.count => n,
    TrackerKind.yesNo => value > 0 ? 'trackers.yes'.tr() : 'trackers.no'.tr(),
    TrackerKind.score => '$n/10',
    TrackerKind.number => t.unit.isEmpty ? n : '$n ${t.unit}',
  };
}

/// Makes a new tracker (with a plan or the trial: it is for new entries).
/// Returns the tracker, or null when nothing was made.
Future<Tracker?> addTracker(BuildContext context) async {
  if (!await ensureCanLog(context, reason: 'trackers.reason')) return null;
  if (!context.mounted) return null;
  final made = await showModalBottomSheet<Tracker>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const TrackerEditor(),
  );
  if (made != null) await getIt<TrackerRepository>().save(made);
  return made;
}

/// Asks for a score or a number (or a count, from the history); null when
/// cancelled. [clear] is returned as -1 when the user clears the day.
Future<double?> askTrackerValue(
  BuildContext context,
  Tracker t, {
  double? current,
}) {
  if (t.kind == TrackerKind.score) {
    return showModalBottomSheet<double>(
      context: context,
      showDragHandle: true,
      builder: (_) => _ScorePicker(tracker: t, current: current),
    );
  }
  return showDialog<double>(
    context: context,
    builder: (_) => _NumberDialog(tracker: t, current: current),
  );
}

/// The value meaning "clear this day" from [askTrackerValue].
const double clearedValue = -1;

/// One tap to note today's value of a tracker: − and + for a count, a
/// switch for yes/no, a button that asks for a score or a number.
class TrackerControl extends StatelessWidget {
  const TrackerControl({
    super.key,
    required this.tracker,
    required this.value,
    required this.onChanged,
    this.day,
  });

  final Tracker tracker;
  final double? value;
  final VoidCallback onChanged;

  /// The day it notes (today).
  final DateTime? day;

  TrackerRepository get _repo => getIt<TrackerRepository>();

  @override
  Widget build(BuildContext context) {
    final t = tracker;
    switch (t.kind) {
      case TrackerKind.count:
        final n = (value ?? 0).round();
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'trackers.less'.tr(namedArgs: {'name': t.name}),
              onPressed: n == 0
                  ? null
                  : () async {
                      await _repo.addCount(t, -1, day: day);
                      onChanged();
                    },
              icon: const Icon(Icons.remove_circle_outline),
            ),
            Semantics(
              label: 'trackers.count_semantics'.tr(
                namedArgs: {'name': t.name, 'n': '$n'},
              ),
              excludeSemantics: true,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 24),
                child: Text(
                  '$n',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'trackers.more'.tr(namedArgs: {'name': t.name}),
              onPressed: () async {
                await _repo.addCount(t, 1, day: day);
                HapticFeedback.selectionClick();
                onChanged();
              },
              icon: const Icon(Icons.add_circle_outline),
            ),
          ],
        );
      case TrackerKind.yesNo:
        return Semantics(
          label: t.name,
          child: Switch(
            value: (value ?? 0) > 0,
            onChanged: (_) async {
              await _repo.toggle(t, day: day);
              onChanged();
            },
          ),
        );
      case TrackerKind.score || TrackerKind.number:
        return OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48)),
          onPressed: () async {
            final v = await askTrackerValue(context, t, current: value);
            if (v == null) return;
            await _repo.setValue(t.id, v == clearedValue ? null : v, day: day);
            onChanged();
          },
          child: Text(
            value == null
                ? 'trackers.note'.tr()
                : trackerValueText(context, t, value!),
          ),
        );
    }
  }
}

/// 0 to 10, each a 48 pt button.
class _ScorePicker extends StatelessWidget {
  const _ScorePicker({required this.tracker, this.current});

  final Tracker tracker;
  final double? current;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          AppSpacing.md,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tracker.name, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 2),
            Text(
              'trackers.score_hint'.tr(),
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (var i = 0; i <= 10; i++)
                  SizedBox(
                    width: 52,
                    height: 52,
                    child: current?.round() == i
                        ? FilledButton(
                            style: FilledButton.styleFrom(
                              padding: EdgeInsets.zero,
                            ),
                            onPressed: () =>
                                Navigator.of(context).pop(i.toDouble()),
                            child: Text('$i'),
                          )
                        : OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              padding: EdgeInsets.zero,
                            ),
                            onPressed: () =>
                                Navigator.of(context).pop(i.toDouble()),
                            child: Text('$i'),
                          ),
                  ),
              ],
            ),
            if (current != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(clearedValue),
                  child: Text('trackers.clear'.tr()),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A number (or a count) typed in.
class _NumberDialog extends StatefulWidget {
  const _NumberDialog({required this.tracker, this.current});

  final Tracker tracker;
  final double? current;

  @override
  State<_NumberDialog> createState() => _NumberDialogState();
}

class _NumberDialogState extends State<_NumberDialog> {
  late final TextEditingController _text = TextEditingController(
    text: widget.current == null
        ? ''
        : TrackerSummary.number(widget.current!, null).replaceAll(',', ''),
  );

  double? get _value {
    final v = double.tryParse(_text.text.trim().replaceAll(',', '.'));
    if (v == null || v < 0 || v > 100000) return null;
    if (widget.tracker.kind == TrackerKind.count) {
      return v == v.roundToDouble() && v <= TrackerRepository.maxCount
          ? v
          : null;
    }
    return v;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.tracker;
    return AlertDialog(
      title: Text(t.name),
      content: TextField(
        controller: _text,
        autofocus: true,
        keyboardType: TextInputType.numberWithOptions(
          decimal: t.kind == TrackerKind.number,
        ),
        decoration: InputDecoration(
          suffixText: t.kind == TrackerKind.number && t.unit.isNotEmpty
              ? t.unit
              : null,
        ),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) {
          if (_value != null) Navigator.of(context).pop(_value);
        },
      ),
      actions: [
        if (widget.current != null)
          TextButton(
            onPressed: () => Navigator.of(context).pop(clearedValue),
            child: Text('trackers.clear'.tr()),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('common.cancel'.tr()),
        ),
        TextButton(
          onPressed: _value == null
              ? null
              : () => Navigator.of(context).pop(_value),
          child: Text('common.save'.tr()),
        ),
      ],
    );
  }
}

/// Makes a tracker (from a ready-made one or your own) or changes one.
class TrackerEditor extends StatefulWidget {
  const TrackerEditor({super.key, this.tracker});

  /// The one to change; null makes a new one.
  final Tracker? tracker;

  @override
  State<TrackerEditor> createState() => _TrackerEditorState();
}

class _TrackerEditorState extends State<TrackerEditor> {
  late final TextEditingController _name = TextEditingController(
    text: widget.tracker?.name ?? '',
  );
  late final TextEditingController _unit = TextEditingController(
    text: widget.tracker?.unit ?? '',
  );
  late TrackerKind _kind = widget.tracker?.kind ?? TrackerKind.count;
  late String _icon = widget.tracker?.icon ?? 'star';

  bool get _isNew => widget.tracker == null;

  @override
  void dispose() {
    _name.dispose();
    _unit.dispose();
    super.dispose();
  }

  void _usePreset(TrackerPreset p) => setState(() {
    _name.text = p.nameKey.tr();
    _kind = p.kind;
    _icon = p.icon;
  });

  void _save() {
    final name = _name.text.trim();
    final unit = _kind == TrackerKind.number ? _unit.text.trim() : '';
    Navigator.of(context).pop(
      widget.tracker?.copyWith(
            name: name,
            kind: _kind,
            icon: _icon,
            unit: unit,
          ) ??
          Tracker(
            id: TrackerRepository.newId(),
            name: name,
            kind: _kind,
            icon: _icon,
            unit: unit,
            added: clock.now(),
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reading = TrackerRepository.readingFor(_name.text);
    final canSave = _name.text.trim().isNotEmpty && reading == null;
    final taken = {
      for (final t in getIt<TrackerRepository>().all()) t.name.toLowerCase(),
    };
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
                (_isNew ? 'trackers.new_title' : 'trackers.edit_title').tr(),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (_isNew) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'trackers.presets'.tr(),
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: AppSpacing.sm),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    for (final p in TrackerPreset.all)
                      if (!taken.contains(p.nameKey.tr().toLowerCase()))
                        ChoiceChip(
                          avatar: Icon(TrackerIcons.of(p.icon), size: 18),
                          label: Text(p.nameKey.tr()),
                          selected: _name.text == p.nameKey.tr(),
                          onSelected: (_) => _usePreset(p),
                        ),
                  ],
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _name,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: 'trackers.name'.tr(),
                  hintText: 'trackers.name_hint'.tr(),
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (reading != null)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline, color: scheme.primary),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          'trackers.already_reading'.tr(
                            namedArgs: {
                              'kind': 'readings.kind_${reading.name}'.tr(),
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              // The kind is set once: the values noted mean something else
              // in another kind.
              if (_isNew) ...[
                const SizedBox(height: AppSpacing.md),
                Text(
                  'trackers.kind'.tr(),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                RadioGroup<TrackerKind>(
                  groupValue: _kind,
                  onChanged: (k) => setState(() => _kind = k ?? _kind),
                  child: Column(
                    children: [
                      for (final k in TrackerKind.values)
                        RadioListTile<TrackerKind>(
                          contentPadding: EdgeInsets.zero,
                          value: k,
                          title: Text('trackers.kind_${k.name}'.tr()),
                          subtitle: Text('trackers.kind_${k.name}_body'.tr()),
                        ),
                    ],
                  ),
                ),
              ],
              if (_kind == TrackerKind.number) ...[
                TextField(
                  controller: _unit,
                  decoration: InputDecoration(
                    labelText: 'trackers.unit'.tr(),
                    hintText: 'trackers.unit_hint'.tr(),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'trackers.readings_note'.tr(),
                  style: TextStyle(
                    fontSize: 13,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              Text(
                'trackers.icon'.tr(),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xs,
                children: [
                  for (final e in TrackerIcons.all.entries)
                    IconButton(
                      tooltip: 'trackers.icon_${e.key}'.tr(),
                      isSelected: _icon == e.key,
                      style: IconButton.styleFrom(
                        backgroundColor: _icon == e.key
                            ? scheme.primaryContainer
                            : null,
                      ),
                      onPressed: () => setState(() => _icon = e.key),
                      icon: Icon(e.value),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.lg),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: canSave ? _save : null,
                child: Text('common.save'.tr()),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
