import 'dart:math' as math;

import 'package:advice_log/services/levels.dart';
import 'package:advice_log/services/local_format.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/formatters.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';

/// Series colours for the mood/energy chart (validated for colour-vision
/// deficiency separation; orange is low-contrast so the chart always shows a
/// legend with values).
class ChartColors {
  static Color mood(Brightness b) =>
      b == Brightness.light ? const Color(0xFF2A78D6) : const Color(0xFF3987E5);
  static Color energy(Brightness b) =>
      b == Brightness.light ? const Color(0xFFEB6834) : const Color(0xFFD95926);
}

/// Horizontal bars for counts per category (single hue: magnitude).
class HorizontalBarList extends StatelessWidget {
  const HorizontalBarList({super.key, required this.rows});

  final List<({IconData icon, Color iconColor, String label, int value})> rows;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final maxValue = rows.fold<int>(0, (m, r) => math.max(m, r.value));
    final scaler = MediaQuery.textScalerOf(context);
    // Large text: the bar goes under its name, so both keep their width.
    final stacked = scaler.scale(10) > 15;
    Widget bar(int value) => LayoutBuilder(
      builder: (context, constraints) => Align(
        alignment: Alignment.centerLeft,
        child: Container(
          height: 12,
          width: maxValue == 0
              ? 0
              : math.max(6, constraints.maxWidth * value / maxValue),
          decoration: BoxDecoration(
            color: scheme.primary,
            borderRadius: const BorderRadius.horizontal(
              right: Radius.circular(4),
            ),
          ),
        ),
      ),
    );
    Widget count(int value) => Text(
      '$value',
      textAlign: TextAlign.right,
      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
    );
    return Column(
      children: [
        for (final row in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: stacked
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(row.icon, size: 18, color: row.iconColor),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: Text(
                              row.label,
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                          count(row.value),
                        ],
                      ),
                      const SizedBox(height: 4),
                      bar(row.value),
                    ],
                  )
                : Row(
                    children: [
                      Icon(row.icon, size: 18, color: row.iconColor),
                      const SizedBox(width: AppSpacing.sm),
                      SizedBox(
                        width: scaler.scale(136),
                        child: Text(
                          row.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                      Expanded(child: bar(row.value)),
                      SizedBox(
                        width: scaler.scale(32),
                        child: count(row.value),
                      ),
                    ],
                  ),
          ),
      ],
    );
  }
}

/// Vertical bars of entries per day (or per week for long periods), each
/// with a tap/hover tooltip.
class ActivityBars extends StatelessWidget {
  const ActivityBars({super.key, required this.perDay, required this.end});

  final List<int> perDay;
  final DateTime end;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bucketSize = perDay.length > 31 ? 7 : 1;
    final buckets = <({int value, DateTime start})>[];
    final start = DateTime(
      end.year,
      end.month,
      end.day,
    ).subtract(Duration(days: perDay.length - 1));
    for (var i = 0; i < perDay.length; i += bucketSize) {
      final slice = perDay.sublist(i, math.min(i + bucketSize, perDay.length));
      buckets.add((
        value: slice.fold(0, (a, b) => a + b),
        start: start.add(Duration(days: i)),
      ));
    }
    final maxValue = buckets.fold<int>(1, (m, b) => math.max(m, b.value));
    final total = perDay.fold(0, (a, b) => a + b);

    // Read out as one sentence, not one bar at a time.
    return Semantics(
      label: 'insights.chart_activity'.tr(
        namedArgs: {
          'from': Formatters.shortDate(context, start),
          'to': Formatters.shortDate(context, end),
          'entries': 'insights.entries_count'.plural(total),
        },
      ),
      excludeSemantics: true,
      child: Column(
        children: [
          SizedBox(
            height: 90,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final bucket in buckets)
                  Expanded(
                    child: Tooltip(
                      triggerMode: TooltipTriggerMode.tap,
                      message:
                          '${bucketSize == 1 ? Formatters.shortDate(context, bucket.start) : 'insights.week_of'.tr(namedArgs: {'date': Formatters.shortDate(context, bucket.start)})}: '
                          '${'insights.entries_count'.plural(bucket.value)}',
                      child: Container(
                        // Full-height hit target, bar drawn at the bottom.
                        color: Colors.transparent,
                        alignment: Alignment.bottomCenter,
                        padding: const EdgeInsets.symmetric(horizontal: 1),
                        child: Container(
                          height: bucket.value == 0
                              ? 2
                              : 88 * bucket.value / maxValue,
                          decoration: BoxDecoration(
                            color: bucket.value == 0
                                ? scheme.outlineVariant
                                : scheme.primary,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(4),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: scheme.outlineVariant),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                Formatters.shortDate(context, start),
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
              Text(
                Formatters.shortDate(context, end),
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Mood and energy over time on one shared 0–10 axis. Tap or drag to inspect
/// a day.
class MoodEnergyChart extends StatefulWidget {
  const MoodEnergyChart({super.key, required this.checkIns});

  final List<CheckIn> checkIns;

  @override
  State<MoodEnergyChart> createState() => _MoodEnergyChartState();
}

class _MoodEnergyChartState extends State<MoodEnergyChart> {
  int? _selected;

  static const double _leftAxis = 22;

  void _select(Offset position, double width) {
    final n = widget.checkIns.length;
    if (n == 0) return;
    final plotWidth = width - _leftAxis;
    final x = (position.dx - _leftAxis).clamp(0, plotWidth);
    final index = n == 1 ? 0 : (x / plotWidth * (n - 1)).round();
    setState(() => _selected = index.clamp(0, n - 1));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final moodColor = ChartColors.mood(brightness);
    final energyColor = ChartColors.energy(brightness);
    final selected = _selected == null || _selected! >= widget.checkIns.length
        ? null
        : widget.checkIns[_selected!];
    final checkIns = widget.checkIns;
    String mean(int? Function(CheckIn) of) {
      final a = Levels.average(checkIns.map(of));
      return a == null
          ? '–'
          : LocalFormat.decimal(a, locale: context.locale.toString());
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 22),
          child: selected == null
              ? Text(
                  'insights.tap_hint'.tr(),
                  style: TextStyle(
                    fontSize: 12,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                )
              : Text(
                  '${Formatters.shortDate(context, selected.timestamp)} · '
                  '${'home.checkin_mood'.tr()} ${selected.mood ?? '–'}/10 · '
                  '${'home.checkin_energy'.tr()} ${selected.energy ?? '–'}/10',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
        ),
        LayoutBuilder(
          builder: (context, constraints) => Semantics(
            label: checkIns.isEmpty
                ? null
                : 'insights.chart_mood'.tr(
                    namedArgs: {
                      'from': Formatters.shortDate(
                        context,
                        checkIns.first.timestamp,
                      ),
                      'to': Formatters.shortDate(
                        context,
                        checkIns.last.timestamp,
                      ),
                      'mood': mean((c) => c.mood),
                      'energy': mean((c) => c.energy),
                    },
                  ),
            child: GestureDetector(
              onTapDown: (d) => _select(d.localPosition, constraints.maxWidth),
              onHorizontalDragUpdate: (d) =>
                  _select(d.localPosition, constraints.maxWidth),
              child: SizedBox(
                height: 150,
                width: constraints.maxWidth,
                child: CustomPaint(
                  painter: _LinePainter(
                    checkIns: widget.checkIns,
                    moodColor: moodColor,
                    energyColor: energyColor,
                    gridColor: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.6,
                    ),
                    labelColor: theme.colorScheme.onSurfaceVariant,
                    surface: theme.cardTheme.color ?? theme.colorScheme.surface,
                    selected: _selected,
                    leftAxis: _leftAxis,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter({
    required this.checkIns,
    required this.moodColor,
    required this.energyColor,
    required this.gridColor,
    required this.labelColor,
    required this.surface,
    required this.selected,
    required this.leftAxis,
  });

  final List<CheckIn> checkIns;
  final Color moodColor;
  final Color energyColor;
  final Color gridColor;
  final Color labelColor;
  final Color surface;
  final int? selected;
  final double leftAxis;

  @override
  void paint(Canvas canvas, Size size) {
    const top = 8.0;
    final bottom = size.height - 8;
    final plotWidth = size.width - leftAxis - 6;
    // Levels 0–10, 10 at the top.
    double yFor(int v) => bottom - v / Levels.max * (bottom - top);
    double xFor(int i) => checkIns.length == 1
        ? leftAxis + plotWidth / 2
        : leftAxis + i / (checkIns.length - 1) * plotWidth;

    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var v = 0; v <= Levels.max; v += 5) {
      final y = yFor(v);
      canvas.drawLine(Offset(leftAxis, y), Offset(size.width, y), grid);
      final tp = TextPainter(
        text: TextSpan(
          text: '$v',
          style: TextStyle(fontSize: 12, color: labelColor),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(4, y - tp.height / 2));
    }

    if (selected != null && selected! < checkIns.length) {
      final x = xFor(selected!);
      canvas.drawLine(
        Offset(x, top),
        Offset(x, bottom),
        Paint()
          ..color = labelColor.withValues(alpha: 0.5)
          ..strokeWidth = 1,
      );
    }

    void drawSeries(int? Function(CheckIn) value, Color color) {
      final line = Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round;
      // A day without this level is a gap, not a zero.
      final path = Path();
      var started = false;
      for (var i = 0; i < checkIns.length; i++) {
        final v = value(checkIns[i]);
        if (v == null) {
          started = false;
          continue;
        }
        final p = Offset(xFor(i), yFor(v));
        started ? path.lineTo(p.dx, p.dy) : path.moveTo(p.dx, p.dy);
        started = true;
      }
      canvas.drawPath(path, line);

      final showAll = checkIns.length <= 14;
      for (var i = 0; i < checkIns.length; i++) {
        if (!showAll && i != selected && i != checkIns.length - 1) continue;
        final v = value(checkIns[i]);
        if (v == null) continue;
        final p = Offset(xFor(i), yFor(v));
        canvas.drawCircle(p, 5.5, Paint()..color = surface);
        canvas.drawCircle(p, 4, Paint()..color = color);
      }
    }

    drawSeries((c) => c.energy, energyColor);
    drawSeries((c) => c.mood, moodColor);
  }

  @override
  bool shouldRepaint(covariant _LinePainter old) =>
      old.checkIns != checkIns ||
      old.selected != selected ||
      old.moodColor != moodColor;
}

class LegendDot extends StatelessWidget {
  const LegendDot({super.key, required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(fontSize: 12)),
      ],
    );
  }
}

/// Vertical bars of one device metric per day (weekly averages for long
/// periods), with an optional dashed line at the person's average. Days
/// without data are left empty rather than drawn as zero.
class MetricBars extends StatelessWidget {
  const MetricBars({
    super.key,
    required this.values,
    required this.end,
    required this.color,
    required this.format,
    this.average,
  });

  final List<double?> values;
  final DateTime end;
  final Color color;
  final String Function(double value) format;
  final double? average;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bucketSize = values.length > 31 ? 7 : 1;
    final start = DateTime(
      end.year,
      end.month,
      end.day,
    ).subtract(Duration(days: values.length - 1));
    final buckets = <({double? value, DateTime start})>[];
    for (var i = 0; i < values.length; i += bucketSize) {
      final slice = values
          .sublist(i, math.min(i + bucketSize, values.length))
          .nonNulls
          .toList();
      buckets.add((
        value: slice.isEmpty
            ? null
            : slice.fold<double>(0, (a, b) => a + b) / slice.length,
        start: start.add(Duration(days: i)),
      ));
    }
    final maxValue = math.max(
      buckets.fold<double>(0, (m, b) => math.max(m, b.value ?? 0)),
      average ?? 0,
    );
    const height = 88.0;
    final known = [
      for (final b in buckets)
        if (b.value != null) b,
    ];
    if (known.length == 1) {
      final only = known.single;
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: Text(
          'insights.chart_single'.tr(
            namedArgs: {
              'value': format(only.value!),
              'date': Formatters.shortDate(context, only.start),
            },
          ),
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
      );
    }
    final highest = known.fold<double>(0, (m, b) => math.max(m, b.value!));

    return Semantics(
      label: 'insights.chart_metric'.tr(
        namedArgs: {
          'from': Formatters.shortDate(context, start),
          'to': Formatters.shortDate(context, end),
          'average': format(
            average ??
                known.fold<double>(0, (a, b) => a + b.value!) / known.length,
          ),
          'highest': format(highest),
        },
      ),
      excludeSemantics: true,
      child: Column(
        children: [
          SizedBox(
            height: height + 2,
            child: Stack(
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final bucket in buckets)
                      Expanded(
                        child: Tooltip(
                          triggerMode: TooltipTriggerMode.tap,
                          message:
                              '${bucketSize == 1 ? Formatters.shortDate(context, bucket.start) : 'insights.week_of'.tr(namedArgs: {'date': Formatters.shortDate(context, bucket.start)})}: '
                              '${bucket.value == null ? 'health.no_value'.tr() : format(bucket.value!)}',
                          child: Container(
                            color: Colors.transparent,
                            alignment: Alignment.bottomCenter,
                            padding: const EdgeInsets.symmetric(horizontal: 1),
                            child: Container(
                              height: bucket.value == null || maxValue == 0
                                  ? 2
                                  : math.max(
                                      3,
                                      height * bucket.value! / maxValue,
                                    ),
                              decoration: BoxDecoration(
                                color: bucket.value == null
                                    ? scheme.outlineVariant
                                    : color,
                                borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(4),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                if (average != null && maxValue > 0)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: height * average! / maxValue,
                    child: IgnorePointer(
                      child: CustomPaint(
                        size: const Size.fromHeight(1),
                        painter: _DashPainter(scheme.onSurface),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: scheme.outlineVariant),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                Formatters.shortDate(context, start),
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
              Expanded(
                child: average == null
                    ? const SizedBox.shrink()
                    : Text(
                        'health.average'.tr(
                          namedArgs: {'value': format(average!)},
                        ),
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
              ),
              Text(
                Formatters.shortDate(context, end),
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DashPainter extends CustomPainter {
  _DashPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: 0.55)
      ..strokeWidth = 1;
    for (double x = 0; x < size.width; x += 7) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(math.min(x + 4, size.width), 0),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color;
}
