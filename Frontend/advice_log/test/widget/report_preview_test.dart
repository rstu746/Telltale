import 'package:advice_log/pages/report/widgets/report_preview.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The report preview: the shared text, laid out in the app's own type.
void main() {
  setUp(() => EasyLocalization.logger.enableBuildModes = []);

  const text = '''HEALTH LOG REPORT
================================
Name: Margaret
Period: 6 Nov – 5 Dec

TO DISCUSS
1. Knee pain on 4 days.
10. A tenth point.

READINGS
Written in the journal.
When    Pulse (bpm)
1 Dec   68
Average 68
- Pulse: 1 reading.

ENTRIES
[1 Dec 08:10] Knee pain
  Pain · severity 3/5

—
Not a diagnosis.''';

  testWidgets('headings, points and the readings table, no ASCII rules', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ReportPreview(
              text: text,
              table: ReportTable(
                title: 'READINGS',
                header: ['When', 'Pulse (bpm)'],
                rows: [
                  ['1 Dec', '68'],
                  ['Average', '68'],
                ],
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.textContaining('====='), findsNothing);
    expect(find.text('HEALTH LOG REPORT'), findsOneWidget);
    expect(find.text('TO DISCUSS'), findsOneWidget);
    // Numbered points: the number apart from the words.
    expect(find.text('10.'), findsOneWidget);
    expect(find.text('A tenth point.'), findsOneWidget);
    // The readings as table cells, not lines padded with spaces.
    expect(find.byType(Table), findsOneWidget);
    expect(find.text('Pulse (bpm)'), findsOneWidget);
    expect(find.textContaining('When    Pulse'), findsNothing);
    // Bullets lose their "- ".
    expect(find.text('Pulse: 1 reading.'), findsOneWidget);
    // An entry: its date and title.
    expect(find.textContaining('Knee pain', findRichText: true), findsWidgets);
    expect(find.text('Not a diagnosis.'), findsOneWidget);
    // Normal type, not monospace.
    for (final t in tester.widgetList<Text>(find.byType(Text))) {
      expect(t.style?.fontFamily, isNot('monospace'));
    }
  });

  group('the key numbers fit a small phone', () {
    setUpAll(() async {
      final loader = FontLoader('PlusJakartaSans');
      for (final w in ['Regular', 'Bold']) {
        loader.addFont(rootBundle.load('assets/fonts/PlusJakartaSans-$w.ttf'));
      }
      await loader.load();
    });

    for (final (lang, header, rows) in const [
      (
        'en',
        ['Complaint', 'Days', 'Episodes', 'Worst', 'vs last period'],
        [
          ['Headache', '6', '6', '6/10', 'up from 3'],
          ['Lower back pain', '13', '10', '10/10', 'down from 14'],
        ],
      ),
      (
        'nl',
        ['Klacht', 'Dagen', 'Periodes', 'Hoogste', 'vs vorige periode'],
        [
          ['Hoofdpijn', '6', '6', '6/10', 'meer dan 3'],
          ['Vermoeidheid', '13', '10', '10/10', 'minder dan 14'],
        ],
      ),
    ]) {
      testWidgets(lang, (tester) async {
        tester.view.physicalSize = const Size(750, 1334);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(fontFamily: 'PlusJakartaSans'),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(32),
                child: ReportPreview(
                  text: [
                    'REPORT',
                    '======',
                    '',
                    'KEY NUMBERS',
                    'Note.',
                    header.join('  '),
                    for (final r in rows) r.join('  '),
                  ].join('\n'),
                  tables: [
                    ReportTable(
                      title: 'KEY NUMBERS',
                      header: header,
                      rows: rows,
                      boldLastRow: false,
                      fit: true,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        for (final t in [...header, for (final r in rows) ...r]) {
          expect(find.text(t), findsWidgets, reason: t);
          for (final e in find.text(t).evaluate()) {
            final box = e.renderObject! as RenderBox;
            final right = box.localToGlobal(Offset(box.size.width, 0)).dx;
            expect(right, lessThanOrEqualTo(375 - 32), reason: t);
          }
        }
        // No word is broken in two.
        for (final e in find.byType(RichText).evaluate()) {
          final p = e.renderObject! as RenderParagraph;
          expect(
            p.size.width,
            greaterThanOrEqualTo(p.getMinIntrinsicWidth(double.infinity) - .5),
            reason: p.text.toPlainText(),
          );
        }
      });
    }
  });
}
