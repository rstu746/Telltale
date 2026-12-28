import 'dart:convert';
import 'dart:io';

import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/services/ai_output.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/local_format.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:advice_log/services/translator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

/// The app's own translations, read the way easy_localization reads them
/// ("a.b.one" is the "one" form of "a.b").
Translate _translations(String lang) {
  final json =
      jsonDecode(File('assets/translations/$lang.json').readAsStringSync())
          as Map<String, dynamic>;
  return (key, {args}) {
    Object? v = json;
    for (final k in key.split('.')) {
      v = (v as Map<String, dynamic>)[k];
    }
    var s = v as String;
    args?.forEach((k, value) => s = s.replaceAll('{$k}', value));
    return s;
  };
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('en');
    await initializeDateFormatting('nl');
  });
  tearDown(() => Intl.defaultLocale = null);

  group('numbers', () {
    test('decimals: a point in English, a comma in Dutch', () {
      expect(LocalFormat.decimal(2.7, locale: 'en'), '2.7');
      expect(LocalFormat.decimal(2.7, locale: 'nl'), '2,7');
      expect(LocalFormat.decimal(5, locale: 'nl_NL'), '5,0');
      expect(LocalFormat.decimal(3.25, locale: 'en_GB'), '3.3');
    });

    test('thousands: a comma in English, a dot in Dutch', () {
      expect(LocalFormat.whole(2690, locale: 'en'), '2,690');
      expect(LocalFormat.whole(2690, locale: 'nl'), '2.690');
      expect(LocalFormat.whole(9029.4, locale: 'nl-NL'), '9.029');
      expect(LocalFormat.whole(457, locale: 'nl'), '457');
    });

    test("without a locale it follows the app's language", () {
      Intl.defaultLocale = 'nl';
      expect(LocalFormat.decimal(3.9), '3,9');
      expect(LocalFormat.whole(3480), '3.480');
      Intl.defaultLocale = 'en';
      expect(LocalFormat.decimal(3.9), '3.9');
      expect(LocalFormat.whole(3480), '3,480');
    });
  });

  group('dates', () {
    final d = DateTime(2026, 11, 14);
    test('short and long dates, day first, without a full stop', () {
      expect(LocalFormat.shortDate(d, locale: 'en'), '14 Nov');
      expect(LocalFormat.shortDate(d, locale: 'nl'), '14 nov');
      expect(
        LocalFormat.shortDate(DateTime(2026, 3, 5), locale: 'nl'),
        '5 mrt',
      );
      expect(LocalFormat.longDate(d, locale: 'en'), '14 November');
      expect(LocalFormat.longDate(d, locale: 'nl'), '14 november');
    });
  });

  group('AI pattern output', () {
    const digest =
        'Entries, oldest first:\n'
        '- 2026-11-14 Sat 09:12: Headache\n'
        '- 2026-11-21 Sat 15:12: Headache\n'
        '- 2026-12-05 Sat 17:12: Headache\n';
    final dates = AiOutput.datesIn(digest);

    test('ISO and month-day dates become "21 Nov" / "21 nov"', () {
      expect(
        AiOutput.localize(
          'Headache came on 3 days (11-14, 11-21, 12-05), last on 2026-12-05.',
          languageCode: 'en',
          known: dates,
        ),
        'Headache came on 3 days (14 Nov, 21 Nov, 5 Dec), last on 5 Dec.',
      );
      expect(
        AiOutput.localize(
          'De hoofdpijn kwam op 3 dagen (11-14, 11-21, 12-05).',
          languageCode: 'nl',
          known: dates,
        ),
        'De hoofdpijn kwam op 3 dagen (14 nov, 21 nov, 5 dec).',
      );
    });

    test('scores, ranges and times are left alone', () {
      const line = 'Severity 6/10 on 3-4 days, at 09:12.';
      expect(AiOutput.localize(line, languageCode: 'en', known: dates), line);
    });

    test('Dutch numbers and made-up words', () {
      expect(
        AiOutput.localize(
          'De laagste stapgrens werd gemeten op 2026-12-05 (3480 stappen). '
          'Gemiddelde ernst 2.7/5.',
          languageCode: 'nl',
        ),
        'Het kleinste aantal stappen werd gemeten op 5 dec (3.480 stappen). '
        'Gemiddelde ernst 2,7/5.',
      );
      expect(
        AiOutput.localize('9029 steps in 2026.', languageCode: 'en'),
        '9,029 steps in 2026.',
      );
    });

    test('the "next time" line is labelled in Dutch and joined', () {
      final lines = AssistantService.patternLines(
        '- De hoofdpijn kwam op 4 dagen (11-14, 11-21, 12-05).\n'
        '- Worth noting next time:\n'
        '- Noteer hoe je sliep op 2026-11-21.\n',
        languageCode: 'nl',
        dates: dates,
      );
      expect(lines, [
        'De hoofdpijn kwam op 4 dagen (14 nov, 21 nov, 5 dec).',
        'Let er de volgende keer op: Noteer hoe je sliep op 21 nov.',
      ]);
    });

    test('in English the label stays, on one line', () {
      final lines = AssistantService.patternLines(
        '- Headache on 4 days.\n'
        'Worth noting next time: how long you slept.\n',
      );
      expect(lines.last, 'Worth noting next time: how long you slept.');
    });
  });

  group('plurals', () {
    final en = _translations('en'), nl = _translations('nl');

    test('exercise sessions: 1 session, 1 activiteit', () {
      expect(pluralOf(en, 'exercise.sessions', 1), 'session');
      expect(pluralOf(en, 'exercise.sessions', 2), 'sessions');
      expect(pluralOf(nl, 'exercise.sessions', 1), 'activiteit');
      expect(pluralOf(nl, 'exercise.sessions', 3), 'activiteiten');
    });

    test('report counts', () {
      expect(pluralOf(en, 'report.doc_entries', 1), '1 entry');
      expect(pluralOf(en, 'report.doc_entries', 13), '13 entries');
      expect(pluralOf(nl, 'report.doc_entries', 1), '1 notitie');
      expect(pluralOf(nl, 'report.doc_entries', 13), '13 notities');
      expect(pluralOf(en, 'report.doc_device_days', 1), '1 day');
      expect(pluralOf(nl, 'report.doc_device_days', 1), '1 dag');
      expect(pluralOf(nl, 'report.doc_device_days', 0), '0 dagen');
    });

    test('doses on days', () {
      expect(
        pluralOf(
          en,
          'medicines.report_needed',
          1,
          args: {'n': pluralOf(en, 'levels.count_times', 1), 'days': '1'},
        ),
        'once on 1 day in this period',
      );
      // "Taken 4 times on 4 days": how often, never as a ratio.
      expect(
        pluralOf(
          nl,
          'medicines.needed_days',
          2,
          args: {'times': '3 keer', 'days': '2'},
        ),
        '3 keer ingenomen op 2 dagen in de laatste 30 dagen',
      );
      expect(
        pluralOf(
          en,
          'medicines.needed_days',
          4,
          args: {'times': '4 times', 'days': '4'},
        ),
        'Taken 4 times on 4 days in the last 30 days',
      );
      expect(
        pluralOf(nl, 'exercise.per_week', 1, args: {'times': '1'}),
        '1 keer per week',
      );
      expect(
        pluralOf(en, 'exercise.per_week', 1, args: {'times': '1'}),
        'once a week',
      );
    });

    test('every plural key has "one" and "other" in both languages', () {
      Map<String, dynamic> load(String lang) =>
          jsonDecode(File('assets/translations/$lang.json').readAsStringSync())
              as Map<String, dynamic>;
      void check(Map<String, dynamic> m, String path, String lang) {
        for (final e in m.entries) {
          final v = e.value;
          if (v is! Map<String, dynamic>) continue;
          const forms = {'zero', 'one', 'two', 'few', 'many', 'other'};
          if (v.containsKey('other') && v.keys.every(forms.contains)) {
            expect(v['one'], isA<String>(), reason: '$lang $path${e.key}');
          } else {
            check(v, '$path${e.key}.', lang);
          }
        }
      }

      check(load('en'), '', 'en');
      check(load('nl'), '', 'nl');
    });
  });

  test('complaint names inside a sentence', () {
    expect(TextUtils.inSentence('Hoofdpijn'), 'hoofdpijn');
    expect(TextUtils.inSentence('Lower back pain'), 'lower back pain');
    expect(TextUtils.inSentence('POTS · Dizziness'), 'POTS · Dizziness');
    expect(TextUtils.inSentence('IBS'), 'IBS');
    expect(TextUtils.inSentence("Crohn's flare"), "Crohn's flare");
  });

  test('Apple Health is Apple Gezondheid in Dutch', () {
    expect(
      HealthRepository.localName('Apple Health', languageCode: 'nl'),
      'Apple Gezondheid',
    );
    expect(
      HealthRepository.localName('Apple Health', languageCode: 'en'),
      'Apple Health',
    );
    expect(
      HealthRepository.localName('Health Connect', languageCode: 'nl'),
      'Health Connect',
    );
  });
}
