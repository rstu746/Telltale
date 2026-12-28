import 'package:advice_log/pages/chat/widgets/piece_editor.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/patterns/quick_things.dart';
import 'package:advice_log/services/piece_edits.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// One way to add to an entry with taps on the Write sheet.
enum WriteInput {
  pain(Icons.healing_outlined),
  mood(Icons.sentiment_satisfied_outlined),
  sleep(Icons.bedtime_outlined),
  food(Icons.restaurant_outlined),
  exercise(Icons.directions_run),
  medicine(Icons.medication_outlined),
  reading(Icons.monitor_heart_outlined);

  const WriteInput(this.icon);

  final IconData icon;

  String get labelKey => 'write.input.$name';

  /// The [QuickThings] kinds this input chooses from.
  List<String> get thingKinds => switch (this) {
    sleep => const ['sleep'],
    food => const ['water', 'meal', 'coffee', 'alcohol'],
    _ => const [],
  };

  static const String _usedKey = 'writeInputsUsed';

  /// The inputs in the order to show them: the ones used most recently
  /// first, then the rest as listed (pain, mood, sleep…).
  static List<WriteInput> ordered() {
    Map<dynamic, dynamic> used;
    try {
      used = Database.getSetting<Map<dynamic, dynamic>>(_usedKey) ?? const {};
    } on Object {
      used = const {};
    }
    int at(WriteInput i) => (used[i.name] as int?) ?? 0;
    final list = [...values];
    // A stable sort: unused ones keep their order.
    final indexed = list.indexed.toList()
      ..sort((a, b) {
        final byUse = at(b.$2).compareTo(at(a.$2));
        return byUse != 0 ? byUse : a.$1.compareTo(b.$1);
      });
    return [for (final (_, i) in indexed) i];
  }

  /// Remembers that [input] was just used, so it comes first next time.
  static Future<void> used(WriteInput input, {DateTime? now}) async {
    try {
      final old =
          Database.getSetting<Map<dynamic, dynamic>>(_usedKey) ?? const {};
      await Database.setSetting(_usedKey, {
        ...old,
        input.name: (now ?? DateTime.now()).millisecondsSinceEpoch,
      });
    } on Object {
      // Only the order of the chips; nothing is lost without it.
    }
  }
}

/// "Add with a tap": a chip for each [WriteInput], recent ones first.
class WriteInputChips extends StatelessWidget {
  const WriteInputChips({
    super.key,
    required this.inputs,
    required this.onTap,
    this.scrolls = false,
  });

  /// One row that scrolls sideways instead of wrapping.
  final bool scrolls;

  final List<WriteInput> inputs;
  final ValueChanged<WriteInput> onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'write.inputs_title'.tr(),
          style: TextStyle(
            color: scheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        if (scrolls)
          SingleChildScrollView(
            key: const Key('write_inputs'),
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final (n, i) in inputs.indexed) ...[
                  if (n > 0) const SizedBox(width: AppSpacing.sm),
                  _chip(scheme, i),
                ],
              ],
            ),
          )
        else
          Wrap(
            key: const Key('write_inputs'),
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [for (final i in inputs) _chip(scheme, i)],
          ),
      ],
    );
  }

  Widget _chip(ColorScheme scheme, WriteInput i) => ActionChip(
    key: Key('input_${i.name}'),
    avatar: Icon(i.icon, size: 18, color: scheme.primary),
    label: Text(i.labelKey.tr()),
    tooltip: 'write.input_hint'.tr(namedArgs: {'what': i.labelKey.tr()}),
    materialTapTargetSize: MaterialTapTargetSize.padded,
    onPressed: () => onTap(i),
  );
}

/// The words for one tapped piece on the Write sheet: "Headache · Mild 3",
/// "Ibuprofen", "Walking · 30 min", "Blood pressure 150/90".
String draftLabel(PieceEdit e, {required String languageCode, int? severity}) {
  switch (e) {
    case AddComplaint(:final topic):
      final name = topic.label((k) => k.tr());
      return severity == null
          ? name
          : '$name · ${severityWord(severity)} $severity';
    case AddMedicine(:final name):
      return name;
    case SetActivity(:final activity, :final minutes):
      final name = activity.labelKey.tr();
      return minutes == null
          ? name
          : '$name · ${'pieces.minutes'.tr(namedArgs: {'n': '$minutes'})}';
    case AddReading(:final reading):
      return '${'readings.kind_${reading.kind.name}'.tr()} '
          '${Readings.number(reading.toReading(), languageCode: languageCode)}';
    default:
      return '';
  }
}

/// The pieces tapped so far, each with a way to take it off again.
class DraftPieces extends StatelessWidget {
  const DraftPieces({
    super.key,
    required this.edits,
    required this.severities,
    required this.onRemove,
    this.onTap,
  });

  /// [AddComplaint], [AddMedicine], [SetActivity] and [AddReading] edits.
  final List<PieceEdit> edits;

  /// How bad each tapped complaint is, by its index in [edits].
  final Map<int, int> severities;
  final ValueChanged<int> onRemove;
  final ValueChanged<int>? onTap;

  @override
  Widget build(BuildContext context) {
    final lang = context.locale.languageCode;
    final sand = pieceSand(context);
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Wrap(
      key: const Key('write_draft'),
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        for (final (i, e) in edits.indexed)
          TweenAnimationBuilder<double>(
            key: ValueKey('draft_${identityHashCode(e)}'),
            tween: Tween(begin: reduce ? 1 : 0, end: 1),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            builder: (context, t, child) => Opacity(
              opacity: t,
              child: Transform.scale(scale: 0.9 + 0.1 * t, child: child),
            ),
            child: _DraftChip(
              key: Key('draft_$i'),
              icon: switch (e) {
                AddComplaint(:final topic) => topic.domain.icon,
                AddMedicine() => Icons.medication_outlined,
                SetActivity(:final activity) => activity.icon,
                _ => Icons.monitor_heart_outlined,
              },
              label: draftLabel(e, languageCode: lang, severity: severities[i]),
              border: e is AddComplaint
                  ? BorderSide(color: sand, width: 1.5)
                  : BorderSide(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
              onTap: onTap == null || e is! AddComplaint
                  ? null
                  : () => onTap!(i),
              removeLabel: 'write.remove_piece'.tr(
                namedArgs: {'what': draftLabel(e, languageCode: lang)},
              ),
              onRemove: () => onRemove(i),
            ),
          ),
      ],
    );
  }
}

/// One tapped piece: its words wrap at large text sizes, and the cross
/// to take it off is a full-size target.
class _DraftChip extends StatelessWidget {
  const _DraftChip({
    super.key,
    required this.icon,
    required this.label,
    required this.border,
    required this.removeLabel,
    required this.onRemove,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final BorderSide border;
  final String removeLabel;
  final VoidCallback onRemove;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(12);
    return Material(
      color: scheme.surface,
      shape: RoundedRectangleBorder(borderRadius: radius, side: border),
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(width: 12),
              Icon(icon, size: 18, color: scheme.onSurfaceVariant),
              const SizedBox(width: 8),
              Flexible(
                child: Semantics(
                  button: onTap != null,
                  child: Text(label, style: const TextStyle(fontSize: 14.5)),
                ),
              ),
              IconButton(
                tooltip: removeLabel,
                onPressed: onRemove,
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                padding: EdgeInsets.zero,
                icon: Icon(
                  Icons.close,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Sleep, or food and drink: the day's [QuickThings] choices for [kinds],
/// grouped. Hands back kind → choice (null to clear), or null if closed.
Future<Map<String, String?>?> showThingsSheet(
  BuildContext context, {
  required String title,
  required List<String> kinds,
  required Map<String, String> chosen,
}) => showModalBottomSheet<Map<String, String?>>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  builder: (_) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(
      AppSpacing.md,
      0,
      AppSpacing.md,
      AppSpacing.lg,
    ),
    child: _ThingsSheet(title: title, kinds: kinds, chosen: chosen),
  ),
);

class _ThingsSheet extends StatefulWidget {
  const _ThingsSheet({
    required this.title,
    required this.kinds,
    required this.chosen,
  });

  final String title;
  final List<String> kinds;
  final Map<String, String> chosen;

  @override
  State<_ThingsSheet> createState() => _ThingsSheetState();
}

class _ThingsSheetState extends State<_ThingsSheet> {
  late final Map<String, String?> _now = {
    for (final k in widget.kinds) k: widget.chosen[k],
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final kinds = [
      for (final id in widget.kinds)
        ?QuickThings.all.where((k) => k.id == id).firstOrNull,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          header: true,
          child: Text(widget.title, style: theme.textTheme.titleLarge),
        ),
        for (final k in kinds) ...[
          const SizedBox(height: AppSpacing.md),
          if (kinds.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs),
              child: Text(k.labelKey.tr(), style: theme.textTheme.titleSmall),
            ),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final c in k.choices)
                ChoiceChip(
                  key: Key('thing_${c.id}'),
                  label: Text(c.labelKey.tr()),
                  selected: _now[k.id] == c.id,
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  onSelected: (_) => setState(
                    () => _now[k.id] = _now[k.id] == c.id ? null : c.id,
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: AppSpacing.lg),
        FilledButton(
          key: const Key('things_save'),
          onPressed: () => Navigator.pop(context, _now),
          child: Text('common.save'.tr()),
        ),
      ],
    );
  }
}
