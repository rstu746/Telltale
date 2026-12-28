import 'dart:convert';
import 'dart:io';

import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/patterns/day_table.dart';
import 'package:advice_log/services/patterns/pattern_reader.dart';
import 'package:advice_log/services/patterns/pattern_words.dart';
import 'package:advice_log/services/timings.dart';
import 'package:flutter_test/flutter_test.dart';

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

final DateTime _start = DateTime(2026, 10, 1);

DateTime _day(int d) => Days.add(_start, d);

String _iso(int d) =>
    '${_day(d).year}-${'${_day(d).month}'.padLeft(2, '0')}-'
    '${'${_day(d).day}'.padLeft(2, '0')}';

DayEntry _entry(int day, List<String> complaints, String words) => (
  at: _day(day).add(const Duration(hours: 20)),
  complaints: complaints,
  words: words,
);

PatternWords _words() => PatternWords(
  translate: _lang('en'),
  complaintName: (k) => k.split('|').last,
);

/// 40 days: headaches with little water (days 2, 9, 16, 23, 30), a sore
/// knee after runs (days 5, 12, 26), dizziness twice (days 19, 33) and a
/// stomach ache once (day 36); the other days fine.
DayTable _month() {
  final entries = <DayEntry>[];
  for (var d = 0; d < 40; d++) {
    entries.add(switch (d) {
      2 ||
      9 ||
      16 ||
      23 ||
      30 => _entry(d, ['pain|Headache'], 'Headache, only one glass of water'),
      5 ||
      12 ||
      26 => _entry(d, ['body:knee|Knee pain'], 'Knee sore after a run'),
      19 || 33 => _entry(d, ['Dizziness'], 'Dizzy, skipped lunch'),
      36 => _entry(d, ['Stomach ache'], 'Stomach ache'),
      _ => _entry(d, [], 'Fine day, nothing special'),
    });
  }
  return DayTable.build(from: _start, to: _day(39), entries: entries);
}

/// A model that answers per complaint, from the prompt's first line.
class _Engine implements LlmEngine {
  _Engine(this.replies);

  /// The reply per complaint name; a missing one fails.
  final Map<String, Map<String, dynamic>> replies;
  final prompts = <String>[];
  final systems = <String>[];
  final tokens = <int?>[];
  final schemas = <Map<String, dynamic>>[];

  @override
  LlmLocation get location => LlmLocation.device;

  @override
  String get displayName => 'Fake';

  @override
  Future<String> chat({
    required String system,
    required List<LlmTurn> history,
    double? temperature,
    int? maxOutputTokens,
    void Function(String partial)? onPartial,
  }) async => '';

  @override
  Future<Map<String, dynamic>> json({
    required String system,
    required String prompt,
    required Map<String, dynamic> schema,
    int? maxOutputTokens,
  }) async {
    prompts.add(prompt);
    systems.add(system);
    tokens.add(maxOutputTokens);
    schemas.add(schema);
    final first = prompt.split('\n').first;
    for (final e in replies.entries) {
      if (first == 'Complaint to look at: ${e.key}') return e.value;
    }
    throw const LlmException('IncompleteStructuredOutputException');
  }
}

Map<String, dynamic> _links(List<(String, String, String, List<int>)> ls) => {
  'links': [
    for (final (complaint, thing, observation, days) in ls)
      {
        'complaint': complaint,
        'thing': thing,
        'observation': observation,
        'dates': [for (final d in days) _iso(d)],
      },
  ],
};

void main() {
  final water = _lang('en')('things.little_water');

  test('the complaints read: at most 3, most days first, 2 days or more', () {
    final top = PatternReader.topComplaints(_month());
    expect(top.map((f) => f.id), [
      'cx:pain|Headache',
      'cx:body:knee|Knee pain',
      'cx:Dizziness',
    ]);
  });

  test('one complaint\'s digest: its days, the days around them, a few '
      'without', () {
    final t = _month();
    final digest = PatternReader.complaintDigest(
      t,
      _words(),
      'cx:pain|Headache',
    );
    final days = digest.split('\n').map((l) => l.substring(0, 10)).toList();
    for (final d in [2, 9, 16, 23, 30]) {
      expect(days, contains(_iso(d)));
      expect(days, contains(_iso(d - 1)));
      expect(days, contains(_iso(d + 1)));
    }
    // 15 days around the headaches, and no more than 6 others.
    expect(days.length, lessThanOrEqualTo(15 + PatternReader.contrastDays));
    expect(days.length, greaterThan(15));
    expect(days, orderedEquals([...days]..sort()));
    // Smaller than the whole window's.
    final all = PatternReader.digest(t, _words());
    expect(days.length, lessThan(all.split('\n').length));
    expect(digest.length, lessThan(all.length));
    expect(digest.length, lessThanOrEqualTo(PatternReader.maxComplaintDigest));
  });

  test('what the user added is kept for the complaint read only', () {
    final digest = PatternReader.complaintDigest(
      _month(),
      _words(),
      'cx:pain|Headache',
      details: {
        _day(2): ['headache: behind the eyes', 'knee pain: on the inside'],
      },
    );
    expect(digest, contains('behind the eyes'));
    expect(digest, isNot(contains('on the inside')));
  });

  test('one small read per complaint, merged and grounded', () async {
    final engine = _Engine({
      'headache': _links([
        (
          'headache',
          water,
          'Your headaches mostly came on days you drank very little water.',
          [2, 9, 16],
        ),
        // Another complaint in a headache read: left to its own read.
        ('knee pain', 'running', 'Your knee hurt after runs.', [5, 12]),
      ]),
      'knee pain': _links([
        (
          'knee pain',
          'running',
          'Your knee was sore on run days.',
          [5, 12, 26],
        ),
      ]),
      'dizziness': _links([
        // Made-up days: dropped, as ever.
        ('dizziness', water, 'You felt dizzy on dry days.', [3, 4]),
      ]),
    });
    final result = await PatternReader(
      () => engine,
    ).readByComplaint(table: _month(), words: _words(), entries: 40);
    expect(engine.prompts, hasLength(3));
    expect(engine.prompts.first, startsWith('Complaint to look at: headache'));
    expect(engine.tokens, everyElement(PatternReader.complaintOutputTokens));
    expect(engine.schemas, everyElement(same(PatternReader.complaintSchema)));
    expect(engine.systems.first, contains('At most 2 links'));
    expect(result!.complete, isTrue);
    expect(result.links.map((l) => l.id), [
      'th:little_water>cx:pain|Headache',
      'th:running>cx:body:knee|Knee pain',
    ]);
    expect(result.links.last.observation, 'Your knee was sore on run days.');
    // Each read is timed, without its words.
    expect(
      Timings.all().where((t) => t.kind == TimingKind.readerPass),
      hasLength(greaterThanOrEqualTo(3)),
    );
  });

  test('a complaint whose read fails costs only that complaint', () async {
    final engine = _Engine({
      'headache': _links([
        (
          'headache',
          water,
          'Your headaches mostly came on days you drank very little water.',
          [2, 9, 16],
        ),
      ]),
    });
    final result = await PatternReader(
      () => engine,
    ).readByComplaint(table: _month(), words: _words(), entries: 40);
    expect(engine.prompts, hasLength(3));
    expect(result!.links.single.thingId, 'th:little_water');
  });

  test('every read failing: nothing read, what was shown stays', () async {
    final engine = _Engine({});
    final result = await PatternReader(
      () => engine,
    ).readByComplaint(table: _month(), words: _words(), entries: 40);
    expect(result, isNull);
    // And read(): the rules take over, as before.
    final links = await PatternReader(() => engine).read(
      table: _month(),
      words: _words(),
      entries: 40,
      translate: _lang('en'),
    );
    expect(links, isNotEmpty);
    expect(links.every((l) => !l.byModel), isTrue);
  });

  test('a save while reading stops before the next complaint', () async {
    final engine = _Engine({'headache': _links([])});
    var saved = false;
    final result = await PatternReader(() => engine).readByComplaint(
      table: _month(),
      words: _words(),
      entries: 40,
      stop: () {
        final now = saved;
        saved = true;
        return now;
      },
    );
    expect(engine.prompts, hasLength(1));
    expect(result!.complete, isFalse);
  });

  test('at most 2 links a complaint', () async {
    final engine = _Engine({
      'headache': _links([
        ('headache', water, 'Your headaches came on dry days.', [2, 9, 16]),
        ('headache', water, 'Your headaches came on dry days.', [16, 23, 30]),
        (
          'headache',
          'fine day',
          'Your headaches came on fine days.',
          [2, 9, 16],
        ),
      ]),
    });
    final result = await PatternReader(
      () => engine,
    ).readByComplaint(table: _month(), words: _words(), entries: 40);
    expect(
      result!.links.where((l) => l.complaintId == 'cx:pain|Headache').length,
      lessThanOrEqualTo(PatternReader.maxLinksPerComplaint),
    );
  });
}
