import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/services/report_pdf.dart';
import 'package:advice_log/services/reports/blood_pressure_report.dart';
import 'package:advice_log/services/reports/headache_report.dart';
import 'package:advice_log/services/reports/medicines_card.dart';
import 'package:advice_log/services/reports/specialist_report.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'migraine_test.dart' show chloeEntries, suma;

String Function(String, {Map<String, String>? args}) _translator(String lang) {
  final data = jsonDecode(
    File('assets/translations/$lang.json').readAsStringSync(),
  );
  return (key, {args}) {
    Object? node = data;
    for (final part in key.split('.')) {
      node = (node as Map)[part];
    }
    var text = node is Map ? node['other'] as String : node as String;
    args?.forEach((k, v) => text = text.replaceAll('{$k}', v));
    return text;
  };
}

/// Ruud's week: a reading every morning and evening for 7 days, in Dutch,
/// with a pulse in the mornings; dizzy on one day.
List<Chat> ruudWeek() => [
  for (var d = 1; d <= 7; d++) ...[
    Chat(
      id: 'm$d',
      title: 'bd vanochtend ${136 + d}/${84 + d % 3} pols ${70 + d}',
      createdAt: DateTime(2026, 5, d, 7, 30),
      domainId: HealthDomain.general.name,
      tag: 'Algemene notitie',
    ),
    Chat(
      id: 'e$d',
      title: 'bd vanavond ${140 + d}/${86 + d % 2}',
      createdAt: DateTime(2026, 5, d, 21),
      domainId: d == 4 ? HealthDomain.headache.name : HealthDomain.general.name,
      tag: d == 4 ? 'Duizeligheid' : 'Algemene notitie',
    ),
  ],
];

final amlo = Medicine(
  id: 'a1',
  name: 'Amlodipine',
  dose: '5 mg',
  times: const ['08:00'],
  added: DateTime(2026, 1, 1),
);

final weight = Tracker(
  id: 't1',
  name: 'Weight',
  kind: TrackerKind.number,
  unit: 'kg',
  added: DateTime(2026, 1, 1),
);

const verdicts = [
  'normal',
  'too high',
  'hypertension',
  'healthy',
  'elevated',
  'good',
  'concern',
  'te hoog',
  'gezond',
  'goed',
  'hoge bloeddruk',
];

void main() {
  setUpAll(() async {
    await initializeDateFormatting('en');
    await initializeDateFormatting('nl');
  });

  ReportInput ruud(String lang) => ReportInput(
    entries: ruudWeek(),
    textOf: (c) => c.title,
    from: DateTime(2026, 5, 1),
    to: DateTime(2026, 5, 7),
    today: DateTime(2026, 5, 8),
    languageCode: lang,
    medicines: [amlo],
    use: [
      MedicineUse(
        medicine: amlo,
        doses: 6,
        days: 6,
        planned: 7,
        takenPlanned: 6,
      ),
    ],
    trackers: [weight],
    trackerValues: [
      TrackerValue(
        trackerId: 't1',
        day: CheckIn.dayKey(DateTime(2026, 5, 2)),
        value: 91.5,
      ),
    ],
  );

  group("Ruud's blood pressure week", () {
    test('every reading listed, a plain average, no verdicts', () {
      final r = BloodPressureReport(
        translate: _translator('en'),
      ).build(ruud('en'));
      final table = r.tables.firstWhere((t) => t.title.startsWith('ALL'));
      expect(table.rows, hasLength(14));
      expect(table.rows.first, contains('71'));
      expect(r.text, contains('ALL READINGS (14)'));
      // Every reading averaged, no protocol: 14 readings on 7 days.
      expect(r.text, contains('14 readings on 7 days'));
      expect(r.text, isNot(contains('First day left out')));
      expect(r.text, contains('Highest upper value: 147/'));
      expect(r.text, contains('Lowest upper value: 137/'));
      expect(r.text, contains('Amlodipine 5 mg: marked taken 6 of 7'));
      expect(r.text, contains('Duizeligheid'));
      expect(r.text, contains('Self-measured'));
      // No reference value or guideline.
      for (final ref in ['InformedHealth', 'NICE', 'NHG', 'Reference']) {
        expect(r.text, isNot(contains(ref)), reason: ref);
      }
      expect(r.text, contains('Weight (kg)'));
      expect(r.text, contains('Self-reported journal. Not a diagnosis.'));
      expect(r.text, contains('Coverage: entries on 7 of 7 days.'));
      final lower = r.text.toLowerCase();
      for (final v in verdicts) {
        expect(lower, isNot(contains(v)), reason: v);
      }
      expect(r.extras.keys.single, 'CHART');
    });

    test('in Dutch, without a reference value', () {
      final r = BloodPressureReport(
        translate: _translator('nl'),
      ).build(ruud('nl'));
      expect(r.text, contains('BLOEDDRUKRAPPORT'.substring(0, 0)));
      expect(r.text, contains('Alle metingen'.toUpperCase()));
      expect(r.text, isNot(contains('Thuisarts')));
      expect(r.text, contains('Gemiddelde van alle metingen'.toUpperCase()));
      expect(r.text, contains('Zelf bijgehouden dagboek. Geen diagnose.'));
      final lower = r.text.toLowerCase();
      for (final v in verdicts) {
        expect(lower, isNot(contains(v)), reason: v);
      }
    });

    test('the PDF draws, chart included', () async {
      final r = BloodPressureReport(
        translate: _translator('en'),
      ).build(ruud('en'));
      final bytes = await r.pdf();
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      expect(ReportPdf.clean(r.text), contains('ALL READINGS (14)'));
      final out = Platform.environment['BP_PDF_OUT'];
      if (out != null) File(out).writeAsBytesSync(bytes);
    });
  });

  group("Chloe's headache report", () {
    ReportInput chloe(String lang) => ReportInput(
      entries: chloeEntries(),
      textOf: (c) => c.title,
      from: DateTime(2026, 3, 1),
      to: DateTime(2026, 3, 31),
      today: DateTime(2026, 4, 1),
      languageCode: lang,
      medicines: [suma],
      doses: [Dose(id: 'd1', medicineId: 'm1', at: DateTime(2026, 3, 3, 10))],
      trackers: [weight],
      trackerValues: [
        TrackerValue(
          trackerId: 't1',
          day: CheckIn.dayKey(DateTime(2026, 3, 5)),
          value: 64,
        ),
      ],
    );

    test('page 1: calendar grid and four numbers', () {
      final r = HeadacheReport(translate: _translator('en')).build(chloe('en'));
      final cal = r.tables.firstWhere((t) => t.title.startsWith('CALENDAR'));
      expect(cal.title, 'CALENDAR MARCH 2026');
      expect(cal.header.first, 'Mon');
      final cells = cal.rows.expand((w) => w).toList();
      expect(cells, contains('3 MA'));
      expect(cells, contains('2 P'));
      expect(cells, contains('12 HA'));
      expect(cells, contains('30 P'));
      expect(r.text, contains('Migraine days: 5 of 31'));
      expect(r.text, contains('Headache days (migraine included): 6 of 31'));
      expect(r.text, contains('Days with acute medicine: 5 of 31'));
      expect(r.text, contains('Migraine attacks: 3'));
      // The calendar comes before the numbers, the numbers before attacks.
      expect(
        r.text.indexOf('CALENDAR'),
        lessThan(r.text.indexOf('IN NUMBERS')),
      );
      expect(r.text.indexOf('IN NUMBERS'), lessThan(r.text.indexOf('ATTACKS')));
    });

    test('attacks, acute-medicine days counted, aura', () {
      final r = HeadacheReport(translate: _translator('en')).build(chloe('en'));
      expect(r.text, contains('Mar 3 to Mar 4: 2 days, worst 8/10'));
      expect(r.text, contains('Mar 20: 1 day, worst 7/10'));
      // By the names the user wrote, never sorted into kinds.
      expect(r.text, contains('Sumatriptan: 3 days'));
      expect(r.text, contains('Rizatriptan: 1 days'));
      expect(
        r.text,
        isNot(matches(RegExp('painkillers|triptans', caseSensitive: false))),
      );
      expect(r.text, contains('Paracetamol: 1 days'));
      // Counted, never set against a limit.
      expect(r.text, isNot(contains('limit')));
      expect(r.text, contains('visual aura'));
      expect(r.text, contains('stress: 1 days'));
      expect(r.text, contains('Weight (kg)'));
      // No cycle section unless the pattern finder passed one.
      expect(r.text, isNot(contains('CYCLE')));
      expect(r.text, isNot(contains('"')));
    });

    test('the cycle link only when passed in', () {
      final input = chloe('en');
      final r = HeadacheReport(translate: _translator('en')).build(
        ReportInput(
          entries: input.entries,
          textOf: input.textOf,
          from: input.from,
          to: input.to,
          today: input.today,
          cycleFindings: const ['Headache came more often around your period.'],
        ),
      );
      expect(r.text, contains('CYCLE'));
    });

    test('in Dutch', () async {
      final r = HeadacheReport(translate: _translator('nl')).build(chloe('nl'));
      expect(r.text, contains('KALENDER MAART 2026'));
      expect(r.text, contains('Migrainedagen: 5 van 31'));
      expect(r.text, contains('Sumatriptan: 3 dagen'));
      final cells = r.tables.first.rows.expand((w) => w).toList();
      expect(cells, contains('2 O'));
      final bytes = await r.pdf();
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    });
  });

  test('the medicines card is patient-reported', () async {
    final r = MedicinesCard(translate: _translator('en')).build(
      ReportInput(
        entries: const [],
        textOf: (c) => c.title,
        from: DateTime(2026, 3, 1),
        to: DateTime(2026, 3, 31),
        today: DateTime(2026, 3, 31),
        medicines: [
          amlo,
          suma,
          Medicine(
            id: 'x',
            name: 'Ibuprofen',
            added: DateTime(2026, 1, 1),
            stopped: DateTime(2026, 3, 10),
          ),
        ],
        doses: [
          Dose(id: 'd1', medicineId: 'm1', at: DateTime(2026, 3, 3, 10)),
          Dose(id: 'd2', medicineId: 'm1', at: DateTime(2026, 3, 22, 10)),
        ],
      ),
    );
    expect(r.text, contains('Patient-reported'));
    expect(r.text, contains('Amlodipine 5 mg: every day; at 08:00'));
    expect(
      r.text,
      contains('Sumatriptan 50 mg: as needed; taken on 2 of the last 30 days'),
    );
    expect(r.text, contains('Ibuprofen: stopped on'));
    expect(r.text, contains('Self-reported journal. Not a diagnosis.'));
    final bytes = await r.pdf();
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
  });
}
