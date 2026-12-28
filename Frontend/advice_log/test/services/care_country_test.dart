import 'dart:convert';
import 'dart:io';

import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/care_country.dart';
import 'package:flutter_test/flutter_test.dart';

String Function(String, {Map<String, String>? args}) _translator(String lang) {
  final data = jsonDecode(
    File('assets/translations/$lang.json').readAsStringSync(),
  );
  return (key, {args}) {
    Object? node = data;
    for (final part in key.split('.')) {
      node = (node as Map)[part];
    }
    var text = node as String;
    args?.forEach((k, v) => text = text.replaceAll('{$k}', v));
    return text;
  };
}

/// The country only sets the units; the care texts give no phone numbers.
void main() {
  tearDown(() => CareCountry.debugOverride = null);

  group('a guess from the phone', () {
    test('the region decides', () {
      expect(CareCountry.guess('GB', 'en'), CareCountry.uk);
      expect(CareCountry.guess('IE', 'en'), CareCountry.ie);
      expect(CareCountry.guess('NL', 'en'), CareCountry.nl);
      expect(CareCountry.guess('BE', 'nl'), CareCountry.be);
      expect(CareCountry.guess('nl', 'nl'), CareCountry.nl);
      expect(CareCountry.guess('US', 'en'), CareCountry.other);
    });

    test('Dutch without a region: the Netherlands', () {
      expect(CareCountry.guess(null, 'nl'), CareCountry.nl);
      expect(CareCountry.guess(null, 'en'), CareCountry.other);
    });

    test('miles only in the UK', () {
      expect(CareCountry.uk.usesMiles, isTrue);
      for (final c in [CareCountry.ie, CareCountry.nl, CareCountry.be]) {
        expect(c.usesMiles, isFalse);
      }
    });
  });

  group('no numbers in the emergency and urgent texts', () {
    for (final lang in ['en', 'nl']) {
      test('$lang: generic wording, the same in every country', () {
        final t = _translator(lang);
        final net = t('guided.rectal_blood');
        expect(
          net,
          contains(lang == 'en' ? 'emergency number' : 'alarmnummer'),
        );
        expect(net, isNot(contains(RegExp(r'\d'))));
        expect(net, isNot(contains('{')));
        for (final c in CareCountry.values) {
          CareCountry.debugOverride = c;
          expect(t('guided.rectal_blood'), net);
        }
      });
    }
  });

  group('sources follow the language', () {
    test('no English page under a Dutch answer', () {
      final lib = AnswerLibrary.fromJson(
        jsonEncode({
          'answers': [
            {
              'id': 'x',
              'kind': 'app',
              'needsQuestion': false,
              'match': [
                ['rugpijn', 'back pain'],
              ],
              'answer': {'en': 'English text', 'nl': 'Nederlandse tekst'},
              'sources': {
                'en': [
                  {'title': 'InformedHealth – Low back pain', 'url': 'u'},
                ],
              },
            },
          ],
        }),
      );
      final nl = lib.match('rugpijn', 'nl')!;
      expect(nl.text, 'Nederlandse tekst');
      expect(nl.sources, isEmpty);
      expect(lib.match('back pain', 'en')!.sources, hasLength(1));
    });
  });
}
