import 'dart:convert';
import 'dart:io';

import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/patterns/day_table.dart';
import 'package:advice_log/services/patterns/link_reactions.dart';
import 'package:advice_log/services/patterns/pattern_engine.dart';
import 'package:advice_log/services/patterns/pattern_finder.dart';
import 'package:advice_log/services/patterns/pattern_reader.dart';
import 'package:advice_log/services/patterns/pattern_words.dart';
import 'package:advice_log/services/patterns/spotted_patterns.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

String Function(String, {Map<String, String>? args}) _lang(String code) {
  final data = jsonDecode(
    File('assets/translations/$code.json').readAsStringSync(),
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

final DateTime _start = DateTime(2026, 11, 2);

DateTime _day(int d) => Days.add(_start, d);

/// What the app itself must never say (the brief's list).
final _banned = RegExp(
  r'caus|trigger|linked|diagnos|detect|predict|monitor|oorzaak|veroorza|'
  r'voorspel|opspor|diagnose',
  caseSensitive: false,
);

/// Headaches on the days with very little water; [other] on the days in
/// between, with a headache on [otherHits] of them.
DayTable _table({
  String other = 'fine',
  int otherHits = 0,
  List<int> otherDays = const [2, 3, 6, 7, 10],
}) {
  final entries = <DayEntry>[
    for (final d in const [0, 4, 8])
      (
        at: _day(d).add(const Duration(hours: 20)),
        complaints: ['headache'],
        words: 'barely drank any water',
      ),
    for (final (i, d) in otherDays.indexed)
      (
        at: _day(d).add(const Duration(hours: 20)),
        complaints: i < otherHits ? ['headache'] : <String>[],
        words: other,
      ),
  ];
  return DayTable.build(from: _start, to: _day(11), entries: entries);
}

Spotted _spotted(DayTable t, List<SpottedLink> links, String lang) => Spotted(
  links: links,
  entries: 8,
  run: PatternRun(
    table: t,
    report: const PatternEngine().find(t),
    words: PatternWords(translate: _lang(lang), complaintName: (k) => k),
  ),
);

final _water = SpottedLink(
  complaintId: 'cx:headache',
  thingId: 'th:little_water',
  observation:
      'Your headaches mostly came on days you drank very little water.',
  dates: [_day(0), _day(4), _day(8)],
  byModel: true,
);

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_reactions');
    await Database.initForTesting(dir.path);
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  group('the other side, without numbers', () {
    test('plenty of water named: said about those days', () {
      final t = _table(other: 'drank plenty of water');
      final c = SpottedLinks.contrastOf(t, 'cx:headache', 'th:little_water');
      expect(c?.rare, isTrue);
      expect(c?.otherSide, 'th:plenty_water');
      expect(
        SpottedLinks.contrast(_spotted(t, [_water], 'en'), _water, _lang('en')),
        'On days you mentioned drinking plenty of water, it rarely came.',
      );
      expect(
        SpottedLinks.contrast(_spotted(t, [_water], 'nl'), _water, _lang('nl')),
        'Op dagen waarop je veel water noemde kwam het zelden.',
      );
    });

    test('else the days without the thing', () {
      final t = _table();
      expect(
        SpottedLinks.contrast(_spotted(t, [_water], 'en'), _water, _lang('en')),
        "On days you didn't mention drinking little water, it rarely came.",
      );
    });

    test('less often, when lower but not rare', () {
      // 2 of 5 other days, against every day with little water.
      final t = _table(otherHits: 2);
      final c = SpottedLinks.contrastOf(t, 'cx:headache', 'th:little_water');
      expect(c?.rare, isFalse);
      expect(
        SpottedLinks.contrast(_spotted(t, [_water], 'en'), _water, _lang('en')),
        "On days you didn't mention drinking little water, it came less "
        'often.',
      );
    });

    test('nothing when not clearly lower, or too few other days', () {
      expect(
        SpottedLinks.contrastOf(
          _table(otherHits: 3),
          'cx:headache',
          'th:little_water',
        ),
        isNull,
      );
      expect(
        SpottedLinks.contrastOf(
          _table(otherDays: const [2, 3, 6]),
          'cx:headache',
          'th:little_water',
        ),
        isNull,
      );
    });

    test('never a number or a forbidden word, in either language', () {
      for (final lang in ['en', 'nl']) {
        for (final t in [
          _table(),
          _table(other: 'drank plenty of water'),
          _table(otherHits: 2),
        ]) {
          final s = SpottedLinks.contrast(
            _spotted(t, [_water], lang),
            _water,
            _lang(lang),
          )!;
          expect(s, isNot(matches(RegExp(r'\d'))));
          expect(s, isNot(matches(_banned)));
        }
      }
    });

    test('in the report, right after the sentence', () {
      final s = _spotted(_table(), [_water], 'en');
      final line = ReportPatterns.lines(s, translate: _lang('en')).single;
      expect(
        line,
        startsWith(
          '(Possible link) Your headaches mostly came on days you drank very '
          "little water. On days you didn't mention drinking little water, "
          'it rarely came. Days:',
        ),
      );
    });
  });

  test('a receipt fits only a link about its own complaint', () {
    final s = _spotted(_table(), [_water], 'en');
    // A knee entry on a headache day is not what the headache link is about.
    expect(SpottedLinks.fits(s, _day(4), complaints: {'body:knee'}), isNull);
    expect(SpottedLinks.fits(s, _day(4), complaints: {}), isNull);
    expect(
      SpottedLinks.fits(s, _day(4), complaints: {'headache'})?.id,
      _water.id,
    );
  });

  group('reactions', () {
    test(
      '"Doesn\'t fit me" hides the pair everywhere, until shown again',
      () async {
        final s = _spotted(_table(), [_water], 'en');
        await LinkReactions.set(_water, LinkReaction.hidden);
        expect(LinkReactions.visible([_water]), isEmpty);
        expect(ReportPatterns.lines(s, translate: _lang('en')), isEmpty);
        expect(SpottedLinks.fits(s, _day(4)), isNull);
        expect(LinkReactions.hidden().single.observation, _water.observation);
        await LinkReactions.setById(_water.id, null);
        expect(LinkReactions.visible([_water]), [_water]);
        expect(SpottedLinks.fits(s, _day(4))?.id, _water.id);
      },
    );

    test('"Sounds right" is in the report, in both languages', () async {
      await LinkReactions.set(_water, LinkReaction.right);
      for (final (lang, said) in [
        ('en', '(The patient recognises this.)'),
        ('nl', '(De patiënt herkent dit.)'),
      ]) {
        final line = ReportPatterns.lines(
          _spotted(_table(), [_water], lang),
          translate: _lang(lang),
        ).single;
        expect(line, endsWith(said));
      }
      await LinkReactions.set(_water, LinkReaction.unsure);
      expect(
        ReportPatterns.lines(
          _spotted(_table(), [_water], 'en'),
          translate: _lang('en'),
        ).single,
        isNot(contains('recognises')),
      );
    });

    test('the words on the buttons, in both languages', () {
      final en = _lang('en'), nl = _lang('nl');
      expect(
        [en('react.right'), en('react.unsure'), en('react.hidden')],
        ['Sounds right', 'Not sure', "Doesn't fit me"],
      );
      expect(
        [nl('react.right'), nl('react.unsure'), nl('react.hidden')],
        ['Klopt', 'Weet ik niet', 'Past niet bij mij'],
      );
    });
  });
}
