import 'package:advice_log/services/gp_report.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/formatters.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../bloc/report_bloc.dart';

/// The review before sharing: what the app was unsure about, urgent advice
/// not looked at yet, and which entries to quote in the patient's own
/// words. Keep or remove only changes the report; the journal keeps all.
class ReportReviewSheet extends StatelessWidget {
  const ReportReviewSheet({super.key, this.controller, this.doneLabel});

  /// The button at the bottom ("Share", "Copy"); "Done" when null.
  final String? doneLabel;
  final ScrollController? controller;

  /// Opens the review; true when the user pressed the done button.
  static Future<bool> show(BuildContext context, {String? doneLabel}) async {
    final bloc = context.read<ReportBloc>();
    final done = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => BlocProvider.value(
        value: bloc,
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.85,
          maxChildSize: 0.95,
          builder: (context, controller) =>
              ReportReviewSheet(controller: controller, doneLabel: doneLabel),
        ),
      ),
    );
    return done ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return BlocBuilder<ReportBloc, ReportState>(
      builder: (context, state) {
        if (state is! ReportReadyState) return const SizedBox.shrink();
        final bloc = context.read<ReportBloc>();
        final choices = state.choices;
        List<ReviewItem> of(ReviewKind k) => [
          for (final r in state.review)
            if (r.kind == k) r,
        ];
        final alarms = of(ReviewKind.alarm);
        final unsure = of(ReviewKind.unsure);
        final words = of(ReviewKind.ownWords);

        Widget header(String title, String body) => Padding(
          padding: const EdgeInsets.only(
            top: AppSpacing.md,
            bottom: AppSpacing.sm,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(body, style: TextStyle(color: scheme.onSurfaceVariant)),
            ],
          ),
        );

        Widget keepOrRemove(
          ReviewItem r, {
          required bool removed,
          required void Function(bool removed) onChanged,
        }) => Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.sm + 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${Formatters.shortDate(context, r.at)}, ${Formatters.time(context, r.at)}',
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  r.text,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: removed
                      ? TextStyle(
                          color: scheme.onSurfaceVariant,
                          decoration: TextDecoration.lineThrough,
                        )
                      : null,
                ),
                const SizedBox(height: AppSpacing.sm),
                SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(
                      value: false,
                      label: Text('gp.review_keep'.tr()),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text('gp.review_remove'.tr()),
                    ),
                  ],
                  emptySelectionAllowed: true,
                  selected: {
                    if (removed) true,
                    if (!removed && choices.kept.contains(r.chatId)) false,
                  },
                  onSelectionChanged: (s) {
                    if (s.isNotEmpty) onChanged(s.first);
                  },
                ),
                if (removed)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'gp.review_removed'.tr(),
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );

        return Column(
          children: [
            Expanded(
              child: ListView(
                controller: controller,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                children: [
                  Text(
                    'gp.review_title'.tr(),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    'gp.review_intro'.tr(),
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                  if (alarms.isEmpty && unsure.isEmpty && words.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.md),
                      child: Text('gp.review_nothing'.tr()),
                    ),
                  if (alarms.isNotEmpty) ...[
                    header(
                      'gp.review_alarms'.tr(),
                      'gp.review_alarms_body'.tr(),
                    ),
                    for (final r in alarms)
                      keepOrRemove(
                        r,
                        removed: choices.alarmsRemoved.contains(r.chatId),
                        onChanged: (removed) => bloc.add(
                          SetReportAlarmRemovedEvent(
                            r.chatId,
                            removed: removed,
                          ),
                        ),
                      ),
                  ],
                  if (unsure.isNotEmpty) ...[
                    header(
                      'gp.review_unsure'.tr(),
                      'gp.review_unsure_body'.tr(),
                    ),
                    for (final r in unsure)
                      keepOrRemove(
                        r,
                        removed: choices.removed.contains(r.chatId),
                        onChanged: (removed) => bloc.add(
                          SetReportRemovedEvent(r.chatId, removed: removed),
                        ),
                      ),
                  ],
                  if (words.isNotEmpty) ...[
                    header('gp.review_words'.tr(), 'gp.review_words_body'.tr()),
                    for (final r in words)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          r.text,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${Formatters.shortDate(context, r.at)}, ${Formatters.time(context, r.at)}',
                        ),
                        value: choices.ownWords.contains(r.chatId),
                        onChanged: (on) =>
                            bloc.add(SetReportOwnWordsEvent(r.chatId, on: on)),
                      ),
                  ],
                  const SizedBox(height: AppSpacing.md),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md - 4),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                    onPressed: () => Navigator.of(context).pop(true),
                    child: Text(doneLabel ?? 'gp.review_done'.tr()),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
