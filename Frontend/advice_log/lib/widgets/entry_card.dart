import 'package:advice_log/models/chat.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/levels.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/domain_badge.dart';
import 'package:advice_log/widgets/formatters.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Summary card for a log entry, used on the Today and Journal tabs.
class EntryCard extends StatelessWidget {
  const EntryCard({
    super.key,
    required this.chat,
    required this.onTap,
    this.below,
  });

  final Chat chat;
  final VoidCallback onTap;

  /// Shown under the date: the entry's pieces, on History.
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rated = getIt.isRegistered<ChatRepository>()
        ? getIt<ChatRepository>().givenSeverity(chat)
        : null;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DomainIcon(domain: chat.domain),
              const SizedBox(width: AppSpacing.md - 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      chat.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (chat.isClassified) TopicBadges(chat: chat),
                        if (rated != null) _SeverityDots(severity: rated),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      Formatters.relativeDate(context, chat.createdAt),
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (below case final b?) ...[
                      const SizedBox(height: AppSpacing.sm),
                      b,
                    ],
                  ],
                ),
              ),
              // An unconfirmed category is asked about in the entry
              // itself ("Check category"), not with a "?" on every card.
            ],
          ),
        ),
      ),
    );
  }
}

class _SeverityDots extends StatelessWidget {
  const _SeverityDots({required this.severity});

  /// 0–10, as the user rated it (10 worst).
  final int severity;

  @override
  Widget build(BuildContext context) {
    final color = MainColors.forScale(6 - Levels.step(severity));
    return Semantics(
      label: 'chat.severity_value'.tr(namedArgs: {'value': '$severity'}),
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color),
        ),
        child: Text(
          '$severity/10',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      ),
    );
  }
}
