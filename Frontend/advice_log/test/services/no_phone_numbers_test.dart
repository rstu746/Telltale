import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The app gives no phone numbers: one picked for a country is wrong for
/// someone who lives or travels elsewhere. Every text says "your local
/// emergency number", "an out-of-hours doctor" or "a crisis line in your
/// country" instead (decision of 13 December 2026).
final _phone = RegExp(
  r'\b(999|112|911|111|113|1733|988|1813)\b|116 ?123|0800|huisartsenpost'
  r'|Samaritans|Tele-Onthaal|Pieta',
  caseSensitive: false,
);

Iterable<(String, String)> _strings(Object? node, [String path = '']) sync* {
  if (node is Map) {
    for (final e in node.entries) {
      yield* _strings(e.value, path.isEmpty ? '${e.key}' : '$path.${e.key}');
    }
  } else if (node is List) {
    for (var i = 0; i < node.length; i++) {
      yield* _strings(node[i], '$path[$i]');
    }
  } else if (node is String) {
    yield (path, node);
  }
}

void main() {
  for (final lang in ['en', 'nl']) {
    test('$lang.json: no phone number or named help line in any text', () {
      final data = jsonDecode(
        File('assets/translations/$lang.json').readAsStringSync(),
      );
      final hits = [
        for (final (key, text) in _strings(data))
          if (_phone.hasMatch(text)) '$key: $text',
      ];
      expect(hits, isEmpty);
    });

    test('privacy policy ($lang): no phone number', () {
      final text = File(
        'assets/privacy/privacy_policy_$lang.md',
      ).readAsStringSync();
      expect(_phone.allMatches(text).map((m) => m[0]), isEmpty);
    });
  }

  test('the emergency wording is still there', () {
    final en = File('assets/translations/en.json').readAsStringSync();
    final nl = File('assets/translations/nl.json').readAsStringSync();
    expect(en, contains('your local emergency number'));
    expect(en, contains('a crisis line in your country'));
    expect(nl, contains('het alarmnummer'));
    expect(nl, contains('een crisislijn in je land'));
  });
}
