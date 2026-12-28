import 'package:advice_log/services/similarity_service.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/domain_badge.dart';
import 'package:advice_log/widgets/formatters.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Shows earlier entries similar to the current one, helping spot patterns.
class RelatedEntriesCard extends StatelessWidget {
  const RelatedEntriesCard({
    super.key,
    required this.related,
    required this.onOpen,
  });

  final List<RelatedEntry> related;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // A Material surface (not a coloured box) so the rows' tap ripple shows.
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm + 4, left: 36),
      child: Material(
        color: scheme.surfaceContainerLowest,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
              child: Row(
                children: [
                  Icon(Icons.history, size: 18, color: scheme.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'chat.related_title'.plural(related.length),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
            for (final entry in related)
              ListTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                leading: DomainIcon(domain: entry.chat.domain, size: 32),
                title: Text(
                  entry.chat.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  [
                    Formatters.longDate(context, entry.chat.createdAt),
                    if (entry.chat.tag != null) entry.chat.tag!,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right, size: 20),
                onTap: () => onOpen(entry.chat.id),
              ),
            const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }
}
