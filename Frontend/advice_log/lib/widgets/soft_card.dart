import 'dart:math' as math;

import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// A floating card: large radius, soft shadow, no outline.
class SoftCard extends StatelessWidget {
  const SoftCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpacing.md + 2),
    this.onTap,
    this.color,
    this.gradient,
    this.semanticLabel,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color? color;
  final Gradient? gradient;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(AppRadius.card);
    final card = DecoratedBox(
      decoration: BoxDecoration(
        color: gradient == null
            ? (color ?? (dark ? scheme.surfaceContainer : Colors.white))
            : null,
        gradient: gradient,
        borderRadius: radius,
        boxShadow: softShadow(context),
        border: dark && gradient == null
            ? Border.all(color: scheme.outlineVariant.withValues(alpha: 0.35))
            : null,
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: onTap == null
            ? Padding(padding: padding, child: child)
            : InkWell(
                onTap: onTap,
                child: Padding(padding: padding, child: child),
              ),
      ),
    );
    if (semanticLabel == null) return card;
    return Semantics(label: semanticLabel, button: onTap != null, child: card);
  }
}

/// A section heading with an optional action ("See all").
class SectionTitle extends StatelessWidget {
  const SectionTitle({super.key, required this.title, this.action});

  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, AppSpacing.lg - 4, 0, AppSpacing.sm),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.2,
              ),
            ),
          ),
        ),
        ?action,
      ],
    ),
  );
}

/// The colour that goes with a health domain.
TopicColor topicOfDomain(HealthDomain d) => switch (d) {
  HealthDomain.sleep => TopicColor.sleep,
  HealthDomain.nutrition => TopicColor.drink,
  HealthDomain.fitness => TopicColor.move,
  HealthDomain.mental || HealthDomain.wellbeing => TopicColor.mood,
  HealthDomain.general || HealthDomain.medication => TopicColor.calm,
  _ => TopicColor.pain,
};

/// A small pill: a coloured dot or icon and a word.
class TopicPill extends StatelessWidget {
  const TopicPill({
    super.key,
    required this.topic,
    required this.label,
    this.icon,
  });

  final TopicColor topic;
  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final color = topic.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: topic.wash(context),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon ?? topic.icon, size: 14, color: color),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: scheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A card for something the app noticed: calm, the same for every topic.
/// A soft tint of the topic ([TopicColor.surface]) with dark text in light
/// mode, muted in dark mode; the topic only as the small chip. Never a
/// saturated or red surface: those are kept for safety.
class InsightCard extends StatelessWidget {
  const InsightCard({
    super.key,
    required this.topic,
    required this.text,
    this.badge,
    this.onTap,
    this.footer,
    this.secondLine,
  });

  final TopicColor topic;
  final String text;

  /// A second sentence under [text], shown only when it fits on one line.
  final String? secondLine;

  /// "In your doctor report".
  final String? badge;
  final VoidCallback? onTap;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final quiet = scheme.onSurfaceVariant;
    return SoftCard(
      onTap: onTap,
      padding: const EdgeInsets.all(AppSpacing.md + 2),
      color: topic.surface(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: TopicPill(topic: topic, label: topic.labelKey.tr()),
              ),
              const Spacer(),
              if (onTap != null)
                Icon(Icons.chevron_right, color: quiet, size: 20),
            ],
          ),
          const SizedBox(height: AppSpacing.sm + 2),
          Text(
            text,
            style: TextStyle(
              color: scheme.onSurface,
              fontSize: 17,
              fontWeight: FontWeight.w700,
              height: 1.3,
            ),
          ),
          if (secondLine case final line? when line.isNotEmpty)
            OneLineOrNothing(
              text: line,
              style: TextStyle(color: quiet, fontSize: 14, height: 1.3),
            ),
          if (badge != null) ...[
            const SizedBox(height: AppSpacing.sm + 2),
            Row(
              children: [
                Icon(Icons.description_outlined, size: 15, color: quiet),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    badge!,
                    style: TextStyle(
                      color: quiet,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
          ?footer,
        ],
      ),
    );
  }
}

/// A progress ring, like an activity ring: [value] from 0 to 1.
class ActivityRing extends StatelessWidget {
  const ActivityRing({
    super.key,
    required this.value,
    required this.color,
    this.size = 64,
    this.stroke = 9,
    this.child,
  });

  final double value;
  final Color color;
  final double size;
  final double stroke;
  final Widget? child;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(
      painter: _RingPainter(
        value: value.clamp(0, 1).toDouble(),
        color: color,
        track: color.withValues(alpha: 0.18),
        stroke: stroke,
      ),
      child: child == null ? null : Center(child: child),
    ),
  );
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.value,
    required this.color,
    required this.track,
    required this.stroke,
  });

  final double value;
  final Color color;
  final Color track;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(
      stroke / 2,
      stroke / 2,
      size.width - stroke,
      size.height - stroke,
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, math.pi * 2, false, paint..color = track);
    if (value > 0) {
      canvas.drawArc(
        rect,
        -math.pi / 2,
        math.pi * 2 * value,
        false,
        paint..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.value != value || old.color != color || old.stroke != stroke;
}

/// [text] on one line, or nothing at all when it doesn't fit: a second
/// sentence that is left for the detail rather than cut off.
class OneLineOrNothing extends StatelessWidget {
  const OneLineOrNothing({super.key, required this.text, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final style = DefaultTextStyle.of(context).style.merge(this.style);
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          maxLines: 1,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final fits = !painter.didExceedMaxLines;
        painter.dispose();
        if (!fits) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xs),
          child: Text(
            text,
            key: const Key('second_line'),
            style: style,
            maxLines: 1,
          ),
        );
      },
    );
  }
}
