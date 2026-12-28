import 'dart:convert';
import 'dart:io';

import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/patterns/pattern_reader.dart';
import 'package:advice_log/services/patterns/spotted_patterns.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:advice_log/widgets/spotted_patterns.dart';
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

final _water = SpottedLink(
  complaintId: 'cx:pain|headache',
  thingId: 'th:little_water',
  observation:
      'Your headaches mostly came on days you drank very little water.',
  dates: [DateTime(2026, 11, 2), DateTime(2026, 11, 4), DateTime(2026, 11, 7)],
  byModel: true,
);

final _runs = SpottedLink(
  complaintId: 'cx:injury|knee',
  thingId: 'th:running',
  observation: 'Your knee was sore after the days you ran.',
  dates: [DateTime(2026, 11, 3), DateTime(2026, 11, 6)],
  byModel: true,
);

/// What the app itself must never say (the brief's list).
final _banned = RegExp(
  r'caus|trigger|diagnos|detect|predict|monitor|oorzaak|veroorza|'
  r'voorspel|opspor|diagnose',
  caseSensitive: false,
);

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_patterns_report');
    await Database.initForTesting(dir.path);
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('every noticed link lands in the report section, with its days', () {
    final s = Spotted(links: [_water, _runs], entries: 9);
    final lines = ReportPatterns.lines(s, translate: _lang('en'));
    expect(lines, hasLength(2));
    expect(lines.first, startsWith('(Possible link) Your headaches mostly'));
    expect(lines.first, contains('Days: Nov 2, Nov 4, Nov 7.'));
  });

  test('a focus report keeps only links about its complaints', () {
    final s = Spotted(links: [_water, _runs], entries: 9);
    final lines = ReportPatterns.lines(
      s,
      translate: _lang('en'),
      complaints: {'knee'},
    );
    expect(lines, hasLength(1));
    expect(lines.single, contains('knee'));
  });

  test('left out stays out, and can be added back', () async {
    await ReportPatterns.setInReport(_water, false);
    final s = Spotted(links: [_water, _runs], entries: 9);
    expect(ReportPatterns.inReport(_water), isFalse);
    expect(ReportPatterns.lines(s, translate: _lang('en')), [contains('knee')]);
    // Still out after reading the settings again.
    expect(ReportPatterns.leftOut(), {_water.id});
    await ReportPatterns.setInReport(_water, true);
    expect(ReportPatterns.lines(s, translate: _lang('en')), hasLength(2));
  });

  test('links survive being stored', () {
    final back = SpottedLink.fromJson(jsonDecode(jsonEncode(_water.toJson())))!;
    expect(back.id, _water.id);
    expect(back.dates, _water.dates);
    expect(back.observation, _water.observation);
  });

  test('the report puts the section near the top, after the questions', () {
    final text = ReportBuilder(translate: _lang('en')).build(
      chats: const [],
      checkIns: const [],
      options: ReportOptions(
        from: DateTime(2026, 11, 1),
        to: DateTime(2026, 11, 30),
      ),
      toDiscuss: const ['Ask about the headaches'],
      patternsToDiscuss: ReportPatterns.lines(
        Spotted(links: [_water], entries: 9),
        translate: _lang('en'),
      ),
    );
    final heading = text.indexOf('PATTERNS TO DISCUSS');
    expect(heading, greaterThan(text.indexOf('Ask about the headaches')));
    expect(
      text.substring(heading),
      contains('1. (Possible link) Your headaches'),
    );
    expect(text.substring(heading), contains('not a diagnosis'));
  });

  group('wording', () {
    for (final lang in ['en', 'nl']) {
      test('$lang: says it noticed and added it to the report, no tallies', () {
        final t = _lang(lang);
        final note = receiptNote(
          t('spotted.about', args: {'complaint': 'x', 'days': 'y'}),
          inReport: true,
          translate: t,
        );
        expect(note, isNot(matches(RegExp(r'\d'))));
        expect(t('spotted.in_report'), isNot(matches(RegExp(r'\d'))));
        expect(t('spotted.noticed'), isNot(matches(RegExp(r'\d'))));
        expect(
          t('spotted.in_report'),
          lang == 'en'
              ? "I've added this to your doctor's report to discuss."
              : 'Ik heb dit in je verslag voor de arts gezet, om te bespreken.',
        );
        expect(note, contains(lang == 'en' ? 'noticed' : 'zag'));
        for (final key in [
          'spotted.noticed',
          'spotted.in_report',
          'spotted.left_out',
          'spotted.receipt_note',
          'spotted.receipt_in_report',
          'spotted.rule',
          'spotted.about',
          'noticed.nothing_yet',
          'noticed.looking',
          'noticed.ai_row',
          'noticed.by_words',
        ]) {
          final s = t(key);
          expect(_banned.hasMatch(s), isFalse, reason: '$lang $key: $s');
        }
      });
    }
  });
}
