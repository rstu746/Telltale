import 'package:advice_log/services/patterns/link_reactions.dart';
import 'package:advice_log/services/patterns/pattern_reader.dart';
import 'package:advice_log/services/patterns/spotted_patterns.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// "Sounds right" / "Not sure" / "Doesn't fit me" under a noticed link.
/// "Doesn't fit me" hides the complaint and the thing together for good
/// (Everything noticed can show it again); "Sounds right" goes into the
/// doctor report. [light]: white, on a coloured card.
class LinkReactRow extends StatefulWidget {
  const LinkReactRow({super.key, required this.link, this.light = false});

  final SpottedLink link;
  final bool light;

  @override
  State<LinkReactRow> createState() => _LinkReactRowState();
}

class _LinkReactRowState extends State<LinkReactRow> {
  late LinkReaction? _now = LinkReactions.of(widget.link.id);

  Future<void> _react(LinkReaction r) async {
    final next = _now == r && r != LinkReaction.hidden ? null : r;
    await LinkReactions.set(widget.link, next);
    if (!mounted) return;
    setState(() => _now = next);
    // Home, Everything noticed, the receipts and the report read it again.
    SpottedLinks.changed.value++;
    if (next == LinkReaction.hidden) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        SnackBar(
          content: Text('react.hidden_note'.tr()),
          // Goes by itself, "Undo" or not: it is reversible in Everything
          // noticed too.
          persist: false,
          action: SnackBarAction(
            label: 'react.undo'.tr(),
            onPressed: () async {
              await LinkReactions.set(widget.link, null);
              SpottedLinks.changed.value++;
            },
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = widget.light ? Colors.white : scheme.primary;
    Widget button(LinkReaction r, String key) {
      final on = _now == r;
      return TextButton(
        key: Key('react_${r.name}'),
        style: TextButton.styleFrom(
          foregroundColor: fg,
          backgroundColor: on
              ? fg.withValues(alpha: widget.light ? 0.22 : 0.12)
              : null,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(48, 40),
          visualDensity: VisualDensity.compact,
        ),
        onPressed: () => _react(r),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (on) ...[
              Icon(Icons.check, size: 16, color: fg),
              const SizedBox(width: 4),
            ],
            Text(
              key.tr(),
              style: TextStyle(
                fontWeight: on ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Semantics(
        container: true,
        label: 'react.label'.tr(),
        child: Wrap(
          spacing: AppSpacing.xs,
          runSpacing: 0,
          children: [
            button(LinkReaction.right, 'react.right'),
            button(LinkReaction.unsure, 'react.unsure'),
            button(LinkReaction.hidden, 'react.hidden'),
          ],
        ),
      ),
    );
  }
}
