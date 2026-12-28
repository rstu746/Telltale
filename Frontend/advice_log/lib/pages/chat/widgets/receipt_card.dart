import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/conditions.dart';
import 'package:advice_log/pages/chat/widgets/entry_pieces_view.dart';
import 'package:advice_log/pages/chat/widgets/piece_editor.dart';
import 'package:advice_log/services/entry_pieces.dart';
import 'package:advice_log/services/entry_receipt.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/reading_lines_view.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:advice_log/services/translator.dart';
import 'package:advice_log/services/body_map/body_marks.dart';
import 'package:advice_log/widgets/body_map/body_map_picker.dart';
import 'package:flutter/material.dart';

/// "Fri 4 Dec" in the app's language, or English where its dates were
/// never loaded.
String receiptDate(DateTime d, String languageCode, {bool time = false}) {
  final pattern = time ? 'EEE d MMM, HH:mm' : 'EEE d MMM';
  try {
    return DateFormat(pattern, languageCode).format(d);
  } on Exception {
    return DateFormat(pattern, 'en_US').format(d);
  }
}

/// The words on a chip: "Migraine · 8/10 · part of Migraine".
String receiptLabel(ReceiptItem item, String languageCode) {
  String tr(String k) => k.tr();
  switch (item.kind) {
    case ReceiptKind.complaint:
      final status = switch (item.status) {
        EpisodeStatus.condition => 'receipt.status_condition'.tr(
          namedArgs: {'name': item.condition ?? ''},
        ),
        EpisodeStatus.continuing when item.since != null =>
          'receipt.status_continuing'.tr(
            namedArgs: {'date': receiptDate(item.since!, languageCode)},
          ),
        EpisodeStatus.newAttack => 'receipt.status_attack'.tr(),
        // "Started a week or two ago": what the user said, not "new".
        _ when item.stated != null => 'receipt.status_started'.tr(
          namedArgs: {
            'duration': item.stated!.label(
              (k, {args}) => k.tr(namedArgs: args),
            ),
          },
        ),
        _ => 'receipt.status_new'.tr(),
      };
      return [
        item.topic!.label(tr),
        if (item.severity case final n?)
          'receipt.severity'.tr(namedArgs: {'n': '$n'}),
        status,
      ].join(' · ');
    case ReceiptKind.guess:
      return 'receipt.not_sure'.tr(
        namedArgs: {'name': item.topic!.label(tr).toLowerCase()},
      );
    case ReceiptKind.medicine:
      return item.name ?? '';
    case ReceiptKind.activity:
      final name = item.activity!.labelKey.tr();
      return item.minutes == null
          ? name
          : 'receipt.activity_minutes'.tr(
              namedArgs: {'name': name, 'minutes': '${item.minutes}'},
            );
    case ReceiptKind.period:
      return item.minutes == null
          ? 'receipt.period'.tr()
          : 'receipt.period_day'.tr(namedArgs: {'n': '${item.minutes}'});
    case ReceiptKind.goodDay:
      return 'receipt.good_day'.tr(namedArgs: {'name': item.name ?? ''});
  }
}

/// What was stored from an entry, in place of a chat reply: the time, the
/// user's words, one chip per stored item, guesses dotted, what was not
/// logged, and when to get help. If it isn't on the
/// receipt, it wasn't stored.
class ReceiptCard extends StatelessWidget {
  const ReceiptCard({
    super.key,
    required this.receipt,
    required this.languageCode,
    this.checked = false,
    this.onItem,
    this.onGuess,
    this.onAddMissed,
    this.onLooksRight,
    this.onFix,
    this.onFollowUp,
    this.details = const [],
    this.marks = const [],
    this.note,
    this.pieces,
    this.onPiece,
    this.onSkip,
    this.onAdd,
  });

  /// The places marked on the body map, drawn small beside [details].
  final List<BodyMark> marks;

  final EntryReceipt receipt;

  /// The entry's pieces, each to tap and change, with the open questions
  /// as empty, highlighted ones. Without them, the stored items show as
  /// plain chips.
  final EntryPieces? pieces;
  final void Function(EntryPiece piece)? onPiece;
  final void Function(EntryPiece ask)? onSkip;
  final void Function(AddOption option)? onAdd;

  /// What the user told when asked: "Headache: front of the head,
  /// throbbing" ([SymptomDetails.entryLines]).
  final List<String> details;

  /// A line under the stored items (the noticed link this entry fits).
  final Widget? note;
  final String languageCode;

  /// The user said it looks right, or changed it.
  final bool checked;

  final void Function(ReceiptItem item)? onItem;
  final void Function(ReceiptItem guess)? onGuess;
  final VoidCallback? onAddMissed;
  final VoidCallback? onLooksRight;
  final VoidCallback? onFix;
  final void Function(ReceiptFollowUp followUp)? onFollowUp;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final r = receipt;
    return Card(
      key: const Key('receipt'),
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.check_circle_outline, color: scheme.primary),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    'receipt.logged'.tr(
                      namedArgs: {
                        'date': receiptDate(r.at, languageCode, time: true),
                      },
                    ),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              r.text,
              key: const Key('receipt_text'),
              style: theme.textTheme.bodyMedium?.copyWith(
                fontStyle: FontStyle.italic,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            if (r.question)
              Text('receipt.question'.tr())
            else ...[
              if (r.items.isEmpty &&
                  r.readings.isEmpty &&
                  r.guesses.isEmpty &&
                  (pieces?.isEmpty ?? true))
                Text('receipt.nothing'.tr()),
              if (pieces case final p?) ...[
                EntryPiecesView(
                  pieces: p,
                  languageCode: languageCode,
                  onComplaint: onItem,
                  onPiece: onPiece,
                  onSkip: onSkip,
                  onAdd: onAdd,
                ),
                if (r.guesses.isNotEmpty ||
                    r.items.any(
                      (i) =>
                          i.kind == ReceiptKind.period ||
                          i.kind == ReceiptKind.goodDay,
                    ))
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.sm),
                    child: Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.sm,
                      children: [
                        for (final item in r.items)
                          if (item.kind == ReceiptKind.period ||
                              item.kind == ReceiptKind.goodDay)
                            ReceiptChip(
                              label: receiptLabel(item, languageCode),
                              icon: receiptIcon(item),
                            ),
                        for (final g in r.guesses)
                          ReceiptChip(
                            label: receiptLabel(g, languageCode),
                            icon: Icons.help_outline,
                            dotted: true,
                            onTap: () => onGuess?.call(g),
                          ),
                      ],
                    ),
                  ),
              ] else if (r.items.isNotEmpty || r.guesses.isNotEmpty)
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    for (final item in r.items)
                      ReceiptChip(
                        label: receiptLabel(item, languageCode),
                        icon: receiptIcon(item),
                        onTap: item.kind == ReceiptKind.complaint
                            ? () => onItem?.call(item)
                            : null,
                      ),
                    for (final g in r.guesses)
                      ReceiptChip(
                        label: receiptLabel(g, languageCode),
                        icon: Icons.help_outline,
                        dotted: true,
                        onTap: () => onGuess?.call(g),
                      ),
                  ],
                ),
              // With pieces, what was told shows as pieces, the map in Where.
              if (pieces == null && (details.isNotEmpty || marks.isNotEmpty))
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final line in details)
                            Padding(
                              padding: const EdgeInsets.only(
                                top: AppSpacing.xs,
                              ),
                              child: Text(
                                line,
                                key: const Key('receipt_detail'),
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (marks.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(
                          top: AppSpacing.xs,
                          left: AppSpacing.sm,
                        ),
                        child: BodyMapThumbnail(
                          key: const Key('receipt_map'),
                          marks: marks,
                        ),
                      ),
                  ],
                ),
              if (r.guesses.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.xs),
                  child: Text(
                    'receipt.not_sure_hint'.tr(),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              if (r.readings.isNotEmpty && pieces == null)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: ReadingLinesView(
                    lines: r.readings,
                    languageCode: languageCode,
                  ),
                ),
              if (r.notLogged.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Text(
                    'receipt.not_logged'.tr(
                      namedArgs: {'list': r.notLogged.join(', ')},
                    ),
                    key: const Key('receipt_not_logged'),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              if (r.followUp case final f? when pieces == null)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: ReceiptChip(
                      label: 'receipt.add_severity'.tr(),
                      icon: Icons.add,
                      onTap: () => onFollowUp?.call(f),
                    ),
                  ),
                ),
              ?note,
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: onAddMissed,
                  icon: const Icon(Icons.add),
                  label: Text('receipt.add_missed'.tr()),
                ),
              ),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (checked)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.done, size: 18, color: scheme.primary),
                        const SizedBox(width: 4),
                        Flexible(child: Text('receipt.looks_right_done'.tr())),
                      ],
                    )
                  else
                    OutlinedButton(
                      onPressed: onLooksRight,
                      child: Text('receipt.looks_right'.tr()),
                    ),
                  TextButton(onPressed: onFix, child: Text('receipt.fix'.tr())),
                ],
              ),
            ],
            const Divider(height: AppSpacing.lg),
            const Align(
              alignment: AlignmentDirectional.centerStart,
              child: WhenToGetHelp(),
            ),
          ],
        ),
      ),
    );
  }
}

/// The icon of a stored item.
IconData receiptIcon(ReceiptItem item) => switch (item.kind) {
  ReceiptKind.complaint => item.topic!.domain.icon,
  ReceiptKind.medicine => Icons.medication_outlined,
  ReceiptKind.activity => item.activity!.icon,
  ReceiptKind.period => Icons.water_drop_outlined,
  ReceiptKind.goodDay => Icons.wb_sunny_outlined,
  ReceiptKind.guess => Icons.help_outline,
};

/// "When to get help": always on an entry's receipt, now and later.
class WhenToGetHelp extends StatelessWidget {
  const WhenToGetHelp({super.key});

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => _sheet(
      context,
      'receipt.when_help'.tr(),
      Text(defaultTranslate('receipt.help_body')),
    ),
    child: Text('receipt.when_help'.tr()),
  );

  static Future<void> _sheet(BuildContext context, String title, Widget body) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        builder: (context) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            0,
            AppSpacing.md,
            AppSpacing.lg,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: AppSpacing.sm),
              body,
            ],
          ),
        ),
      );
}

/// One stored item: a large tap target that grows with the text size. A
/// guess is dotted.
class ReceiptChip extends StatelessWidget {
  const ReceiptChip({
    super.key,
    required this.label,
    required this.icon,
    this.dotted = false,
    this.onTap,
  });

  final String label;
  final IconData icon;
  final bool dotted;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: scheme.primary),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                fontWeight: dotted ? FontWeight.w400 : FontWeight.w600,
                fontStyle: dotted ? FontStyle.italic : FontStyle.normal,
              ),
            ),
          ),
        ],
      ),
    );
    final radius = BorderRadius.circular(12);
    return Semantics(
      button: onTap != null,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Material(
          color: dotted
              ? Colors.transparent
              : scheme.secondaryContainer.withValues(alpha: 0.6),
          shape: dotted
              ? _DottedBorder(color: scheme.outline, radius: radius)
              : RoundedRectangleBorder(borderRadius: radius),
          child: InkWell(borderRadius: radius, onTap: onTap, child: content),
        ),
      ),
    );
  }
}

/// A dotted rounded outline: a guess, not yet counted.
class _DottedBorder extends ShapeBorder {
  const _DottedBorder({required this.color, required this.radius});

  final Color color;
  final BorderRadius radius;

  @override
  EdgeInsetsGeometry get dimensions => const EdgeInsets.all(1.5);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(radius.toRRect(rect).deflate(1.5));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(radius.toRRect(rect));

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final path = getOuterPath(rect.deflate(0.75));
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, d + 4), paint);
        d += 8;
      }
    }
  }

  @override
  ShapeBorder scale(double t) => this;
}

/// Asks about a dotted guess: keep it (it counts from now on) or leave
/// it out. Null when dismissed.
Future<bool?> showGuessQuestion(BuildContext context, Topic guess) =>
    showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          'receipt.guess_title'.tr(
            namedArgs: {'name': guess.label((k) => k.tr()).toLowerCase()},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('receipt.drop_guess'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('receipt.keep_guess'.tr()),
          ),
        ],
      ),
    );

/// The corrections sheet for one complaint on the receipt: another name
/// (and, with "Remember this", the user's own words for it), out of the
/// entry, part of a long-term condition, a severity. [severityOnly] when
/// the receipt asked to add the severity.
Future<ReceiptCorrection?> showReceiptCorrection(
  BuildContext context,
  ReceiptItem item, {
  bool severityOnly = false,
}) => showModalBottomSheet<ReceiptCorrection>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  builder: (_) => _CorrectionSheet(item: item, severityOnly: severityOnly),
);

class _CorrectionSheet extends StatefulWidget {
  const _CorrectionSheet({required this.item, required this.severityOnly});

  final ReceiptItem item;
  final bool severityOnly;

  @override
  State<_CorrectionSheet> createState() => _CorrectionSheetState();
}

class _CorrectionSheetState extends State<_CorrectionSheet> {
  late final Topic _topic = widget.item.topic!;
  late int? _severity = widget.item.severity;

  /// Tapped, the same number too: then it is the user's own rating, not the
  /// app's estimate from the words.
  bool _rated = false;
  late String? _condition = widget.item.condition;
  late HealthDomain _domain = _topic.domain;
  late final TextEditingController _name = TextEditingController(
    text: _topic.label((k) => k.tr()),
  );
  final TextEditingController _phrase = TextEditingController();
  bool _renaming = false;
  bool _remember = false;

  @override
  void dispose() {
    _name.dispose();
    _phrase.dispose();
    super.dispose();
  }

  ReceiptCorrection _result({bool remove = false}) {
    final name = _name.text.trim();
    final renamed = _renaming && name.isNotEmpty ? Topic(_domain, name) : null;
    return ReceiptCorrection(
      _topic,
      remove: remove,
      renamed: renamed == _topic ? null : renamed,
      condition: _condition == widget.item.condition ? null : _condition ?? '',
      severity: _rated ? _severity : null,
      phrase: _remember && _phrase.text.trim().isNotEmpty
          ? _phrase.text.trim()
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = _topic.label((k) => k.tr());
    final conditions = {
      ...Conditions.all,
      if (widget.item.condition case final c?) c,
    };
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        MediaQuery.viewInsetsOf(context).bottom + AppSpacing.md,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'receipt.fix_title'.tr(namedArgs: {'name': name}),
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'receipt.severity_title'.tr(),
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: AppSpacing.xs),
            SeverityScale(
              value: _severity,
              onChanged: (n) => setState(() {
                _severity = n;
                _rated = true;
              }),
            ),
            if (!widget.severityOnly) ...[
              const SizedBox(height: AppSpacing.md),
              if (!_renaming)
                TextButton.icon(
                  onPressed: () => setState(() => _renaming = true),
                  icon: const Icon(Icons.edit_outlined),
                  label: Text('receipt.rename'.tr()),
                )
              else ...[
                TextField(
                  key: const Key('receipt_rename'),
                  controller: _name,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    labelText: 'receipt.rename_label'.tr(),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'receipt.rename_kind'.tr(),
                  style: theme.textTheme.titleSmall,
                ),
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xs,
                  children: [
                    for (final d in HealthDomain.values)
                      if (d != HealthDomain.general)
                        ChoiceChip(
                          avatar: Icon(d.icon, size: 18),
                          label: Text(d.labelKey.tr()),
                          selected: _domain == d,
                          onSelected: (_) => setState(() => _domain = d),
                        ),
                  ],
                ),
                CheckboxListTile(
                  key: const Key('receipt_remember'),
                  contentPadding: EdgeInsets.zero,
                  value: _remember,
                  onChanged: (v) => setState(() => _remember = v ?? false),
                  title: Text('receipt.remember'.tr()),
                ),
                if (_remember)
                  TextField(
                    key: const Key('receipt_phrase'),
                    controller: _phrase,
                    decoration: InputDecoration(
                      labelText: 'receipt.remember_label'.tr(),
                      hintText: 'receipt.remember_hint'.tr(),
                    ),
                  ),
              ],
              const SizedBox(height: AppSpacing.md),
              Text('receipt.condition'.tr(), style: theme.textTheme.titleSmall),
              const SizedBox(height: AppSpacing.xs),
              Wrap(
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xs,
                children: [
                  ChoiceChip(
                    label: Text('receipt.condition_none'.tr()),
                    selected: _condition == null,
                    onSelected: (_) => setState(() => _condition = null),
                  ),
                  for (final c in conditions)
                    ChoiceChip(
                      label: Text(c),
                      selected: _condition == c,
                      onSelected: (_) => setState(() => _condition = c),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              TextButton.icon(
                key: const Key('receipt_remove'),
                style: TextButton.styleFrom(
                  foregroundColor: theme.colorScheme.error,
                ),
                onPressed: () => Navigator.pop(context, _result(remove: true)),
                icon: const Icon(Icons.delete_outline),
                label: Text('receipt.remove'.tr()),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const Key('receipt_save'),
                onPressed: () => Navigator.pop(context, _result()),
                child: Text('common.save'.tr()),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
