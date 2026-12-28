import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:advice_log/services/report_pdf.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

String Function(String, {Map<String, String>? args}) _english() {
  final data = jsonDecode(
    File('assets/translations/en.json').readAsStringSync(),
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

void main() {
  setUpAll(() => initializeDateFormatting('en'));
  final t = _english();
  final now = DateTime(2026, 12, 4, 12);

  Chat e(String id, DateTime at, String domain, String tag, {int? sev}) => Chat(
    id: id,
    title: tag,
    createdAt: at,
    domainId: domain,
    tag: tag,
    severity: sev,
  );
  final chats = [
    e('h1', DateTime(2026, 11, 20, 9), 'headache', 'Headache', sev: 2),
    e('h2', DateTime(2026, 11, 25, 9), 'headache', 'Headache', sev: 4),
    e('b1', DateTime(2026, 11, 26, 8), 'cardiovascular', 'Blood pressure'),
    e('b2', DateTime(2026, 11, 30, 8), 'cardiovascular', 'Blood pressure'),
  ];
  final words = {
    'h1': 'headache behind my eyes → worse with screens',
    'h2': 'headache again 😩',
    'b1': 'blood pressure 148/92 and pulse 71 this morning',
    'b2': 'blood pressure 139/88',
  };

  ReportBuilder builder() => ReportBuilder(translate: t, locale: 'en');

  String report(ReportBuilder b) => b.build(
    chats: chats,
    checkIns: const [],
    options: ReportOptions(from: DateTime(2026, 11, 5), to: now),
    fallbackSummaries: {for (final c in chats) c.id: words[c.id]!},
    generatedAt: now,
    name: 'Sam',
    words: words,
    toDiscuss: const ['Headaches behind my eyes', 'Do I need any tests?'],
    medicines: [
      MedicineUse(
        medicine: Medicine(
          id: 'p',
          name: 'Paracetamol',
          dose: '500 mg',
          kind: MedicineKind.asNeeded,
          added: DateTime(2026, 11),
        ),
        doses: 3,
        days: 2,
      ),
    ],
    readings: Readings.fromEntries(chats, textOf: (c) => words[c.id] ?? ''),
  );

  test('keeps what Helvetica can draw, replaces or drops the rest', () {
    expect(
      ReportPdf.clean('a → b ≥ 3 – café “ok” 😩\u2060\nx'),
      'a -> b >= 3 - café "ok" \nx',
    );
  });

  test('the report as a PDF, with the readings as a table', () async {
    final b = builder();
    final text = report(b);
    expect(b.readingsTable, isNotNull);
    expect(b.readingsTable!.header.first, 'Date, time');
    expect(b.readingsTable!.rows.last.first, 'Average');
    final bytes = await ReportPdf.build(
      text,
      table: b.readingsTable,
      footer: 'Made with the app',
    );
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    final out = Platform.environment['REPORT_PDF_OUT'];
    if (out != null) File(out).writeAsBytesSync(bytes);
    if (out != null) File('$out.txt').writeAsStringSync(text);
  });

  test('a long report runs over many pages', () async {
    final text = [
      'HEALTH JOURNAL REPORT',
      '=====',
      'Name: Sam',
      '',
      'ENTRIES',
      for (var i = 0; i < 400; i++) ...[
        '',
        '[$i Nov 2026, 09:00] Headache',
        '  Head & nerves · Headache · severity 3/5',
        '  ${'A long day with a headache that would not go away. ' * 4}',
      ],
    ].join('\n');
    final bytes = await ReportPdf.build(text);
    expect(bytes.length, greaterThan(20000));
  });
}
