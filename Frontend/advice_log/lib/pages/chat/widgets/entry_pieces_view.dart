import 'package:advice_log/pages/chat/widgets/piece_editor.dart';
import 'package:advice_log/pages/chat/widgets/receipt_card.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/entry_pieces.dart';
import 'package:advice_log/services/entry_receipt.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/where_input.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// A complaint's words on the receipt without its rating, which is a piece
/// of its own: "Migraine · new".
String complaintLabel(ReceiptItem item, String languageCode) => receiptLabel(
  ReceiptItem(
    item.kind,
    topic: item.topic,
    status: item.status,
    since: item.since,
    stated: item.stated,
    condition: item.condition,
  ),
  languageCode,
);

/// An entry's pieces: each complaint with how bad it was and what it was
/// like, the day's things, medicines, exercise and readings. Every piece
/// can be tapped to change it; the app's open questions are empty,
/// highlighted pieces ("How bad? —") that can be answered or skipped; "+
/// Add" offers what fits and is still missing. New pieces fade in; pieces
/// already there stay where they are.
class EntryPiecesView extends StatelessWidget {
  const EntryPiecesView({
    super.key,
    required this.pieces,
    required this.languageCode,
    this.onComplaint,
    this.onPiece,
    this.onSkip,
    this.onAdd,
    this.animate = true,
  });

  final EntryPieces pieces;
  final String languageCode;
  final void Function(ReceiptItem complaint)? onComplaint;
  final void Function(EntryPiece piece)? onPiece;
  final void Function(EntryPiece ask)? onSkip;

  /// "+ Add" on a complaint ([AddOption.topic] set) or the day. Without it
  /// there is none (an entry opened later has one "+ Add" for all).
  final void Function(AddOption option)? onAdd;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final p = pieces;
    Widget chip(EntryPiece piece) => _Appear(
      key: ValueKey(piece.id),
      animate: animate,
      child: PieceChip(
        piece: piece,
        languageCode: languageCode,
        onTap: onPiece == null ? null : () => onPiece!(piece),
        onSkip: piece.isAsk && onSkip != null ? () => onSkip!(piece) : null,
      ),
    );

    Widget add(String id, String what, List<AddOption> options) => AddPieceChip(
      key: Key('add_$id'),
      label: 'pieces.add_to'.tr(namedArgs: {'what': what}),
      onTap: onAdd == null || options.isEmpty
          ? null
          : () async {
              final o = await showAddMenu(
                context,
                title: 'pieces.add_title'.tr(namedArgs: {'what': what}),
                groups: [AddGroup(options)],
              );
              if (o != null) onAdd!(o);
            },
    );

    final sections = <Widget>[];
    for (final c in p.complaints) {
      final name = c.topic.label((k) => k.tr());
      sections.add(
        Column(
          key: ValueKey('complaint:${c.key}'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ReceiptChip(
              label: complaintLabel(c.item, languageCode),
              icon: c.topic.domain.icon,
              onTap: onComplaint == null ? null : () => onComplaint!(c.item),
            ),
            if (c.pieces.isNotEmpty || (onAdd != null && c.addable.isNotEmpty))
              Padding(
                padding: const EdgeInsetsDirectional.only(
                  start: AppSpacing.sm + 2,
                  top: AppSpacing.sm,
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: BorderDirectional(
                      start: BorderSide(
                        color: pieceSand(context).withValues(alpha: 0.45),
                        width: 2,
                      ),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: AppSpacing.sm + 2,
                    ),
                    child: Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.sm,
                      children: [
                        for (final piece in c.pieces) chip(piece),
                        if (onAdd != null && c.addable.isNotEmpty)
                          add(c.key, name.toLowerCase(), c.addable),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }
    final day = [
      for (final piece in p.day) chip(piece),
      if (onAdd != null)
        add('day', 'pieces.your_day'.tr().toLowerCase(), [
          for (final o in p.addable)
            if (o.kind == PieceKind.thing) o,
        ]),
    ];
    if (p.day.isNotEmpty || onAdd != null) {
      sections.add(
        _Section(
          key: const ValueKey('section:day'),
          title: 'pieces.your_day'.tr(),
          children: day,
        ),
      );
    }
    final more = [
      for (final piece in [...p.medicines, ...p.activities]) chip(piece),
    ];
    if (more.isNotEmpty) {
      sections.add(
        _Section(
          key: const ValueKey('section:more'),
          title: 'pieces.medicine_exercise'.tr(),
          children: more,
        ),
      );
    }
    if (p.readings.isNotEmpty) {
      sections.add(
        _Section(
          key: const ValueKey('section:readings'),
          title: 'readings2.in_entry'.tr(),
          children: [for (final piece in p.readings) chip(piece)],
        ),
      );
    }
    return Column(
      key: const Key('entry_pieces'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, s) in sections.indexed) ...[
          if (i > 0) const SizedBox(height: AppSpacing.md - 2),
          s,
        ],
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xs + 2),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: children,
        ),
      ],
    );
  }
}

/// One piece: its icon, a short title and the value ("How bad  Moderate ·
/// 5"). An asked piece is still empty ("How bad?  —"): highlighted in
/// sand with an outline, with a way to skip it. Large enough to tap, and
/// it grows with the text.
class PieceChip extends StatelessWidget {
  const PieceChip({
    super.key,
    required this.piece,
    required this.languageCode,
    this.onTap,
    this.onSkip,
    this.compact = false,
  });

  final EntryPiece piece;
  final String languageCode;
  final VoidCallback? onTap;
  final VoidCallback? onSkip;

  /// Small and read-only, for History.
  final bool compact;

  /// The marks of a "where" piece drawn small, from the Where input.
  Widget? _thumbnail(BuildContext context) {
    final topic = piece.topic;
    if (compact || piece.marks.isEmpty || topic == null) return null;
    return WhereInput.current.thumbnail(
      context,
      WhereRequest(
        topic: topic,
        complaintKey: ComplaintCounts.keyOf(topic),
        question: piece.question,
        option: piece.value,
        marks: piece.marks,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sand = pieceSand(context);
    final words = pieceWords(piece, languageCode);
    final ask = piece.isAsk;
    final title = ask
        ? 'pieces.ask.${piece.kind == PieceKind.severity
                  ? 'severity'
                  : piece.kind == PieceKind.thing
                  ? 'day'
                  : detailTitleOf(piece.question ?? '')}'
              .tr()
        : words.title;
    // The dash and the cross go together: a question to answer or skip.
    final value = ask ? (onSkip == null ? '' : '—') : (words.value ?? '');
    final radius = BorderRadius.circular(12);
    final semantic = ask
        ? 'pieces.sem_ask'.tr(namedArgs: {'what': title})
        : 'pieces.sem_piece'.tr(namedArgs: {'what': title, 'value': value});
    final text = Text.rich(
      TextSpan(
        children: [
          if (title.isNotEmpty)
            TextSpan(
              text: value.isEmpty ? title : '$title  ',
              style: TextStyle(
                fontWeight: ask ? FontWeight.w700 : FontWeight.w500,
                color: ask ? scheme.onSurface : scheme.onSurfaceVariant,
                fontSize: compact ? 12.5 : 13.5,
              ),
            ),
          TextSpan(
            text: value,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: ask ? scheme.onSurfaceVariant : scheme.onSurface,
              fontSize: compact ? 12.5 : 14.5,
            ),
          ),
        ],
      ),
    );
    final iconColor = piece.kind == PieceKind.severity || ask
        ? sand
        : scheme.primary;
    final content = Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        compact ? 8 : 12,
        compact ? 4 : 8,
        onSkip != null ? 0 : (compact ? 8 : 12),
        compact ? 4 : 8,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_thumbnail(context) case final t?)
            ExcludeSemantics(child: t)
          else
            Icon(
              ask ? Icons.help_outline : pieceIcon(piece),
              size: compact ? 14 : 18,
              color: iconColor,
            ),
          SizedBox(width: compact ? 4 : 6),
          Flexible(child: text),
          if (onSkip != null)
            Semantics(
              button: true,
              label: 'pieces.skip_what'.tr(namedArgs: {'what': title}),
              excludeSemantics: true,
              child: IconButton(
                key: Key('skip_${piece.id}'),
                tooltip: 'detail.skip'.tr(),
                onPressed: onSkip,
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                padding: EdgeInsets.zero,
                icon: Icon(
                  Icons.close,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
    final background = ask
        ? sand.withValues(
            alpha: Theme.of(context).brightness == Brightness.dark
                ? 0.20
                : 0.13,
          )
        : scheme.secondaryContainer.withValues(alpha: compact ? 0.4 : 0.55);
    final chip = Material(
      color: background,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: ask ? BorderSide(color: sand, width: 1.5) : BorderSide.none,
      ),
      child: InkWell(borderRadius: radius, onTap: onTap, child: content),
    );
    return Semantics(
      button: onTap != null,
      label: semantic,
      hint: onTap == null
          ? null
          : (ask ? 'pieces.hint_answer' : 'pieces.hint_change').tr(),
      container: true,
      child: ExcludeSemantics(
        excluding: onSkip == null,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: compact ? 0 : 48),
          child: chip,
        ),
      ),
    );
  }
}

/// "+ Add …": what fits and is still missing.
class AddPieceChip extends StatelessWidget {
  const AddPieceChip({super.key, required this.label, this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(12);
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Material(
          color: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(color: scheme.outlineVariant, width: 1.2),
          ),
          child: InkWell(
            borderRadius: radius,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.add, size: 18, color: scheme.primary),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      'pieces.add_label'.tr(),
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: scheme.primary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Fades and grows a piece in the first time it is built: a piece the
/// app just recognised, or one the model read later. Pieces already shown
/// keep their place and don't move. Not with reduced motion.
class _Appear extends StatefulWidget {
  const _Appear({super.key, required this.child, this.animate = true});

  final Widget child;
  final bool animate;

  @override
  State<_Appear> createState() => _AppearState();
}

class _AppearState extends State<_Appear> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.status == AnimationStatus.dismissed) {
      final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      if (!widget.animate || reduce) {
        _c.value = 1;
      } else {
        _c.forward();
      }
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curve = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);
    return FadeTransition(
      opacity: curve,
      child: ScaleTransition(
        scale: Tween(begin: 0.88, end: 1.0).animate(curve),
        child: widget.child,
      ),
    );
  }
}

/// A read-only line of an entry's pieces for History: what it was like,
/// the day as the words tell it, medicine, exercise and readings, small. Tapping the entry opens it to
/// change them.
class EntryPiecesSummary extends StatelessWidget {
  const EntryPiecesSummary({
    super.key,
    required this.pieces,
    required this.languageCode,
    this.max = 6,
    this.shownElsewhere = const {},
  });

  final EntryPieces pieces;
  final String languageCode;
  final int max;

  /// Things of the day shown under the card already (what was tapped).
  final Set<String> shownElsewhere;

  @override
  Widget build(BuildContext context) {
    final shown = [
      for (final c in pieces.complaints)
        for (final p in c.pieces)
          // How bad already shows on the card.
          if (!p.isAsk && p.kind != PieceKind.severity) p,
      for (final p in pieces.day)
        if (!p.isAsk && !shownElsewhere.contains(p.value)) p,
      for (final p in [
        ...pieces.medicines,
        ...pieces.activities,
        ...pieces.readings,
      ])
        p,
    ].take(max).toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    return Wrap(
      key: const Key('entry_summary'),
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final p in shown)
          PieceChip(piece: p, languageCode: languageCode, compact: true),
      ],
    );
  }
}
