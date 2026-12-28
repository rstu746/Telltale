import 'dart:convert';
import 'dart:io';

import 'package:advice_log/services/reply_view.dart';
import 'package:flutter_test/flutter_test.dart';

/// The texts of [lang], by key.
Map<String, String> _texts(String lang) {
  final out = <String, String>{};
  void walk(Object? node, String key) {
    if (node is Map) {
      node.forEach((k, v) => walk(v, key.isEmpty ? '$k' : '$key.$k'));
    } else if (node is String) {
      out[key] = node;
    }
  }

  walk(
    jsonDecode(File('assets/translations/$lang.json').readAsStringSync()),
    '',
  );
  return out;
}

/// Words of a text that sends the reader to help.
final _help = RegExp(
  r'\bGP\b|doctor|physio|pharmacist|emergency|crisis|health visitor|'
  r'urgent|huisarts|\barts\b|fysio|apotheker|spoed|noodnummer|alarmnummer|'
  r'\b112\b|consultatiebureau',
  caseSensitive: false,
);

void main() {
  for (final lang in ['en', 'nl']) {
    group(lang, () {
      final texts = _texts(lang);
      final view = ReplyView(
        translate: (key, {args}) {
          var t = texts[key] ?? key;
          args?.forEach((k, v) => t = t.replaceAll('{$k}', v));
          return t;
        },
      );
      String t(String key) => texts[key]!;

      test('no text about help is ever left out', () {
        for (final key in ReplyView.plainKeys) {
          expect(texts, contains(key));
          expect(_help.hasMatch(t(key)), isFalse, reason: '$key: ${t(key)}');
        }
      });

      test('every text about help stays, between plain ones too', () {
        final kept = [
          for (final MapEntry(:key, :value) in texts.entries)
            if (RegExp(r'^(guided|guide|safety\w*|answers?)\.').hasMatch(key) &&
                _help.hasMatch(value))
              value,
        ];
        expect(kept.length, greaterThan(40));
        final ack = t('guide.headache.ack');
        for (final text in kept) {
          expect(view.toRead(text), text);
          final among = view.toRead('$ack\n\n$text\n\n${t('guided.added')}');
          expect(among, text);
        }
      });

      test('nothing left of a plain reply', () {
        final plain = '${t('guide.headache.ack')} ${t('guided.symptom.0')}';
        expect(view.toRead(plain), isNull);
        expect(view.hasAdvice(plain), isFalse);
      });

      test('urgent advice, until the user said it is over', () {
        final urgent = t('guided.emergency');
        expect(view.hasAdvice(urgent), isTrue);
        expect(view.toRead(urgent, cleared: true), isNull);
        // Support is not part of that alarm.
        final both = '${t('guided.crisis_check')}\n\n$urgent';
        expect(view.toRead(both, cleared: true), t('guided.crisis_check'));
      });

      test('a text the app does not know stays', () {
        expect(view.toRead('Something else.'), 'Something else.');
      });
    });
  }
}
