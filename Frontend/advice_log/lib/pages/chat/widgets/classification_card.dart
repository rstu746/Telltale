import 'package:advice_log/models/chat.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/domain_badge.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// "Would you say this is best described as …?" — asks the user to confirm
/// or correct the automatic classification.
class ClassificationCard extends StatelessWidget {
  const ClassificationCard({
    super.key,
    required this.chat,
    required this.onConfirm,
    required this.onChange,
  });

  final Chat chat;
  final VoidCallback onConfirm;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm + 4, left: 36),
      padding: const EdgeInsets.all(AppSpacing.md - 2),
      decoration: BoxDecoration(
        color: chat.domain.color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: chat.domain.color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.label_outline,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'chat.classify_question'.tr(),
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm + 2),
          TopicBadges(chat: chat),
          const SizedBox(height: AppSpacing.md - 4),
          // Side by side when they fit, stacked with large text: a label
          // is never broken mid-word.
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: onConfirm,
                icon: const Icon(Icons.check, size: 18),
                label: Text('chat.classify_yes'.tr()),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: onChange,
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text('chat.classify_change'.tr()),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
