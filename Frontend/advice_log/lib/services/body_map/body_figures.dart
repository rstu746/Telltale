import 'package:advice_log/services/body_map/body_marks.dart';
import 'package:advice_log/services/body_map/body_render.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:advice_log/services/translator.dart';
import 'package:flutter/painting.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// The drawings of the marked places for the doctor's report: one small
/// picture per part, with its dots, named under it.
class BodyFigures {
  const BodyFigures._();

  /// At most this many pictures in a report.
  static const int maxPictures = 8;

  static const PdfColor _muted = PdfColor.fromInt(0xFF5F6B68);
  static const PdfColor _line = PdfColor.fromInt(0xFFD9E0DE);

  /// A row of pictures for [figures], for under "WHAT IT WAS LIKE".
  static Future<pw.Widget> pdf(List<ReportFigure> figures, Translate t) async {
    final cards = <pw.Widget>[];
    for (final f in figures) {
      for (final g in BodyMarkView.groups(f.marks)) {
        if (cards.length >= maxPictures) break;
        final png = await BodyScene.png(
          g,
          size: const Size(150, 150),
          background: const Color(0xFFFFFFFF),
        );
        final words = BodySpots.describeAll(g, t);
        cards.add(
          pw.Container(
            width: 118,
            padding: const pw.EdgeInsets.all(4),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: _line, width: 0.6),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Image(pw.MemoryImage(png), width: 110, height: 110),
                pw.SizedBox(height: 3),
                pw.Text(
                  f.label,
                  style: pw.TextStyle(
                    fontSize: 7.5,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.Text(
                  words.isEmpty
                      ? words
                      : words[0].toUpperCase() + words.substring(1),
                  style: const pw.TextStyle(fontSize: 7, color: _muted),
                  maxLines: 4,
                ),
              ],
            ),
          ),
        );
      }
    }
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 6, top: 2),
      child: pw.Wrap(spacing: 6, runSpacing: 6, children: cards),
    );
  }
}
