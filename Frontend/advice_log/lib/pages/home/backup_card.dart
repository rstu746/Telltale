import 'package:advice_log/pages/settings/auto_backup_page.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/auto_backup_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/engagement_service.dart';
import 'package:advice_log/services/medicine_mentions.dart';
import 'package:advice_log/services/plan_moments.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/backup_actions.dart';
import 'package:advice_log/widgets/soft_card.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Once there is a diary worth keeping and no backup yet: it is only on
/// this phone, with a way to set one up. Gone for good after "Don't ask
/// again" or once a backup is set up or saved.
///
/// It waits when something else is asking: the question on opening the app
/// ([EngagementService]), a plan notice, or the offer to add a medicine.
class BackupCard extends StatefulWidget {
  const BackupCard({super.key, required this.entries, this.busy = false});

  /// How many entries there are.
  final int entries;

  /// Home is already asking something more important.
  final bool busy;

  static const int minEntries = 5;
  static const String dismissedKey = 'backupCardDismissed';

  @override
  State<BackupCard> createState() => _BackupCardState();
}

class _BackupCardState extends State<BackupCard> {
  bool get _show {
    if (widget.busy || widget.entries < BackupCard.minEntries) return false;
    if (!getIt.isRegistered<AutoBackupService>()) return false;
    if (Database.getSetting<bool>(BackupCard.dismissedKey) ?? false) {
      return false;
    }
    if (Database.getSetting<String>(BackupActions.savedKey) != null) {
      return false;
    }
    if (getIt<AutoBackupService>().status().on) return false;
    if (getIt.isRegistered<EngagementService>() &&
        getIt<EngagementService>().asking) {
      return false;
    }
    if (getIt.isRegistered<PlusService>()) {
      final moment = PlanMoments.due(getIt<PlusService>());
      // The quiet line after the trial is always there and asks nothing.
      if (moment != null && moment != PlanMoment.quietLine) return false;
    }
    if (getIt.isRegistered<MedicineRepository>()) {
      final meds = getIt<MedicineRepository>();
      if (MedicineMentions.next(meds.all()) != null) return false;
    }
    return true;
  }

  Future<void> _dismiss() async {
    await Database.setSetting(BackupCard.dismissedKey, true);
    if (mounted) setState(() {});
  }

  Future<void> _setUp() async {
    if (getIt<AutoBackupService>().folder.available) {
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const AutoBackupPage()));
    } else {
      // No folder to keep copies in on this phone: one file, saved now.
      await BackupActions.backUp(context);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    // Looked at again when a page on top closes, e.g. Me.
    ModalRoute.of(context);
    if (!_show) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: SoftCard(
        key: const Key('backup_card'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.phone_iphone, color: scheme.primary),
                const SizedBox(width: AppSpacing.sm + 4),
                Expanded(
                  child: Text(
                    'home.backup_only_here'.tr(),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                TextButton(
                  key: const Key('backup_card_no'),
                  onPressed: _dismiss,
                  child: Text('home.backup_no'.tr()),
                ),
                FilledButton.tonal(
                  key: const Key('backup_card_set_up'),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                  onPressed: _setUp,
                  child: Text('home.backup_set_up'.tr()),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
