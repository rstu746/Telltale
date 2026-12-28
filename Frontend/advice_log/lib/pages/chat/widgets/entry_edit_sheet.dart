import 'package:advice_log/models/chat.dart';
import 'package:advice_log/pages/chat/widgets/saved_entry_view.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/entry_change.dart';
import 'package:advice_log/theme.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// What the user corrected about an entry; null is unchanged.
class EntryEdit {
  const EntryEdit({this.at, this.words});

  final DateTime? at;
  final String? words;

  bool get isEmpty => at == null && words == null;
}

/// Corrects the first [words] of [chat] and its date and time.
Future<EntryEdit?> showEntryEdit(
  BuildContext context, {
  required Chat chat,
  String? words,
}) => showModalBottomSheet<EntryEdit>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  builder: (_) => _EntryEditSheet(chat: chat, words: words),
);

class _EntryEditSheet extends StatefulWidget {
  const _EntryEditSheet({required this.chat, this.words});

  final Chat chat;
  final String? words;

  @override
  State<_EntryEditSheet> createState() => _EntryEditSheetState();
}

class _EntryEditSheetState extends State<_EntryEditSheet> {
  late DateTime _at = widget.chat.createdAt;

  /// Today, but later than now.
  bool get _toCome => _at.isAfter(clock.now());

  late final TextEditingController _words = TextEditingController(
    text: widget.words,
  );

  bool get _wordsChanged =>
      widget.words != null && _words.text.trim() != widget.words!.trim();

  EntryEdit get _edit => EntryEdit(
    at: _at == widget.chat.createdAt ? null : _at,
    words: _wordsChanged ? _words.text.trim() : null,
  );

  bool get _canSave =>
      !_toCome &&
      !_edit.isEmpty &&
      (widget.words == null || _words.text.trim().isNotEmpty);

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _pickDay() async {
    final now = clock.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: Days.start(_at),
      firstDate: EntryMove.firstDay(widget.chat, now),
      lastDate: Days.start(now),
      helpText: 'write.which_day'.tr(),
    );
    if (picked == null || !mounted) return;
    setState(
      () => _at = picked == Days.start(widget.chat.createdAt)
          // The same day again: its own time to the second, unless changed.
          ? _withTime(picked, _at)
          : DateTime(
              picked.year,
              picked.month,
              picked.day,
              _at.hour,
              _at.minute,
            ),
    );
  }

  DateTime _withTime(DateTime day, DateTime time) {
    final own = widget.chat.createdAt;
    return time.hour == own.hour && time.minute == own.minute
        ? own
        : DateTime(day.year, day.month, day.day, time.hour, time.minute);
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_at),
    );
    if (picked == null || !mounted) return;
    final at = DateTime(
      _at.year,
      _at.month,
      _at.day,
      picked.hour,
      picked.minute,
    );
    setState(
      () => _at = Days.start(at) == Days.start(widget.chat.createdAt)
          ? _withTime(Days.start(at), at)
          : at,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lang = context.locale.languageCode;
    // "Saturday 26 December, 14:04": the day and the time each on a line.
    final label = entryDateTitle(_at, lang);
    final cut = label.lastIndexOf(', ');
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        AppSpacing.lg + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            header: true,
            child: Text(
              'entry_view.edit'.tr(),
              style: theme.textTheme.titleLarge,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          if (widget.words != null) ...[
            TextField(
              key: const Key('edit_words'),
              controller: _words,
              minLines: 2,
              maxLines: 8,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'entry_view.words'.tr(),
                helperText: 'entry_view.words_hint'.tr(),
                helperMaxLines: 6,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          ListTile(
            key: const Key('edit_day'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.calendar_today_outlined),
            title: Text(label.substring(0, cut)),
            trailing: const Icon(Icons.edit_outlined, size: 20),
            onTap: _pickDay,
          ),
          ListTile(
            key: const Key('edit_time'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.schedule),
            title: Text(label.substring(cut + 2)),
            trailing: const Icon(Icons.edit_outlined, size: 20),
            onTap: _pickTime,
          ),
          if (_toCome)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Text(
                'entry_view.to_come'.tr(),
                key: const Key('edit_to_come'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          const SizedBox(height: AppSpacing.sm),
          FilledButton(
            key: const Key('edit_save'),
            onPressed: _canSave ? () => Navigator.pop(context, _edit) : null,
            child: Text('common.save'.tr()),
          ),
        ],
      ),
    );
  }
}
