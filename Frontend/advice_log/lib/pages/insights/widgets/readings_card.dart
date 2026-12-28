import 'dart:math' as math;

import 'package:advice_log/services/readings.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/formatters.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';

/// The readings written in the journal in the period (blood pressure,
/// pulse, glucose, temperature): per kind the latest, how many, the
/// average and a chart of the user's own numbers (a large one for blood
/// pressure). It shows; it never compares with a reference value or says
/// whether a number is good or bad. That is for the doctor.
class ReadingsCard extends StatelessWidget {
  const ReadingsCard({
    super.key,
    required this.readings,
    required this.from,
    required this.to,
    this.glucoseCondition,
  });

  final List<ReadingSummary> readings;
  final DateTime from;
  final DateTime to;

  /// The long-term condition glucose belongs to ("Diabetes type 2").
  final String? glucoseCondition;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      // The chart, the reference and its link each read out on their own.
      semanticContainer: false,
      margin: const EdgeInsets.only(top: AppSpacing.md - 4),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.monitor_heart_outlined, color: scheme.primary),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'readings.title'.tr(),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              'readings.intro'.tr(),
              style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
            ),
            for (final (i, s) in readings.indexed) ...[
              if (i > 0) const Divider(height: AppSpacing.lg),
              if (i == 0) const SizedBox(height: AppSpacing.md - 4),
              _ReadingRow(
                summary: s,
                from: from,
                to: to,
                condition: s.kind == ReadingKind.glucose
                    ? glucoseCondition
                    : null,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReadingRow extends StatelessWidget {
  const _ReadingRow({
    required this.summary,
    required this.from,
    required this.to,
    this.condition,
  });

  final ReadingSummary summary;
  final DateTime from;
  final DateTime to;
  final String? condition;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final language = context.locale.languageCode;
    final s = summary;
    final kind = s.kind.name;
    String value(Reading r) => Readings.number(r, languageCode: language);
    final name = 'readings.kind_$kind'.tr();
    final title = condition == null
        ? name
        : 'readings.part_of'.tr(
            namedArgs: {'kind': name, 'condition': condition!},
          );
    final count = s.count == 1
        ? 'readings.count_one'.tr()
        : 'readings.count_other'.tr(namedArgs: {'count': '${s.count}'});
    final average = 'readings.average'.tr(
      namedArgs: {'value': value(s.average)},
    );
    final large = s.kind == ReadingKind.bloodPressure;
    final textScaler = MediaQuery.textScalerOf(context);
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // A Wrap: at large text the value goes under the name instead of
        // squeezing it ("Bloe-ddru-k").
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.end,
          spacing: AppSpacing.sm,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            // One text, so the unit wraps under the value at large text
            // instead of overflowing.
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: value(s.latest),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  TextSpan(
                    text: ' ${'readings.unit_$kind'.tr()}',
                    style: muted,
                  ),
                ],
              ),
            ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                [
                  count,
                  average,
                  if (s.kind == ReadingKind.temperature && s.count > 1)
                    'readings.highest'.tr(
                      namedArgs: {'value': value(s.highest)},
                    ),
                ].join(' · '),
                style: muted,
              ),
            ),
            Text('readings.latest'.tr(), style: muted),
          ],
        ),
        // One reading is the number above: no plot with a single dot.
        if (s.count > 1) ...[
          const SizedBox(height: AppSpacing.sm),
          Semantics(
            label: 'readings.chart'.tr(
              namedArgs: {
                'kind': title,
                'count': count,
                'from': Formatters.shortDate(
                  context,
                  s.readings.first.at ?? from,
                ),
                'to': Formatters.shortDate(context, s.latest.at ?? to),
                'latest': value(s.latest),
                'average': average,
              },
            ),
            excludeSemantics: true,
            child: SizedBox(
              // Blood pressure gets a large chart with its numbers on the
              // side, growing with the text size.
              height: large ? textScaler.scale(180).clamp(180.0, 340.0) : 56,
              width: double.infinity,
              child: CustomPaint(
                painter: _Sparkline(
                  readings: s.readings,
                  from: from,
                  to: to,
                  line: scheme.primary,
                  second: scheme.tertiary,
                  surface: Theme.of(context).cardTheme.color ?? scheme.surface,
                  axis: large
                      ? TextStyle(
                          fontSize: textScaler.scale(12),
                          color: scheme.onSurfaceVariant,
                        )
                      : null,
                ),
              ),
            ),
          ),
          if (large) ...[
            const SizedBox(height: 4),
            Wrap(
              spacing: AppSpacing.md,
              runSpacing: 4,
              children: [
                _Legend(
                  color: scheme.primary,
                  label: 'readings2.legend_upper'.tr(),
                ),
                _Legend(
                  color: scheme.tertiary,
                  label: 'readings2.legend_lower'.tr(),
                ),
              ],
            ),
          ],
        ],
      ],
    );
  }
}

/// A colour dot with what it stands for.
class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 6),
      Flexible(child: Text(label, style: const TextStyle(fontSize: 13))),
    ],
  );
}

/// The readings over the period as a line (two for blood pressure). With
/// an [axis] style, the lowest and highest values are written on the left.
class _Sparkline extends CustomPainter {
  _Sparkline({
    required this.readings,
    required this.from,
    required this.to,
    required this.line,
    required this.second,
    required this.surface,
    this.axis,
  });

  final TextStyle? axis;
  final List<Reading> readings;
  final DateTime from;
  final DateTime to;
  final Color line;
  final Color second;
  final Color surface;

  @override
  void paint(Canvas canvas, Size size) {
    if (readings.isEmpty) return;
    final values = [
      for (final r in readings) ...[r.value, ?r.lower],
    ];
    var lo = values.reduce(math.min);
    var hi = values.reduce(math.max);
    if (hi - lo < 1) {
      lo -= 1;
      hi += 1;
    }
    final pad = axis == null ? 6.0 : (axis!.fontSize ?? 12) * 0.8 + 4;
    TextPainter label(num v) => TextPainter(
      text: TextSpan(text: '${v.round()}', style: axis),
      textDirection: TextDirection.ltr,
    )..layout();
    final ticks = axis == null ? const <double>[] : {lo, hi}.toList();
    final left = axis == null
        ? pad
        : ticks.map((t) => label(t).width).fold(0.0, math.max) + 8;
    final span = to.difference(from).inMinutes.clamp(1, 1 << 30);
    double x(Reading r) {
      final t = (r.at ?? to).difference(from).inMinutes / span;
      return left + t.clamp(0.0, 1.0) * (size.width - left - 6);
    }

    double y(double v) =>
        size.height - pad - (v - lo) / (hi - lo) * (size.height - 2 * pad);

    for (final t in ticks) {
      final p = label(t);
      p.paint(canvas, Offset(0, y(t) - p.height / 2));
    }

    void series(double? Function(Reading) pick, Color color) {
      final points = [
        for (final r in readings)
          if (pick(r) case final v?) Offset(x(r), y(v)),
      ];
      if (points.isEmpty) return;
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (final p in points.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
      for (final p in points) {
        canvas.drawCircle(p, 4, Paint()..color = surface);
        canvas.drawCircle(p, 3, Paint()..color = color);
      }
    }

    series((r) => r.lower, second);
    series((r) => r.value, line);
  }

  @override
  bool shouldRepaint(covariant _Sparkline old) =>
      old.readings != readings ||
      old.line != line ||
      old.from != from ||
      old.axis != axis;
}
