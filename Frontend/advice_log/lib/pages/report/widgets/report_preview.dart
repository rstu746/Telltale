import 'dart:math';

import 'package:advice_log/services/report_builder.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// The report text laid out in the app's own type: headings, bullets,
/// entries and the readings as a table, the way the PDF shows it. The text
/// that is copied or shared stays exactly [text].
class ReportPreview extends StatelessWidget {
  const ReportPreview({
    super.key,
    required this.text,
    this.table,
    this.tables = const [],
  });

  /// From [ReportBuilder.build].
  final String text;

  /// The readings of [text] as cells, drawn as a table under its heading.
  final ReportTable? table;

  /// More tables of [text] (own trackers), each under its heading.
  final List<ReportTable> tables;

  static bool _isHeading(String l) =>
      l.length < 90 &&
      l.contains(RegExp(r'[A-ZÀ-Þ]')) &&
      l == l.toUpperCase() &&
      !l.startsWith('-') &&
      !l.startsWith('[') &&
      !RegExp(r'^\d+\.').hasMatch(l);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final base = theme.textTheme.bodyMedium!.copyWith(height: 1.4);
    final muted = base.copyWith(color: scheme.onSurfaceVariant);
    final small = muted.copyWith(fontSize: 13);
    final lines = text.split('\n');
    final out = <Widget>[];

    Widget para(String t, {double indent = 0, TextStyle? style}) => Padding(
      padding: EdgeInsets.only(left: indent, bottom: 2),
      child: Text(t, style: style ?? base),
    );
    Widget bullet(String t, {double indent = 0, String mark = '•'}) => Padding(
      padding: EdgeInsets.only(left: indent, bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // "10." fits at large text too.
          ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: MediaQuery.textScalerOf(context).scale(26),
            ),
            child: Text(mark, style: base.copyWith(color: scheme.primary)),
          ),
          const SizedBox(width: 4),
          Expanded(child: Text(t, style: base)),
        ],
      ),
    );

    var i = 0;
    if (lines.isNotEmpty) {
      out.add(
        Text(
          // The text shouts its title for plain-text mail; not here.
          lines.first.trim() == 'gp.title'.tr().toUpperCase()
              ? 'gp.title'.tr()
              : lines.first.trim(),
          style: theme.textTheme.titleMedium!.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
      );
      i = 1;
    }
    // "=====" under the title.
    if (i < lines.length && RegExp(r'^=+$').hasMatch(lines[i].trim())) i++;
    // Name, period and date: small, under the title.
    while (i < lines.length && lines[i].trim().isNotEmpty) {
      out.add(Text(lines[i].trim(), style: small));
      i++;
    }
    var afterRule = false;
    for (; i < lines.length; i++) {
      final raw = lines[i];
      final l = raw.trim();
      if (l.isEmpty) {
        out.add(const SizedBox(height: AppSpacing.sm));
        continue;
      }
      if (l == '—' || l == '-') {
        out.add(const Divider(height: AppSpacing.lg));
        afterRule = true;
        continue;
      }
      if (afterRule) {
        out.add(para(l, style: small));
        continue;
      }
      if (_isHeading(l)) {
        out.add(
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs, bottom: 6),
            child: Semantics(
              header: true,
              child: Text(
                l,
                style: base.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                  color: scheme.primary,
                ),
              ),
            ),
          ),
        );
        final t = [
          ?table,
          ...tables,
        ].where((t) => l == t.title.trim()).firstOrNull;
        if (t != null) {
          // Its note, then the rows the text lays out with spaces.
          if (i + 1 < lines.length && lines[i + 1].trim().isNotEmpty) {
            out.add(para(lines[i + 1].trim(), style: small));
          }
          i += 1 + 1 + t.rows.length;
          out.add(_ReadingsTable(table: t, style: base));
          out.add(const SizedBox(height: 6));
        }
        continue;
      }
      if (l.startsWith('[') && l.contains(']')) {
        // An entry: its date and title.
        final end = l.indexOf(']');
        out.add(
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 2),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: '${l.substring(1, end)}  ', style: muted),
                  TextSpan(
                    text: l.substring(end + 1).trim(),
                    style: base.copyWith(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ),
        );
        continue;
      }
      final indent = raw.length - raw.trimLeft().length;
      if (l.startsWith('- ')) {
        out.add(bullet(l.substring(2), indent: indent >= 2 ? 16 : 0));
      } else if (RegExp(r'^(\d+)\.\s').firstMatch(l) case final m?) {
        out.add(
          bullet(
            l.substring(m.end),
            indent: indent >= 2 ? 16 : 0,
            mark: '${m.group(1)}.',
          ),
        );
      } else if (indent >= 2) {
        out.add(para(l, indent: 14, style: muted));
      } else {
        out.add(para(l));
      }
    }

    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: out,
      ),
    );
  }
}

class _ReadingsTable extends StatelessWidget {
  const _ReadingsTable({required this.table, required this.style});

  final ReportTable table;
  final TextStyle style;

  static const double _gap = 6;

  @override
  Widget build(BuildContext context) {
    if (table.calendar) return _calendar(context);
    if (!table.fit) return _scrolling(context);
    return LayoutBuilder(
      builder: (context, box) {
        final scaler = MediaQuery.textScalerOf(context);
        final direction = Directionality.of(context);
        final last = table.header.length - 1;
        final lines = [table.header, ...table.rows];
        // What each column needs: its longest word in the first and last,
        // which may wrap; its longest cell in the others.
        double need(int c, TextStyle small, {bool whole = false}) {
          var most = 0.0;
          for (final (r, cells) in lines.indexed) {
            final wraps = !whole && (c == 0 || c == last);
            for (final t in wraps ? cells[c].split(' ') : [cells[c]]) {
              final painter = TextPainter(
                text: TextSpan(
                  text: t,
                  style: DefaultTextStyle.of(
                    context,
                  ).style.merge(small).merge(r == 0 ? _bold : null),
                ),
                textScaler: scaler,
                textDirection: direction,
              )..layout();
              if (painter.width > most) most = painter.width;
              painter.dispose();
            }
          }
          return most.ceilToDouble() + 1 + (c == last ? 0 : _gap);
        }

        for (final size in const [12.5, 11.5]) {
          final small = style.copyWith(fontSize: size);
          final needs = [for (var c = 0; c <= last; c++) need(c, small)];
          final spare = box.maxWidth - needs.reduce((a, b) => a + b);
          if (spare < 0) continue;
          // The first column on one line where it can, the last gets the rest.
          final first = min(spare, need(0, small, whole: true) - needs[0]);
          needs[0] += first;
          needs[last] += spare - first;
          return _grid(context, small, _gap, {
            for (final (c, width) in needs.indexed) c: FixedColumnWidth(width),
          });
        }
        // A very long word or very large text: sideways, as the readings.
        return _scrolling(context);
      },
    );
  }

  /// The days under their weekday, all seven as wide; a day with something
  /// noted is tinted, with its letters under the number.
  Widget _calendar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final small = style.copyWith(fontSize: 12.5, height: 1.25);
    Widget day(String text) {
      final parts = text.split(' ');
      final noted = parts.length > 1;
      return Container(
        margin: const EdgeInsets.all(1.5),
        padding: const EdgeInsets.symmetric(vertical: 3),
        constraints: const BoxConstraints(minHeight: 38),
        decoration: noted
            ? BoxDecoration(
                color: scheme.primaryContainer,
                borderRadius: BorderRadius.circular(8),
              )
            : null,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.topCenter,
          child: Text.rich(
            TextSpan(
              text: parts.first,
              children: [
                if (noted)
                  TextSpan(
                    text: '\n${parts.skip(1).join(' ')}',
                    style: _bold.copyWith(color: scheme.onPrimaryContainer),
                  ),
              ],
            ),
            textAlign: TextAlign.center,
            style: noted
                ? small.copyWith(color: scheme.onPrimaryContainer)
                : small,
          ),
        ),
      );
    }

    return Table(
      defaultColumnWidth: const FlexColumnWidth(),
      children: [
        TableRow(
          children: [
            for (final h in table.header)
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(h, style: small.merge(_bold)),
              ),
          ],
        ),
        for (final week in table.rows)
          TableRow(children: [for (final d in week) day(d)]),
      ],
    );
  }

  static const TextStyle _bold = TextStyle(fontWeight: FontWeight.w700);

  Widget _scrolling(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: _grid(context, style, AppSpacing.md, null),
  );

  Widget _grid(
    BuildContext context,
    TextStyle style,
    double gap,
    Map<int, TableColumnWidth>? widths,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final lastRow = table.boldLastRow ? table.rows.length - 1 : -1;
    TableRow row(List<String> cells, {bool bold = false}) => TableRow(
      children: [
        for (final (c, t) in cells.indexed)
          Padding(
            padding: EdgeInsets.fromLTRB(
              0,
              4,
              widths != null && c == cells.length - 1 ? 0 : gap,
              4,
            ),
            child: Text(t, style: bold ? style.merge(_bold) : style),
          ),
      ],
    );
    return Table(
      columnWidths: widths,
      defaultColumnWidth: const IntrinsicColumnWidth(),
      border: TableBorder(
        horizontalInside: BorderSide(color: scheme.outlineVariant),
      ),
      children: [
        row(table.header, bold: true),
        for (final (r, cells) in table.rows.indexed)
          row(cells, bold: r == lastRow),
      ],
    );
  }
}
