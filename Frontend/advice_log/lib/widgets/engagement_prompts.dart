import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/engagement_service.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Asks the one question that is due when the app opens, if any:
/// what's new after an update, why Plus ended, or (after three weeks) how
/// the app is working.
Future<void> showDuePrompt(BuildContext context) async {
  final service = getIt<EngagementService>();
  final prompt = await service.onOpen();
  if (prompt == null || !context.mounted) return;
  switch (prompt) {
    case EngagementPrompt.whatsNew:
      await _whatsNew(context, service);
    case EngagementPrompt.lapse:
      await _lapse(context, service);
    case EngagementPrompt.checkIn:
      await _checkIn(context, service);
  }
}

Future<void> _whatsNew(BuildContext context, EngagementService service) async {
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          AppSpacing.md,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'whats_new.title'.tr(),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: AppSpacing.sm),
            for (final key in const [
              'whats_new.item1',
              'whats_new.item2',
              'whats_new.item3',
              'whats_new.item4',
            ])
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.check,
                  color: Theme.of(context).colorScheme.primary,
                ),
                title: Text(key.tr()),
              ),
            const SizedBox(height: AppSpacing.sm),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.pop(context),
                child: Text('whats_new.ok'.tr()),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await service.sawWhatsNew();
}

Future<void> _lapse(BuildContext context, EngagementService service) async {
  final reason = await showDialog<LapseReason>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text('engage.lapse_title'.tr()),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text('engage.lapse_body'.tr()),
        ),
        for (final r in LapseReason.values)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, r),
            child: Text('engage.lapse_${r.name}'.tr()),
          ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context),
          child: Text('engage.skip'.tr()),
        ),
      ],
    ),
  );
  await service.lapseAnswered(reason);
  if (reason == null || !context.mounted || !service.canSendFeedback) return;
  final more = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      content: Text('engage.thanks_more'.tr()),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text('engage.no_thanks'.tr()),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text('engage.write'.tr()),
        ),
      ],
    ),
  );
  if (more == true && context.mounted) {
    await service.sendFeedback(
      subject: 'engage.subject_lapse'.tr(),
      languageCode: context.locale.languageCode,
      body: '${'engage.lapse_${reason.name}'.tr()}\n\n',
    );
  }
}

Future<void> _checkIn(BuildContext context, EngagementService service) async {
  final answer = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('engage.checkin_title'.tr()),
      content: Text('engage.checkin_body'.tr()),
      actionsOverflowDirection: VerticalDirection.down,
      actionsOverflowButtonSpacing: 4,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, 'later'),
          child: Text('engage.not_now'.tr()),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, 'better'),
          child: Text('engage.could_be_better'.tr()),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, 'good'),
          child: Text('engage.good'.tr()),
        ),
      ],
    ),
  );
  if (answer == null) return;
  await service.checkInDone(later: answer == 'later');
  if (!context.mounted) return;
  if (answer == 'good') {
    await service.askForRating();
  } else if (answer == 'better' && service.canSendFeedback) {
    await service.sendFeedback(
      subject: 'engage.subject_better'.tr(),
      languageCode: context.locale.languageCode,
    );
  }
}
