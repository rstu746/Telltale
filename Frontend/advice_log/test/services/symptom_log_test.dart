import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/symptom_log.dart';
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

Chat _e(
  String id,
  DateTime at,
  String domain,
  String tag, {
  List<(String, String)> others = const [],
  int? severity,
}) => Chat(
  id: id,
  title: tag,
  createdAt: at,
  domainId: domain,
  tag: tag,
  // Written on the old five-point scale; stored doubled, as the one-time
  // migration to 0-10 stores them.
  severity: severity == null ? null : severity * 2,
  // Tapped by the user: only those show and are compared.
  ratings: severity == null
      ? const {}
      : {
          ComplaintCounts.keyOf(Topic(HealthDomain.fromId(domain), tag)):
              severity * 2,
        },
  otherDomainIds: [for (final o in others) o.$1],
  otherTags: [for (final o in others) o.$2],
);

void main() {
  setUpAll(() => initializeDateFormatting('en'));
  final t = _english();

  // Headaches on Mondays (2, 9, 16, 23 Nov 2026), mostly in the morning,
  // with coffee mentioned; a cold in between; a run on its own.
  final entries = [
    for (final (i, d) in [2, 9, 16, 23].indexed)
      _e(
        'h$d',
        DateTime(2026, 11, d, 8, 30),
        'headache',
        'Headache',
        severity: 2 + i,
        others: d == 16 ? [('sleep', 'Poor sleep')] : const [],
      ),
    _e('c11', DateTime(2026, 11, 11, 19), 'respiratory', 'Cold'),
    _e('c12', DateTime(2026, 11, 12, 19), 'respiratory', 'Cold'),
    _e('c13', DateTime(2026, 11, 13, 19), 'respiratory', 'Cold'),
    _e('r14', DateTime(2026, 11, 14, 10), 'fitness', 'Run'),
  ];
  final words = {
    'h2': 'headache again, too much coffee yesterday',
    'h9': 'woke up with a headache, had three coffees',
    'h16': 'headache and slept badly, coffee did not help',
    'h23': 'pounding headache this morning, coffee',
    'c11': 'got a cold',
    'c12': 'cold still bad',
    'c13': 'cold still there',
    'r14': 'ran 5k',
  };
  SymptomLog log() => SymptomLog(
    entries,
    from: DateTime(2026, 11, 1),
    to: DateTime(2026, 11, 30),
    textOf: (c) => words[c.id] ?? '',
    translate: t,
    locale: 'en',
  );

  test('every symptom in the period, newest first, without workouts', () {
    final l = log();
    expect(l.mentions.map((m) => m.entry.id), [
      'h23',
      'h16',
      'c13',
      'c12',
      'c11',
      'h9',
      'h2',
    ]);
    expect(l.complaints.map((c) => c.key), contains('headache'));
    expect(l.complaints.any((c) => c.domain.id == 'fitness'), isFalse);
    expect(l.days, 30);
  });

  test('entry keys agree with the counts', () {
    final l = log();
    for (final c in l.complaints) {
      expect(
        l.mentions.where((m) => m.keys.contains(c.key)).length,
        c.count,
        reason: c.key,
      );
    }
    expect(
      ComplaintCounts.entryKeys(
        entries.first,
        label: (t) => t.tag,
        alarmed: true,
      ).first.key,
      'alarm|headache',
    );
  });

  test('filter by complaint and by what was written', () {
    final l = log();
    expect(l.filter(key: 'headache').length, 4);
    expect(l.filter(query: 'coffee').length, 4);
    expect(l.filter(key: 'respiratory', query: 'still').length, 2);
    // A complaint's name matches too.
    expect(l.filter(query: 'cold').length, 3);
  });

  test('run and severity are counted, no unchecked weekday', () {
    final f = log().findings(key: 'headache');
    expect(
      f.first,
      'Headache on 4 of the 8 days you wrote in the journal (30-day period).',
    );
    // Four Mondays out of four is no pattern without a check: no weekday
    // or time-of-day claims here (the pattern finder makes those).
    expect(f.any((s) => s.contains('most often on a')), isFalse);
    expect(f.any((s) => s.contains('mostly in the')), isFalse);
    expect(log().findings().any((s) => s.contains('Monday')), isFalse);
    expect(f.any((s) => s.startsWith('Severity of headache went up')), isTrue);
    // Links with coffee are left to the pattern finder, which checks them
    // over months first.
    expect(f.any((s) => s.contains('coffee')), isFalse);
    final cold = log().findings(key: 'respiratory');
    expect(
      cold,
      contains('Longest run of cold: 3 days in a row, from Nov 11.'),
    );
  });

  test('nl: no unchecked weekday or time of day either', () async {
    await initializeDateFormatting('nl');
    final data = jsonDecode(
      File('assets/translations/nl.json').readAsStringSync(),
    );
    String nl(String key, {Map<String, String>? args}) {
      Object? node = data;
      for (final part in key.split('.')) {
        node = (node as Map)[part];
      }
      var text = node is Map ? node['other'] as String : node as String;
      args?.forEach((k, v) => text = text.replaceAll('{$k}', v));
      return text;
    }

    final l = SymptomLog(
      entries,
      from: DateTime(2026, 11, 1),
      to: DateTime(2026, 11, 30),
      textOf: (c) => words[c.id] ?? '',
      translate: nl,
      locale: 'nl',
    );
    for (final f in [l.findings(key: 'headache'), l.findings()]) {
      expect(f, isNotEmpty);
      expect(f.any((s) => s.contains('maandag')), isFalse);
      expect(f.any((s) => s.contains('ochtend')), isFalse);
    }
  });

  test('all symptoms read as a sentence', () {
    expect(
      log().findings().first,
      'Symptoms on 7 of the 8 days you wrote in the journal (30-day period).',
    );
  });

  test('the digest gives the model days, hours, words and mentions', () {
    final d = log().digest(key: 'headache');
    expect(d, contains('4 entries with symptoms of "Headache"'));
    expect(d, contains('2026-11-09 Mon 08:30: Headache, severity 6/10'));
    expect(d, contains('mentions coffee'));
    expect(d, contains('"woke up with a headache, had three coffees"'));
    expect(d, isNot(contains('ran 5k')));
    expect(d, contains('Counted by the app:'));
  });

  test('a digest too long for the model is sent shorter', () async {
    final many = [
      for (var i = 0; i < 45; i++)
        _e('m$i', DateTime(2026, 10, 1 + i, 9), 'headache', 'Headache'),
    ];
    final l = SymptomLog(
      many,
      from: DateTime(2026, 10, 1),
      to: DateTime(2026, 11, 15),
      textOf: (c) =>
          'headache behind my eyes after a short night and two coffees, '
          'it eased after lunch but came back in the evening (${c.id})',
      translate: t,
      locale: 'en',
    );
    final full = l.digest();
    final room = full.length ~/ 2;
    final short = l.digest(maxChars: room);
    expect(short.length, lessThanOrEqualTo(room));
    expect(short, contains('Entries per complaint'));
    expect(short, contains('2026-11-14'), reason: 'the latest are kept');
    expect(short, isNot(contains('- 2026-10-01 ')));

    final device = _Engine(
      LlmLocation.device,
      '- Headache came up 4 times.\nWorth noting next time: coffee.',
      room: room,
    );
    // The report summary ("Writing help") is the one model use left.
    final lines =
        await AssistantService(
          engine: () => null,
          writingHelp: () => device,
        ).summarizePeriod(
          digest: full,
          languageCode: 'en',
          shorter: (max) => l.digest(maxChars: max),
        );
    expect(lines, isNotNull);
    expect(device.tried.first, full.length);
    expect(device.seen!.length, lessThanOrEqualTo(room));
    expect(
      AssistantService.tooLong(const LlmException('model crashed')),
      isFalse,
    );
  });

  test('the report gets the counts, each line once, and no links', () {
    final lines = log().reportLines();
    expect(lines.first, startsWith('Headache on 4 of the 8 days'));
    expect(lines.toSet(), hasLength(lines.length));
    expect(lines.any((l) => l.contains('coffee')), isFalse);
    expect(lines.any((l) => l.startsWith('Longest run of cold')), isTrue);
    // Only one finding needs few days; a one-off complaint is left out.
    expect(lines.any((l) => l.startsWith('Poor sleep on')), isFalse);
  });

  test('no diagnosis or cause from the model', () {
    final lines = AssistantService.patternLines(
      '- Your headaches are consistent with migraine.\n'
      '- Coffee causes your headaches.\n'
      '- This could be a sign of an iron deficiency.\n'
      '- Dit wijst op een prikkelbare darm.\n'
      '- Headache came up with coffee in 4 of 4 entries.',
    );
    expect(lines, ['Headache came up with coffee in 4 of 4 entries.']);
  });

  test('plain counts in Dutch and English are kept, guesses are not', () {
    final lines = AssistantService.patternLines(
      '- Je hebt 4 keer koffie genoemd bij hoofdpijn.\n'
      '- Je hebt vaker slecht geslapen op dagen met hoofdpijn.\n'
      '- Je hebt waarschijnlijk migraine.\n'
      '- Je hebt mogelijk een ijzertekort.\n'
      '- Je hebt misschien last van stress.\n'
      '- You have mentioned coffee in 4 headache entries.\n'
      '- You have logged poor sleep on 3 of those days.\n'
      '- You have IBS.\n'
      '- You may have a food intolerance.',
    );
    expect(lines, [
      'Je hebt 4 keer koffie genoemd bij hoofdpijn.',
      'Je hebt vaker slecht geslapen op dagen met hoofdpijn.',
      'You have mentioned coffee in 4 headache entries.',
      'You have logged poor sleep on 3 of those days.',
    ]);
  });

  test('model lines: bullets stripped, no diagnosis, no repeats', () {
    final lines = AssistantService.patternLines(
      '- **Headache** came up on 4 Mondays, all in the morning.\n'
      '- Headache came up on 4 Mondays, all in the morning.\n'
      '- You probably have caffeine withdrawal.\n'
      '2. Coffee was mentioned in every headache entry.\n'
      'Worth noting next time: how much coffee you had the day before.\n'
      '- This line was cut off and',
    );
    expect(lines, [
      'Headache came up on 4 Mondays, all in the morning.',
      'Coffee was mentioned in every headache entry.',
      'Worth noting next time: how much coffee you had the day before.',
    ]);
  });

  test('a title that only strings labels together reads as a phrase', () {
    expect(
      AssistantService.joinLabels('Knee pain headache', [
        'Knee pain',
        'Headache',
      ]),
      'Knee pain and headache',
    );
    expect(
      AssistantService.joinLabels('Hoofdpijn misselijkheid IBS', [
        'Misselijkheid',
        'IBS',
        'Hoofdpijn',
      ], and: 'en'),
      'Hoofdpijn, misselijkheid en IBS',
    );
    // A real title, or one label, stays as it was.
    expect(
      AssistantService.joinLabels('Sore knees after the walk', ['Knee pain']),
      'Sore knees after the walk',
    );
    expect(AssistantService.joinLabels('Headache', ['Headache']), 'Headache');
  });
}

class _Engine implements LlmEngine {
  _Engine(this.location, this.reply, {this.room});

  @override
  final LlmLocation location;
  final String reply;
  String? seen;

  /// The longest input the model takes, like a context window.
  final int? room;
  final tried = <int>[];

  @override
  String get displayName => 'Test';

  @override
  Future<String> chat({
    required String system,
    required List<LlmTurn> history,
    double? temperature,
    int? maxOutputTokens,
    void Function(String partial)? onPartial,
  }) async {
    final text = history.last.text;
    tried.add(text.length);
    if (room != null && text.length > room!) {
      throw const LlmException(
        'ContextLimitException: Input token ids are too long',
      );
    }
    seen = text;
    return reply;
  }

  @override
  Future<Map<String, dynamic>> json({
    required String system,
    required String prompt,
    required Map<String, dynamic> schema,
    int? maxOutputTokens,
  }) async => {};
}
