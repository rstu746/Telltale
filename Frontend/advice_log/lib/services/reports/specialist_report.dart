import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:advice_log/services/report_pdf.dart';
import 'package:advice_log/services/tracker_stats.dart';
import 'package:advice_log/services/translator.dart';
import 'package:intl/intl.dart';
import 'package:pdf/widgets.dart' as pw;
import 'dart:typed_data';

/// The reports next to the GP report: one per condition pack, and the
/// medicines card.
enum SpecialistReportType { headache, bloodPressure, medicines }

/// What every specialist report is built from: the journal, the medicines,
/// the user's own trackers, for one span.
class ReportInput {
  const ReportInput({
    required this.entries,
    required this.textOf,
    required this.from,
    required this.to,
    required this.today,
    this.languageCode = 'en',
    this.medicines = const [],
    this.doses = const [],
    this.use = const [],
    this.trackers = const [],
    this.trackerValues = const [],
    this.cycleFindings = const [],
  });

  final List<Chat> entries;
  final String Function(Chat) textOf;
  final DateTime from;
  final DateTime to;
  final DateTime today;
  final String languageCode;
  final List<Medicine> medicines;
  final List<Dose> doses;
  final List<MedicineUse> use;
  final List<Tracker> trackers;
  final List<TrackerValue> trackerValues;

  /// The pattern finder's cycle findings about headache, as sentences;
  /// empty unless it passed one.
  final List<String> cycleFindings;

  /// The entries in the span.
  List<Chat> get inSpan => [
    for (final c in entries)
      if (!Days.start(c.createdAt).isBefore(Days.start(from)) &&
          !Days.start(c.createdAt).isAfter(Days.start(to)))
        c,
  ];

  int get spanDays => Days.between(Days.start(from), Days.start(to)) + 1;

  int get daysWithEntries =>
      {for (final c in inSpan) Days.start(c.createdAt)}.length;
}

/// One built report: its text (what is shared as text, and what the PDF
/// lays out), its tables and drawings.
class SpecialistReport {
  const SpecialistReport({
    required this.type,
    required this.title,
    required this.text,
    required this.footer,
    this.tables = const [],
    this.extras = const {},
  });

  final SpecialistReportType type;
  final String title;
  final String text;
  final String footer;
  final List<ReportTable> tables;

  /// Drawings for the PDF, keyed by the heading they go under.
  final Map<String, pw.Widget> extras;

  String get fileName => switch (type) {
    SpecialistReportType.headache => 'headache-report.pdf',
    SpecialistReportType.bloodPressure => 'blood-pressure-report.pdf',
    SpecialistReportType.medicines => 'medicines-card.pdf',
  };

  Future<Uint8List> pdf() =>
      ReportPdf.build(text, tables: tables, footer: footer, extras: extras);
}

/// The shared pieces: title block, coverage, own trackers, footer.
class ReportWriter {
  ReportWriter(this.t, this.languageCode);

  final Translate t;
  final String languageCode;
  final StringBuffer b = StringBuffer();
  final List<ReportTable> tables = [];

  String date(DateTime d) => DateFormat.yMMMd(languageCode).format(d);
  String shortDate(DateTime d) => DateFormat.MMMd(languageCode).format(d);
  String time(DateTime d) => DateFormat.Hm(languageCode).format(d);

  String get footer => t('reports2.footer');

  /// Title, "=====", span, coverage and the made-on date.
  void head(String title, ReportInput input, {bool coverage = true}) {
    b
      ..writeln(title)
      ..writeln('=' * title.length)
      ..writeln(
        t(
          'reports2.span',
          args: {'from': date(input.from), 'to': date(input.to)},
        ),
      );
    if (coverage) {
      b.writeln(
        t(
          'reports2.coverage',
          args: {
            'days': '${input.daysWithEntries}',
            'total': '${input.spanDays}',
          },
        ),
      );
    }
    b
      ..writeln(t('reports2.made', args: {'date': date(input.today)}))
      ..writeln();
  }

  void heading(String h) => b
    ..writeln()
    ..writeln(h.toUpperCase());

  void line(String l) => b.writeln('- $l');

  void note(String l) => b.writeln(l);

  /// A table: heading, its note, then the header and rows laid out with
  /// spaces (the PDF draws it as a table).
  void table(
    String title,
    String note,
    List<String> header,
    List<List<String>> rows, {
    bool boldLastRow = false,
    bool calendar = false,
  }) {
    final heading = title.toUpperCase();
    tables.add(
      ReportTable(
        title: heading,
        header: header,
        rows: rows,
        boldLastRow: boldLastRow,
        calendar: calendar,
        fit: !calendar,
      ),
    );
    final widths = [
      for (var c = 0; c < header.length; c++)
        [header, ...rows].fold<int>(
          0,
          (w, r) => c < r.length && r[c].length > w ? r[c].length : w,
        ),
    ];
    String row(List<String> cells) => [
      for (var c = 0; c < cells.length; c++) cells[c].padRight(widths[c]),
    ].join('  ').trimRight();
    b
      ..writeln()
      ..writeln(heading)
      ..writeln(note)
      ..writeln(row(header));
    for (final r in rows) {
      b.writeln(row(r));
    }
  }

  /// The user's own trackers with something noted in the span: counted in
  /// every report, the same way the GP report counts them.
  void trackers(ReportInput input) {
    final rows = <List<String>>[];
    for (final tr in input.trackers) {
      final s = TrackerSummary.of(
        tr,
        input.trackerValues,
        from: input.from,
        to: input.to,
        today: input.today,
      );
      if (s == null || s.isEmpty) continue;
      final name = tr.unit.isEmpty ? tr.name : '${tr.name} (${tr.unit})';
      rows.add([name, s.describe(t, locale: languageCode)]);
    }
    if (rows.isEmpty) return;
    table(t('reports2.trackers'), t('reports2.trackers_note'), [
      t('trackers.report_tracker'),
      t('trackers.report_period'),
    ], rows);
  }

  String finish() {
    b
      ..writeln()
      ..writeln('—')
      ..writeln(footer);
    return b.toString();
  }
}
