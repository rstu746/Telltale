import 'package:advice_log/pages/plus/plus_page.dart';
import 'package:advice_log/services/report_focus.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../bloc/report_bloc.dart';

/// "Focus on one complaint": the full report, or one narrowed to some
/// complaints and saved under a name ("For the physio"). Plus; the free
/// version shows the option with a badge that opens the Plus page.
class FocusSection extends StatelessWidget {
  const FocusSection({super.key, required this.state});

  final ReportReadyState state;

  Future<void> _edit(BuildContext context, {ReportFocus? focus}) async {
    final bloc = context.read<ReportBloc>();
    final saved = await showModalBottomSheet<ReportFocus>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => FocusEditor(choices: state.focusChoices, focus: focus),
    );
    if (saved != null) bloc.add(SaveReportFocusEvent(saved));
  }

  Future<void> _delete(BuildContext context, ReportFocus focus) async {
    final bloc = context.read<ReportBloc>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('report_focus.delete_title'.tr()),
        content: Text(
          'report_focus.delete_body'.tr(namedArgs: {'name': focus.name}),
        ),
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
    if (ok == true) bloc.add(DeleteReportFocusEvent(focus.id));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bloc = context.read<ReportBloc>();
    if (!state.canFocus) {
      // What it does; choosing a plan opens it again.
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(Icons.center_focus_strong, color: scheme.primary),
        title: Text('report_focus.option'.tr()),
        subtitle: Text('report_focus.option_body'.tr()),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          if (await showPlus(context, reason: 'report_focus.reason')) {
            bloc.add(RefreshReportEvent());
          }
        },
      );
    }
    final current = state.options.focus;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'report_focus.title'.tr(),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              ChoiceChip(
                label: Text('report_focus.full'.tr()),
                selected: current == null,
                onSelected: (_) => bloc.add(SetReportFocusEvent(null)),
              ),
              for (final f in state.focuses)
                ChoiceChip(
                  avatar: const Icon(Icons.center_focus_strong, size: 18),
                  label: Text(f.name),
                  selected: current?.id == f.id,
                  onSelected: (_) => bloc.add(SetReportFocusEvent(f)),
                ),
              ActionChip(
                avatar: const Icon(Icons.add, size: 18),
                label: Text('report_focus.new'.tr()),
                onPressed: () => _edit(context),
              ),
            ],
          ),
          if (current != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'report_focus.doc_covers'.tr(
                namedArgs: {'list': current.labels.join(', ')},
              ),
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            Wrap(
              spacing: AppSpacing.sm,
              children: [
                TextButton.icon(
                  onPressed: () => _edit(context, focus: current),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: Text('common.edit'.tr()),
                ),
                TextButton.icon(
                  onPressed: () => _delete(context, current),
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: Text('common.delete'.tr()),
                ),
              ],
            ),
          ] else if (state.focuses.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                'report_focus.option_body'.tr(),
                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }
}

/// Makes or changes a focus report: its name and the complaints it covers.
class FocusEditor extends StatefulWidget {
  const FocusEditor({super.key, required this.choices, this.focus});

  final List<FocusChoice> choices;

  /// The one to change; null makes a new one.
  final ReportFocus? focus;

  @override
  State<FocusEditor> createState() => _FocusEditorState();
}

class _FocusEditorState extends State<FocusEditor> {
  late final TextEditingController _name = TextEditingController(
    text: widget.focus?.name ?? '',
  );
  late final Set<String> _keys = {...?widget.focus?.keys};

  /// The choices, and complaints of the focus no longer in the journal.
  late final List<FocusChoice> _choices = [
    ...widget.choices,
    if (widget.focus case final f?)
      for (final (i, k) in f.keys.indexed)
        if (!widget.choices.any((c) => c.key == k))
          FocusChoice(k, f.labels[i], 0),
  ];

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final chosen = [
      for (final c in _choices)
        if (_keys.contains(c.key)) c,
    ];
    final labels = [for (final c in chosen) c.name];
    final name = _name.text.trim().isEmpty
        ? labels.join(', ')
        : _name.text.trim();
    final keys = [for (final c in chosen) c.key];
    Navigator.of(context).pop(
      widget.focus?.copyWith(name: name, keys: keys, labels: labels) ??
          ReportFocus(
            id: ReportFocuses.newId(),
            name: name,
            keys: keys,
            labels: labels,
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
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
                (widget.focus == null
                        ? 'report_focus.new_title'
                        : 'report_focus.edit_title')
                    .tr(),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                'report_focus.intro'.tr(),
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _name,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: 'report_focus.name'.tr(),
                  hintText: 'report_focus.name_hint'.tr(),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                'report_focus.complaints'.tr(),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: AppSpacing.sm),
              if (_choices.isEmpty)
                Text(
                  'report_focus.no_complaints'.tr(),
                  style: TextStyle(color: scheme.onSurfaceVariant),
                )
              else
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    for (final c in _choices)
                      FilterChip(
                        label: Text(c.name),
                        selected: _keys.contains(c.key),
                        onSelected: (on) => setState(
                          () => on ? _keys.add(c.key) : _keys.remove(c.key),
                        ),
                      ),
                  ],
                ),
              const SizedBox(height: AppSpacing.lg),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: _keys.isEmpty ? null : _save,
                child: Text('common.save'.tr()),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
