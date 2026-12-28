import 'dart:convert';
import 'dart:io';

import 'package:advice_log/services/journal_guide.dart';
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

/// A journal, not a pharmacist: a guide reply never names a medicine or a
/// self-care step, whether or not the user asked about one.
void main() {
  final medicine = RegExp(
    r'paracetamol|ibuprofen|naproxen|aspirin|painkiller|pijnstill|antihistamin|'
    r'\bice\b|\bijs\b|\brest\b|\brust\b|warm(th)?\b|drink plenty',
    caseSensitive: false,
  );
  for (final lang in ['en', 'nl']) {
    final guide = JournalGuide(translate: _translator(lang));
    String reply(String text) => guide.compose(
      guide.decide(
        turns: [(true, text), (false, 'Is it sharp or dull?'), (true, 'dull')],
      )!,
    );

    test('$lang: no medicine or self-care tips, even when asked', () {
      for (final text in [
        'Bad headache, 7/10. Can I take something?',
        'Headache and a fever since this morning',
        "My knees are sore and I've a wee bit of a headache",
        'hay fever is destroying me, eyes itchy, sneezing, nose streaming',
        'Swollen knee after gardening, I can walk on it. I take warfarin',
        'Period cramps again, worst on day one',
      ]) {
        expect(reply(text), isNot(matches(medicine)), reason: text);
      }
    });
  }
}
