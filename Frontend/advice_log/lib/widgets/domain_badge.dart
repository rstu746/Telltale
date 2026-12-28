import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_names.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Coloured pill showing an entry's domain (and optionally its tag).
class DomainBadge extends StatelessWidget {
  const DomainBadge({
    super.key,
    required this.domain,
    this.tag,
    this.condition,
  });

  final HealthDomain domain;
  final String? tag;

  /// The long-term condition the user linked it to ("Back pain · POTS").
  final String? condition;

  @override
  Widget build(BuildContext context) {
    // The label says it all ("Rugpijn"); the icon and colour show the
    // category. "Pijn · Rugpijn" repeated itself and got cut off.
    // The complaint's one name, as in Insights, All symptoms and the
    // report ("Slecht slapen", not "Slechte slaap" here only).
    final name = ComplaintNames.ofTag(domain, tag, (k) => k.tr());
    // Part of a condition: under it, not called pain or an injury.
    final label = condition == null
        ? name
        : '$condition · ${ComplaintCounts.neutralName(Topic(domain, tag ?? ''), name)}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: domain.color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(domain.icon, size: 14, color: domain.color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                // Darker on light, lighter on dark: readable on both.
                color: Theme.of(context).brightness == Brightness.dark
                    ? Color.lerp(domain.color, Colors.white, 0.5)
                    : Color.lerp(domain.color, Colors.black, 0.35),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// All topics of an entry, the main one first. [compact] shows the main
/// topic and "+2" for the rest (for one-line places like the title bar).
class TopicBadges extends StatelessWidget {
  const TopicBadges({super.key, required this.chat, this.compact = false});

  final Chat chat;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (!chat.isClassified) return const SizedBox.shrink();
    final others = chat.otherTopics;
    String? linkOf(String? tag, HealthDomain d) =>
        chat.conditionLinks[ComplaintCounts.keyOf(
          chat.topics.firstWhere(
            (t) => t.domain == d && t.tag == (tag ?? ''),
            orElse: () => chat.topics.first,
          ),
        )];
    final main = DomainBadge(
      domain: chat.domain,
      tag: chat.tag,
      condition: linkOf(chat.tag, chat.domain),
    );
    if (others.isEmpty) return main;
    if (compact) {
      final scheme = Theme.of(context).colorScheme;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: main),
          const SizedBox(width: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(AppRadius.lg),
            ),
            child: Text(
              '+${others.length}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      );
    }
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        main,
        for (final t in others)
          DomainBadge(
            domain: t.domain,
            tag: t.tag.isEmpty ? null : t.tag,
            condition: chat.conditionLinks[ComplaintCounts.keyOf(t)],
          ),
      ],
    );
  }
}

/// Rounded square icon in the domain colour.
class DomainIcon extends StatelessWidget {
  const DomainIcon({super.key, required this.domain, this.size = 44});

  final HealthDomain domain;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: domain.color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(AppRadius.sm + 2),
      ),
      child: Icon(domain.icon, color: domain.color, size: size * 0.5),
    );
  }
}
