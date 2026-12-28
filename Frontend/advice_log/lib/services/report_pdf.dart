import 'dart:typed_data';

import 'package:advice_log/services/report_builder.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// The doctor report as a PDF: the same text as the copied report, laid
/// out with headings, bullets, entries and the readings as a real table.
///
/// The text stays the one source, so the PDF never says something the
/// text does not. Uses the built-in Helvetica (no font in the app, small
/// files); characters it cannot draw are replaced or left out.
class ReportPdf {
  ReportPdf._();

  static final PdfColor _ink = PdfColor.fromInt(0xFF1F2933);
  static final PdfColor _muted = PdfColor.fromInt(0xFF5F6B76);
  static final PdfColor _accent = PdfColor.fromInt(0xFF2F6B5E);
  static final PdfColor _rule = PdfColor.fromInt(0xFFD5DADF);
  static final PdfColor _band = PdfColor.fromInt(0xFFEFF4F2);

  /// Helvetica here draws Latin-1; the rest is replaced or left out.
  static const Map<String, String> _replace = {
    '→': '->',
    '←': '<-',
    '≥': '>=',
    '≤': '<=',
    '≈': '~',
    '−': '-',
    '‐': '-',
    '‑': '-',
    '–': '-',
    '—': '-',
    '‘': "'",
    '’': "'",
    '‚': "'",
    '“': '"',
    '”': '"',
    '„': '"',
    '…': '...',
    '•': '·',
    '€': 'EUR',
    '\u00a0': ' ',
    '\u202f': ' ',
    '\u2009': ' ',
  };

  /// [text] with only what Helvetica can draw (emoji and the invisible
  /// marker of follow-up updates are dropped).
  static String clean(String text) {
    final b = StringBuffer();
    for (final rune in text.runes) {
      final ch = String.fromCharCode(rune);
      if (_replace[ch] case final r?) {
        b.write(r);
      } else if (rune == 0x09 ||
          rune == 0x0a ||
          (rune >= 0x20 && rune < 0x7f) ||
          (rune >= 0xa1 && rune <= 0xff)) {
        b.write(ch);
      }
    }
    return b.toString();
  }

  static bool _isHeading(String l) =>
      l.length < 90 &&
      l.contains(RegExp(r'[A-ZÀ-Þ]')) &&
      l == l.toUpperCase() &&
      !l.startsWith('-') &&
      !l.startsWith('[') &&
      !RegExp(r'^\d+\.').hasMatch(l);

  /// The PDF of [text] (from [ReportBuilder.build]); [table] and [tables]
  /// are the tables of that build (readings, own trackers), each drawn as
  /// a table under its heading; [extras] are drawings (a chart) placed
  /// under the heading they are keyed by.
  static Future<Uint8List> build(
    String text, {
    ReportTable? table,
    List<ReportTable> tables = const [],
    String footer = '',
    String? newPageBefore,
    Map<String, pw.Widget> extras = const {},
  }) async {
    final allTables = [?table, ...tables];
    final lines = clean(text).split('\n');
    final title = lines.isEmpty ? '' : lines.first.trim();
    final body = <pw.Widget>[];
    final base = pw.TextStyle(fontSize: 10, color: _ink, lineSpacing: 1.5);

    pw.Widget para(String t, {double indent = 0, pw.TextStyle? style}) =>
        pw.Padding(
          padding: pw.EdgeInsets.only(left: indent, bottom: 3),
          child: pw.Text(t, style: style ?? base),
        );

    pw.Widget bullet(String t, {double indent = 0, String? mark}) => pw.Padding(
      padding: pw.EdgeInsets.only(left: indent, bottom: 3),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(
            width: 14,
            child: mark != null
                ? pw.Text(mark, style: base.copyWith(color: _accent))
                : pw.Padding(
                    padding: const pw.EdgeInsets.only(top: 4.5, left: 1),
                    child: pw.Align(
                      alignment: pw.Alignment.topLeft,
                      child: pw.Container(
                        width: 3.2,
                        height: 3.2,
                        decoration: pw.BoxDecoration(
                          color: _accent,
                          shape: pw.BoxShape.circle,
                        ),
                      ),
                    ),
                  ),
          ),
          pw.Expanded(child: pw.Text(t, style: base)),
        ],
      ),
    );

    var i = 1;
    // "=====" under the title.
    if (i < lines.length && RegExp(r'^=+$').hasMatch(lines[i].trim())) i++;
    // Name, period and date: small, under the title.
    final meta = <String>[];
    while (i < lines.length && lines[i].trim().isNotEmpty) {
      meta.add(lines[i].trim());
      i++;
    }
    var afterRule = false;
    for (; i < lines.length; i++) {
      final raw = lines[i];
      final l = raw.trim();
      if (l.isEmpty) {
        body.add(pw.SizedBox(height: 4));
        continue;
      }
      if (l == '—' || l == '-') {
        body.add(pw.Divider(color: _rule, thickness: 0.6, height: 16));
        afterRule = true;
        continue;
      }
      if (afterRule) {
        body.add(para(l, style: base.copyWith(fontSize: 8.5, color: _muted)));
        continue;
      }
      if (_isHeading(l)) {
        // Page 2 of the GP report starts on a new page.
        if (newPageBefore != null && l == clean(newPageBefore).trim()) {
          body.add(pw.NewPage());
        }
        body.add(
          pw.Container(
            margin: const pw.EdgeInsets.only(top: 8, bottom: 5),
            padding: const pw.EdgeInsets.only(bottom: 3),
            decoration: pw.BoxDecoration(
              border: pw.Border(
                bottom: pw.BorderSide(color: _rule, width: 0.6),
              ),
            ),
            child: pw.Text(
              l,
              style: pw.TextStyle(
                fontSize: 11,
                fontWeight: pw.FontWeight.bold,
                color: _accent,
                letterSpacing: 0.6,
              ),
            ),
          ),
        );
        final found = allTables
            .where((t) => l == clean(t.title).trim())
            .firstOrNull;
        if (found != null) {
          // Its note, then the rows the text lays out with spaces.
          if (i + 1 < lines.length && lines[i + 1].trim().isNotEmpty) {
            body.add(
              para(
                lines[i + 1].trim(),
                style: base.copyWith(color: _muted, fontSize: 9),
              ),
            );
          }
          i += 1 + 1 + found.rows.length;
          body.add(_table(found, base));
          body.add(pw.SizedBox(height: 6));
        }
        // A drawing (a chart) that goes under this heading.
        if (extras[l] case final extra?) body.add(extra);
        continue;
      }
      if (l.startsWith('[') && l.contains(']')) {
        // An entry: its date and title.
        final end = l.indexOf(']');
        body.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 6, bottom: 2),
            child: pw.RichText(
              text: pw.TextSpan(
                children: [
                  pw.TextSpan(
                    text: '${l.substring(1, end)}   ',
                    style: base.copyWith(color: _muted),
                  ),
                  pw.TextSpan(
                    text: l.substring(end + 1).trim(),
                    style: base.copyWith(fontWeight: pw.FontWeight.bold),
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
        body.add(bullet(l.substring(2), indent: indent >= 2 ? 16 : 0));
      } else if (RegExp(r'^(\d+)\.\s').firstMatch(l) case final m?) {
        body.add(
          bullet(
            l.substring(m.end),
            indent: indent >= 2 ? 16 : 0,
            mark: '${m.group(1)}.',
          ),
        );
      } else if (indent >= 2) {
        body.add(para(l, indent: 14, style: base.copyWith(color: _muted)));
      } else {
        body.add(para(l));
      }
    }

    final doc = pw.Document(title: title);
    doc.addPage(
      pw.MultiPage(
        // A year of entries runs to many pages.
        maxPages: 400,
        pageFormat: PdfPageFormat.a4.copyWith(
          marginLeft: 48,
          marginRight: 48,
          marginTop: 44,
          marginBottom: 44,
        ),
        header: (context) => context.pageNumber == 1
            ? pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    title,
                    style: pw.TextStyle(
                      fontSize: 17,
                      fontWeight: pw.FontWeight.bold,
                      color: _ink,
                      letterSpacing: 0.4,
                    ),
                  ),
                  pw.SizedBox(height: 6),
                  for (final m in meta)
                    pw.Text(m, style: base.copyWith(color: _muted)),
                  pw.SizedBox(height: 10),
                ],
              )
            : pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 10),
                child: pw.Text(
                  title,
                  style: base.copyWith(color: _muted, fontSize: 8.5),
                ),
              ),
        footer: (context) => pw.Row(
          children: [
            pw.Expanded(
              child: pw.Text(
                clean(footer),
                style: base.copyWith(color: _muted, fontSize: 8),
              ),
            ),
            pw.Text(
              '${context.pageNumber} / ${context.pagesCount}',
              style: base.copyWith(color: _muted, fontSize: 8),
            ),
          ],
        ),
        build: (context) => body,
      ),
    );
    return doc.save();
  }

  static pw.Widget _table(ReportTable t, pw.TextStyle base) {
    final last = t.boldLastRow ? t.rows.length - 1 : -1;
    return pw.Table(
      border: pw.TableBorder(
        horizontalInside: pw.BorderSide(color: _rule, width: 0.5),
        bottom: pw.BorderSide(color: _rule, width: 0.5),
      ),
      columnWidths: {0: pw.FlexColumnWidth(t.calendar ? 1 : 1.6)},
      defaultColumnWidth: const pw.FlexColumnWidth(),
      children: [
        pw.TableRow(
          decoration: pw.BoxDecoration(color: _band),
          children: [
            for (final h in t.header)
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 5,
                  vertical: 4,
                ),
                child: pw.Text(
                  clean(h),
                  style: base.copyWith(
                    fontSize: 9,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),
          ],
        ),
        for (final (r, row) in t.rows.indexed)
          pw.TableRow(
            children: [
              for (final cell in row)
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 3,
                  ),
                  child: pw.Text(
                    clean(cell),
                    style: base.copyWith(
                      fontSize: 9,
                      // The average row last, in bold.
                      fontWeight: r == last ? pw.FontWeight.bold : null,
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
