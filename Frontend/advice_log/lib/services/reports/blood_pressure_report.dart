import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/reports/specialist_report.dart';
import 'package:advice_log/services/translator.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// The blood pressure report: every self-measured reading, their plain
/// average, highest and lowest, a chart, the medicines and how often they
/// were marked taken, the symptoms noted on reading days. No verdicts and
/// no reference values: what the numbers mean is for the doctor.
class BloodPressureReport {
  BloodPressureReport({Translate? translate})
    : _t = translate ?? defaultTranslate;

  final Translate _t;

  SpecialistReport build(ReportInput input) {
    final lang = input.languageCode;
    final w = ReportWriter(_t, lang);
    final title = _t('reports2.b_title');
    w.head(title, input);
    w.note(_t('reports2.b_label'));

    final entries = input.inSpan;
    final all = Readings.fromEntries(entries, textOf: input.textOf);
    final bp = [
      for (final r in all)
        if (r.kind == ReadingKind.bloodPressure) r,
    ];
    final pulseOf = <String, Reading>{
      for (final r in all)
        if (r.kind == ReadingKind.pulse && r.entryId != null) r.entryId!: r,
    };
    String n(Reading r) => Readings.number(r, languageCode: lang);

    // The plain average of every reading in the period.
    w.heading(_t('reports2.b_average'));
    if (bp.isEmpty) {
      w.note(_t('reports2.none'));
    } else {
      final days = {for (final r in bp) Days.start(r.at!)};
      w.line(
        _t(
          'reports2.b_average_line',
          args: {
            'value': n(ReadingSummary(ReadingKind.bloodPressure, bp).average),
            'days': '${days.length}',
            'count': '${bp.length}',
            'from': w.shortDate(bp.first.at!),
            'to': w.shortDate(bp.last.at!),
          },
        ),
      );
    }

    // Highest and lowest.
    if (bp.isNotEmpty) {
      int byValue(Reading a, Reading b) {
        final c = a.value.compareTo(b.value);
        return c != 0 ? c : (a.lower ?? 0).compareTo(b.lower ?? 0);
      }

      final sorted = [...bp]..sort(byValue);
      String when(Reading r) => '${w.date(r.at!)} ${w.time(r.at!)}';
      w.heading(_t('reports2.b_range'));
      w
        ..line(
          _t(
            'reports2.b_highest',
            args: {'value': n(sorted.last), 'when': when(sorted.last)},
          ),
        )
        ..line(
          _t(
            'reports2.b_lowest',
            args: {'value': n(sorted.first), 'when': when(sorted.first)},
          ),
        );
    }

    // Every reading.
    if (bp.isNotEmpty) {
      String part(Reading r) => switch (r.partOfDay) {
        final p? => _t('reports2.part_${p.name}'),
        null => '',
      };
      w.table(
        _t('reports2.b_readings', args: {'count': '${bp.length}'}),
        _t('reports2.b_readings_note'),
        [
          _t('reports2.b_col_date'),
          _t('reports2.b_col_time'),
          _t('reports2.b_col_part'),
          _t('reports2.b_col_bp'),
          _t('reports2.b_col_pulse'),
        ],
        [
          for (final r in bp)
            [
              w.date(r.at!),
              w.time(r.at!),
              part(r),
              n(r),
              switch (pulseOf[r.entryId]) {
                final p? => n(p),
                null => '',
              },
            ],
        ],
      );
    }

    // The chart (drawn in the PDF; the text says what it shows).
    final extras = <String, pw.Widget>{};
    if (bp.length >= 2) {
      final heading = _t('reports2.b_chart').toUpperCase();
      w.heading(heading);
      w.note(_t('reports2.b_chart_note'));
      extras[heading] = _chart(bp, lang);
    }

    // Medicines and how often they were marked taken.
    final use = input.use;
    if (use.isNotEmpty) {
      w.heading(_t('reports2.b_medicines'));
      for (final u in use) {
        final m = u.medicine;
        w.line(
          m.kind == MedicineKind.asNeeded
              ? _t(
                  'reports2.b_med_as_needed',
                  args: {
                    'name': m.label,
                    'doses': '${u.doses}',
                    'days': '${u.days}',
                  },
                )
              : _t(
                  'reports2.b_med_scheduled',
                  args: {
                    'name': m.label,
                    'taken': '${u.takenPlanned}',
                    'planned': '${u.planned}',
                  },
                ),
        );
      }
      w.note(_t('reports2.patient_reported'));
    }

    // Symptoms on the days with a reading.
    final readingDays = {for (final r in bp) Days.start(r.at!)};
    final symptoms = <DateTime, Set<String>>{};
    for (final c in entries) {
      final d = Days.start(c.createdAt);
      if (!readingDays.contains(d)) continue;
      for (final t in c.topics) {
        if (t.domain == HealthDomain.general || t.tag.trim().isEmpty) continue;
        symptoms.putIfAbsent(d, () => {}).add(t.tag);
      }
    }
    if (symptoms.isNotEmpty) {
      w.heading(_t('reports2.b_symptoms'));
      for (final d in symptoms.keys.toList()..sort()) {
        w.line('${w.date(d)}: ${symptoms[d]!.join(', ')}');
      }
    }

    w.trackers(input);
    return SpecialistReport(
      type: SpecialistReportType.bloodPressure,
      title: title,
      text: w.finish(),
      footer: w.footer,
      tables: w.tables,
      extras: extras,
    );
  }

  /// Upper and lower value of every reading against its date.
  pw.Widget _chart(List<Reading> bp, String lang) {
    final start = Days.start(bp.first.at!);
    double x(Reading r) =>
        r.at!.difference(start).inMinutes / Duration.minutesPerDay;
    final days = x(bp.last).ceil().clamp(1, 400);
    final step = (days / 6).ceil().clamp(1, 400);
    // The axis runs to a whole step past the last reading.
    final span = (days / step).ceil() * step;
    final values = [
      for (final r in bp) ...[r.value, ?r.lower],
    ];
    final lo =
        ((values.reduce((a, b) => a < b ? a : b) - 10) / 20).floor() * 20;
    final hi = ((values.reduce((a, b) => a > b ? a : b) + 10) / 20).ceil() * 20;
    final ys = [for (var v = lo; v <= hi; v += 20) v];
    final xs = [for (var d = 0; d <= span; d += step) d];
    final label = DateFormat.MMMd(lang);
    final accent = PdfColor.fromInt(0xFF2F6B5E);
    final second = PdfColor.fromInt(0xFF8A5A9E);
    final small = const pw.TextStyle(fontSize: 7);
    final lines = <pw.Dataset>[
      pw.LineDataSet(
        color: accent,
        pointColor: accent,
        pointSize: 2.5,
        lineWidth: 1,
        data: [for (final r in bp) pw.PointChartValue(x(r), r.value)],
      ),
      pw.LineDataSet(
        color: second,
        pointColor: second,
        pointSize: 2.5,
        lineWidth: 1,
        data: [
          for (final r in bp)
            if (r.lower != null) pw.PointChartValue(x(r), r.lower!),
        ],
      ),
    ];
    return pw.Padding(
      padding: const pw.EdgeInsets.only(top: 4, bottom: 8),
      child: pw.SizedBox(
        height: 200,
        child: pw.Chart(
          grid: pw.CartesianGrid(
            xAxis: pw.FixedAxis<num>(
              xs,
              textStyle: small,
              format: (v) => label.format(Days.add(start, v.round())),
            ),
            yAxis: pw.FixedAxis<num>(
              ys,
              textStyle: small,
              divisions: true,
              divisionsColor: PdfColor.fromInt(0xFFE6E9EC),
              format: (v) => '${v.round()}',
            ),
          ),
          datasets: lines,
        ),
      ),
    );
  }
}
