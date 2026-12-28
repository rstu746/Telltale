import 'package:advice_log/models/chat.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/levels.dart';
import 'package:advice_log/services/reading_lines.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/domain_badge.dart';
import 'package:advice_log/widgets/formatters.dart';
import 'package:advice_log/widgets/reading_lines_view.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

class EntryDetailsResult {
  final String title;

  /// Only when it was set here.
  final int? severity;
  final bool editClassification;
  final bool summarize;

  const EntryDetailsResult({
    required this.title,
    this.severity,
    this.editClassification = false,
    this.summarize = false,
  });
}

/// Bottom sheet with an entry's structured data: title, classification,
/// severity and summary. [rated] is the rating the user gave its main
/// complaint.
Future<EntryDetailsResult?> showEntryDetails(
  BuildContext context, {
  required Chat chat,
  int? rated,
}) {
  return showModalBottomSheet<EntryDetailsResult>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => _EntryDetailsSheet(chat: chat, rated: rated),
  );
}

class _EntryDetailsSheet extends StatefulWidget {
  const _EntryDetailsSheet({required this.chat, this.rated});

  final Chat chat;
  final int? rated;

  @override
  State<_EntryDetailsSheet> createState() => _EntryDetailsSheetState();
}

class _EntryDetailsSheetState extends State<_EntryDetailsSheet> {
  late final TextEditingController _title = TextEditingController(
    text: widget.chat.title,
  );
  late int? _severity = widget.rated;
  bool _set = false;

  /// The readings written in this entry, every one on its own line.
  late final List<ReadingLine> _readings = ReadingLines.of(
    Readings.find(
      [
        for (final m in Database.getMessagesForChat(widget.chat.id))
          if (m.isByUser) m.content,
      ].join('\n'),
    ),
  );

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _close({bool editClassification = false, bool summarize = false}) {
    Navigator.of(context).pop(
      EntryDetailsResult(
        title: _title.text,
        severity: _set ? _severity : null,
        editClassification: editClassification,
        summarize: summarize,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final chat = widget.chat;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        MediaQuery.viewInsetsOf(context).bottom + AppSpacing.md,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'chat.details'.tr(),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              '${Formatters.longDate(context, chat.createdAt)}, '
              '${Formatters.time(context, chat.createdAt)}',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _title,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: 'chat.title'.tr()),
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Expanded(
                  child: chat.isClassified
                      ? Align(
                          alignment: Alignment.centerLeft,
                          child: DomainBadge(
                            domain: chat.domain,
                            tag: chat.tag,
                          ),
                        )
                      : Text('chat.not_classified'.tr()),
                ),
                TextButton.icon(
                  onPressed: () => _close(editClassification: true),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: Text('common.edit'.tr()),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Text(
                  'chat.severity'.tr(),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                Text(
                  _severity == null
                      ? 'chat.severity_unknown'.tr()
                      : '$_severity/10',
                  style: TextStyle(
                    color: _severity == null
                        ? scheme.onSurfaceVariant
                        : MainColors.forScale(6 - Levels.step(_severity!)),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            Slider(
              value: (_severity ?? 5).toDouble(),
              min: 0,
              max: Levels.max.toDouble(),
              divisions: Levels.max,
              label: _severity == null ? null : '$_severity/10',
              onChanged: (v) => setState(() {
                _severity = v.round();
                _set = true;
              }),
            ),
            if (_readings.isNotEmpty) ...[
              ReadingLinesView(
                lines: _readings,
                languageCode: context.locale.languageCode,
                title: 'readings2.in_entry'.tr(),
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            if (chat.symptoms.isNotEmpty) ...[
              Text(
                'chat.symptoms'.tr(),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final s in chat.symptoms)
                    Chip(label: Text(s), visualDensity: VisualDensity.compact),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            Row(
              children: [
                Text(
                  'chat.summary'.tr(),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () => _close(summarize: true),
                  icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                  label: Text(
                    (chat.summary == null
                            ? 'chat.summary_generate'
                            : 'chat.summary_refresh')
                        .tr(),
                  ),
                ),
              ],
            ),
            Text(
              chat.summary ?? 'chat.summary_empty'.tr(),
              style: TextStyle(
                height: 1.4,
                color: chat.summary == null ? scheme.onSurfaceVariant : null,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _close,
                child: Text('common.save'.tr()),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
