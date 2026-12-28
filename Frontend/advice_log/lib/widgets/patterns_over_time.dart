import 'package:advice_log/pages/plus/plus_page.dart';
import 'package:advice_log/services/access.dart';
import 'package:advice_log/services/patterns/day_table.dart';
import 'package:advice_log/services/patterns/pattern_engine.dart';
import 'package:advice_log/services/patterns/pattern_finder.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// What the pattern finder found over the last year: what passed every
/// check, early signs, and the user's own hunches with their counts.
class PatternsOverTime extends StatelessWidget {
  const PatternsOverTime({
    super.key,
    required this.run,
    required this.onAddHunch,
    required this.onRemoveHunch,
    this.complaint,
  });

  /// The finder's last run; null while it counts.
  final PatternRun? run;

  /// Only links with this complaint key (all with null).
  final String? complaint;
  final void Function(Hunch hunch) onAddHunch;
  final void Function(Hunch hunch) onRemoveHunch;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final run = this.run;
    final small = TextStyle(color: scheme.onSurfaceVariant, fontSize: 13);
    final children = <Widget>[
      Row(
        children: [
          Icon(Icons.timeline, size: 20, color: scheme.primary),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              'finder.title'.tr(),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      const SizedBox(height: AppSpacing.xs),
      Text('finder.looks_back'.tr(), style: small),
      const SizedBox(height: AppSpacing.sm),
    ];
    // Without a plan or the trial: what was written stays readable;
    // patterns over time need a plan.
    if (!Access.has) {
      children.addAll([
        Text('plans.patterns_need_plan'.tr()),
        const SizedBox(height: AppSpacing.xs),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => showPlus(context),
            child: Text('plans.see_plans'.tr()),
          ),
        ),
      ]);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      );
    }
    if (run == null) {
      children.add(
        Row(
          children: [
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: Text('finder.counting'.tr())),
          ],
        ),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      );
    }
    final words = run.words;
    final report = run.report;
    final patterns = run.patterns(complaint: complaint);
    final early = run.earlySigns(complaint: complaint);
    if (!report.enoughData) {
      children.add(Text(words.notEnough(report)));
    } else {
      for (final f in patterns) {
        children.add(
          _FindingTile(
            label: 'finder.pattern_label'.tr(),
            icon: Icons.verified_outlined,
            text: words.sentence(f),
            days: words.days(f),
          ),
        );
      }
      if (patterns.isEmpty) children.add(Text(words.none));
    }
    if (early.isNotEmpty) {
      children.add(const SizedBox(height: AppSpacing.sm));
      for (final f in early) {
        children.add(
          _FindingTile(
            label: 'finder.early_label'.tr(),
            icon: Icons.visibility_outlined,
            text: words.sentence(f),
            days: words.days(f),
          ),
        );
      }
      children.add(Text('finder.early_note'.tr(), style: small));
    }

    // The user's own hunches, counted on their own.
    children.addAll([
      const SizedBox(height: AppSpacing.md),
      Text(
        'finder.hunches_title'.tr(),
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: AppSpacing.xs),
      Text('finder.hunch_explain'.tr(), style: small),
      const SizedBox(height: AppSpacing.xs),
    ]);
    for (final f in report.hunches) {
      final c = f.count;
      final hunch = Hunch(c.exposure.id, c.outcome.id, c.lag);
      children.add(
        _FindingTile(
          label: f.level == FindingLevel.pattern
              ? 'finder.pattern_label'.tr()
              : 'finder.hunch_label'.tr(),
          icon: f.level == FindingLevel.pattern
              ? Icons.verified_outlined
              : Icons.lightbulb_outline,
          text: words.hunchProgress(f),
          days: c.exposed == 0 ? null : words.days(f),
          onRemove: () => onRemoveHunch(hunch),
        ),
      );
    }
    final full = report.hunches.length >= Hunches.max;
    children.add(
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: full || report.features.isEmpty
              ? null
              : () => _pickHunch(context, run),
          icon: const Icon(Icons.add),
          label: Text(
            full ? 'finder.hunch_full'.tr() : 'finder.track_hunch'.tr(),
          ),
        ),
      ),
    );
    children.addAll([
      const SizedBox(height: AppSpacing.sm),
      Text(
        'finder.note'.tr(),
        style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
      ),
    ]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  Future<void> _pickHunch(BuildContext context, PatternRun run) async {
    final hunch = await showDialog<Hunch>(
      context: context,
      builder: (_) => _HunchDialog(run: run),
    );
    if (hunch != null) onAddHunch(hunch);
  }
}

/// One finding: what kind it is, the sentence, and the days behind it.
class _FindingTile extends StatefulWidget {
  const _FindingTile({
    required this.label,
    required this.icon,
    required this.text,
    this.days,
    this.onRemove,
  });

  final String label;
  final IconData icon;
  final String text;
  final String? days;
  final VoidCallback? onRemove;

  @override
  State<_FindingTile> createState() => _FindingTileState();
}

class _FindingTileState extends State<_FindingTile> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(widget.icon, size: 16, color: scheme.primary),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  widget.label,
                  style: TextStyle(
                    color: scheme.primary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (widget.onRemove != null)
                IconButton(
                  tooltip: 'finder.hunch_remove'.tr(),
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: widget.onRemove,
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(widget.text),
          if (widget.days case final days? when days.isNotEmpty) ...[
            TextButton(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(44, 44),
                alignment: Alignment.centerLeft,
              ),
              onPressed: () => setState(() => _open = !_open),
              child: Text(
                (_open ? 'finder.hide_days' : 'finder.see_days').tr(),
              ),
            ),
            if (_open)
              Text(
                days,
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
              ),
          ],
        ],
      ),
    );
  }
}

/// Picks what comes first, what may follow, and when.
class _HunchDialog extends StatefulWidget {
  const _HunchDialog({required this.run});

  final PatternRun run;

  @override
  State<_HunchDialog> createState() => _HunchDialogState();
}

class _HunchDialogState extends State<_HunchDialog> {
  Feature? _first;
  Feature? _then;
  Lag _when = Lag.nextDay;

  static String _capital(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  @override
  Widget build(BuildContext context) {
    final words = widget.run.words;
    final features = widget.run.report.features;
    final firsts = [
      for (final f in features)
        if (f.exposure) (f: f, label: _capital(words.exposureDays(f))),
    ]..sort((a, b) => a.label.compareTo(b.label));
    final thens = [
      for (final f in features)
        if (f.outcome && f.id != _first?.id)
          (f: f, label: _capital(words.outcome(f))),
    ]..sort((a, b) => a.label.compareTo(b.label));
    final first = _first, then = _then;
    return AlertDialog(
      title: Text('finder.track_hunch'.tr()),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('finder.hunch_explain'.tr()),
            const SizedBox(height: AppSpacing.md),
            DropdownButtonFormField<Feature>(
              isExpanded: true,
              initialValue: first,
              decoration: InputDecoration(labelText: 'finder.hunch_first'.tr()),
              items: [
                for (final x in firsts)
                  DropdownMenuItem(
                    value: x.f,
                    child: Text(x.label, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (f) => setState(() {
                _first = f;
                if (_then?.id == f?.id) _then = null;
              }),
            ),
            const SizedBox(height: AppSpacing.sm),
            DropdownButtonFormField<Feature>(
              key: ValueKey(_first?.id),
              isExpanded: true,
              initialValue: then,
              decoration: InputDecoration(labelText: 'finder.hunch_then'.tr()),
              items: [
                for (final x in thens)
                  DropdownMenuItem(
                    value: x.f,
                    child: Text(x.label, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (f) => setState(() => _then = f),
            ),
            const SizedBox(height: AppSpacing.sm),
            DropdownButtonFormField<Lag>(
              isExpanded: true,
              initialValue: _when,
              decoration: InputDecoration(labelText: 'finder.hunch_when'.tr()),
              items: [
                for (final l in Lag.values)
                  DropdownMenuItem(
                    value: l,
                    child: Text(
                      switch (l) {
                        Lag.sameDay => 'finder.when_same',
                        Lag.nextDay => 'finder.when_next',
                        Lag.within2 => 'finder.when_within2',
                      }.tr(),
                    ),
                  ),
              ],
              onChanged: (l) => setState(() => _when = l ?? _when),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('common.cancel'.tr()),
        ),
        FilledButton(
          onPressed: first == null || then == null
              ? null
              : () => Navigator.pop(context, Hunch(first.id, then.id, _when)),
          child: Text('finder.hunch_add'.tr()),
        ),
      ],
    );
  }
}
