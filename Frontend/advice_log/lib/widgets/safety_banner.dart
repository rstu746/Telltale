import 'package:advice_log/services/safety_service.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:advice_log/services/translator.dart';
import 'package:flutter/material.dart';

/// Prominent banner pointing to urgent help when a message describes a
/// possible emergency or crisis.
///
/// With [onDismiss], an emergency (never a crisis) shows "This wasn't an
/// emergency": after a confirm, the alarm comes off this entry's report,
/// list and counts, and a dated note stays on the entry.
class SafetyBanner extends StatelessWidget {
  const SafetyBanner({super.key, required this.level, this.onDismiss});

  final SafetyLevel level;
  final VoidCallback? onDismiss;

  Future<void> _confirm(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('safety2.dismiss_title'.tr()),
        content: Text(defaultTranslate('safety2.dismiss_body')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('common.cancel'.tr()),
          ),
          TextButton(
            key: const Key('confirm_dismiss_alarm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text('safety2.dismiss_confirm'.tr()),
          ),
        ],
      ),
    );
    if (ok == true) onDismiss?.call();
  }

  @override
  Widget build(BuildContext context) {
    if (level == SafetyLevel.none) return const SizedBox.shrink();
    final isCrisis = level == SafetyLevel.crisis;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        0,
      ),
      padding: const EdgeInsets.all(AppSpacing.md - 4),
      decoration: BoxDecoration(
        color: MainColors.errorRed.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: MainColors.errorRed.withValues(alpha: 0.5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isCrisis ? Icons.favorite : Icons.emergency,
            color: MainColors.errorRed,
          ),
          const SizedBox(width: AppSpacing.sm + 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  (isCrisis ? 'safety.crisis_title' : 'safety.emergency_title')
                      .tr(),
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: MainColors.errorRed,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  defaultTranslate(
                    isCrisis ? 'safety.crisis_body' : 'safety.emergency_body',
                  ),
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.35,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
                if (!isCrisis && onDismiss != null)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      key: const Key('dismiss_alarm'),
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        foregroundColor: MainColors.errorRed,
                      ),
                      onPressed: () => _confirm(context),
                      child: Text('safety2.dismiss'.tr()),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
