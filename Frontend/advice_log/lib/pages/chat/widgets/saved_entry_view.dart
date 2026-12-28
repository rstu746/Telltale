import 'package:advice_log/pages/chat/widgets/entry_pieces_view.dart';
import 'package:advice_log/pages/chat/widgets/piece_editor.dart';
import 'package:advice_log/pages/chat/widgets/receipt_card.dart';
import 'package:advice_log/services/entry_pieces.dart';
import 'package:advice_log/services/entry_receipt.dart';
import 'package:advice_log/theme.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// "Saturday 26 December, 14:04", with the year when it isn't this one.
String entryDateTitle(DateTime d, String languageCode) {
  final pattern = d.year == clock.now().year
      ? 'EEEE d MMMM, HH:mm'
      : 'EEEE d MMMM y, HH:mm';
  String text;
  try {
    text = DateFormat(pattern, languageCode).format(d);
  } on Exception {
    text = DateFormat(pattern, 'en_US').format(d);
  }
  return '${text[0].toUpperCase()}${text.substring(1)}';
}

/// An entry opened again later: the user's own words, then what was saved
/// from them. One rule: tap anything to change it, and one "+ Add" for
/// what is missing. (Right after saving, the page shows [ReceiptCard].)
class SavedEntryView extends StatelessWidget {
  const SavedEntryView({
    super.key,
    required this.words,
    required this.receipt,
    required this.pieces,
    required this.languageCode,
    this.onItem,
    this.onGuess,
    this.onPiece,
    this.onAdd,
    this.note,
    this.advice,
    this.onEdit,
  });

  /// The entry's first message, as the user wrote it.
  final String words;
  final EntryReceipt receipt;
  final EntryPieces pieces;
  final String languageCode;
  final void Function(ReceiptItem item)? onItem;
  final void Function(ReceiptItem guess)? onGuess;
  final void Function(EntryPiece piece)? onPiece;
  final void Function(AddOption option)? onAdd;

  /// Corrects the entry's words, date and time.
  final VoidCallback? onEdit;

  /// A line under what was saved (the noticed link this entry fits).
  final Widget? note;

  /// Support, a doctor or urgent help from the reply: right under the
  /// words, before what was saved.
  final Widget? advice;

  /// What can still be added: about each complaint (under its name when
  /// there are several), then about the entry.
  List<AddGroup> get _addGroups => [
    for (final c in pieces.complaints)
      if (c.addable.isNotEmpty)
        AddGroup(c.addable, title: c.topic.label((k) => k.tr())),
    AddGroup([
      const AddOption(PieceKind.complaint),
      ...pieces.addable,
    ], title: pieces.complaints.isEmpty ? null : 'pieces.your_day'.tr()),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = receipt;
    final extra = [
      for (final item in r.items)
        if (item.kind == ReceiptKind.period || item.kind == ReceiptKind.goodDay)
          ReceiptChip(
            label: receiptLabel(item, languageCode),
            icon: receiptIcon(item),
            // Read from the words: changed there.
            onTap: onEdit,
          ),
      for (final g in r.guesses)
        ReceiptChip(
          label: receiptLabel(g, languageCode),
          icon: Icons.help_outline,
          dotted: true,
          onTap: () => onGuess?.call(g),
        ),
    ];
    final nothing = r.items.isEmpty && r.guesses.isEmpty && pieces.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          key: const Key('entry_words'),
          margin: const EdgeInsets.only(bottom: AppSpacing.md),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('“$words”', style: theme.textTheme.titleMedium),
                if (onEdit != null)
                  TextButton(
                    key: const Key('edit_entry'),
                    style: TextButton.styleFrom(padding: EdgeInsets.zero),
                    onPressed: onEdit,
                    child: Text('entry_view.edit'.tr()),
                  ),
              ],
            ),
          ),
        ),
        if (advice != null)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: advice,
          ),
        Card(
          key: const Key('entry_saved'),
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    'entry_view.saved'.tr(),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(
                  (nothing ? 'receipt.nothing' : 'entry_view.tap').tr(),
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: AppSpacing.sm + 2),
                if (!pieces.isEmpty)
                  EntryPiecesView(
                    pieces: pieces,
                    languageCode: languageCode,
                    animate: false,
                    onComplaint: onItem,
                    onPiece: onPiece,
                  ),
                if (extra.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.sm),
                    child: Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.sm,
                      children: extra,
                    ),
                  ),
                if (r.guesses.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.xs),
                    child: Text(
                      'receipt.not_sure_hint'.tr(),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: AddPieceChip(
                      key: const Key('entry_add'),
                      label: 'pieces.add_label'.tr(),
                      onTap: () async {
                        final o = await showAddMenu(
                          context,
                          title: 'entry_view.add_title'.tr(),
                          groups: _addGroups,
                        );
                        if (o != null) onAdd?.call(o);
                      },
                    ),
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
                ?note,
              ],
            ),
          ),
        ),
        const Align(
          alignment: AlignmentDirectional.centerStart,
          child: WhenToGetHelp(),
        ),
      ],
    );
  }
}
