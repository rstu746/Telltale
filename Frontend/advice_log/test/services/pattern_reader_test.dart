import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/patterns/day_table.dart';
import 'package:advice_log/services/patterns/pattern_reader.dart';
import 'package:advice_log/services/patterns/pattern_words.dart';
import 'package:advice_log/services/patterns/things.dart';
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

final DateTime _start = DateTime(2026, 11, 2);

DateTime _day(int d) => Days.add(_start, d);

DayEntry _entry(int day, List<String> complaints, String words) => (
  at: _day(day).add(const Duration(hours: 20)),
  complaints: complaints,
  words: words,
);

/// Headaches on the days with very little water, water fine otherwise.
DayTable _water({int days = 10, List<DayThings> modelThings = const []}) {
  final entries = <DayEntry>[
    _entry(0, ['pain|Headache'], 'only one glass of water, busy at the desk'),
    _entry(1, [], 'drank plenty, nice walk'),
    _entry(2, ['pain|Headache'], 'barely drank anything today'),
    _entry(3, [], 'normal day'),
    _entry(4, [], 'quiet'),
    _entry(5, ['pain|Headache'], 'very little water again'),
    _entry(6, [], 'fine'),
  ];
  return DayTable.build(
    from: _start,
    to: _day(days - 1),
    entries: [
      for (final e in entries)
        if (e.at.isBefore(_day(days))) e,
    ],
    modelThings: modelThings,
  );
}

PatternWords _words(String lang) => PatternWords(
  translate: _lang(lang),
  complaintName: (k) => k.split('|').last,
);

String _iso(int d) =>
    '${_day(d).year}-${'${_day(d).month}'.padLeft(2, '0')}-'
    '${'${_day(d).day}'.padLeft(2, '0')}';

class _FakeEngine implements LlmEngine {
  _FakeEngine(this.reply);

  final Map<String, dynamic> reply;
  int calls = 0;
  String lastPrompt = '';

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
    calls++;
    lastPrompt = prompt;
    return reply;
  }
}

Map<String, dynamic> _link(
  String observation,
  List<int> days, {
  String complaint = 'headache',
  String thing = 'drinking little water',
}) => {
  'links': [
    {
      'complaint': complaint,
      'thing': thing,
      'observation': observation,
      'dates': [for (final d in days) _iso(d)],
    },
  ],
};

Future<List<SpottedLink>> _read(
  _FakeEngine engine, {
  int entries = 7,
  DayTable? table,
}) => PatternReader(() => engine).read(
  table: table ?? _water(),
  words: _words('en'),
  entries: entries,
  translate: _lang('en'),
);

void main() {
  group('reads across entries, never one on its own', () {
    test('4 entries: the reader does not run', () async {
      final engine = _FakeEngine(
        _link('Your headaches came on days with little water.', [0, 2, 5]),
      );
      final links = await _read(engine, entries: 4);
      expect(links, isEmpty);
      expect(engine.calls, 0);
    });

    test('5 entries: it reads the whole window at once', () async {
      final engine = _FakeEngine(
        _link(
          'Your headaches mostly came on days you drank very little water.',
          [0, 2, 5],
        ),
      );
      final links = await _read(engine, entries: 5);
      expect(engine.calls, 1);
      expect(links, hasLength(1));
      expect(links.single.thingId, 'th:little_water');
      expect(links.single.complaintId, 'cx:pain|Headache');
      expect(links.single.dates, [_day(0), _day(2), _day(5)]);
      expect(links.single.byModel, isTrue);
      // Every logged day is in the digest it read.
      for (final d in [0, 1, 2, 3, 4, 5, 6]) {
        expect(engine.lastPrompt, contains(_iso(d)));
      }
    });

    test('a link that rests on one entry is dropped', () async {
      final engine = _FakeEngine(
        _link('Your headaches came on a day with little water.', [0]),
      );
      expect(await _read(engine), isEmpty);
    });
  });

  group('grounding: the days must hold up', () {
    test('made-up days are dropped, and so is the link', () async {
      // Day 1 and 3: no headache; day 30: not in the journal at all.
      final engine = _FakeEngine(
        _link('Your headaches came on days with little water.', [1, 3, 30]),
      );
      expect(await _read(engine), isEmpty);
    });

    test('only the days that hold up are kept', () async {
      final engine = _FakeEngine(
        _link('Your headaches came on days with little water.', [0, 1, 2, 5]),
      );
      final links = await _read(engine);
      expect(links.single.dates, [_day(0), _day(2), _day(5)]);
    });

    test('a name that is not in the journal is dropped', () async {
      final engine = _FakeEngine(
        _link('Your headaches came on days with cheese.', [
          0,
          2,
        ], thing: 'cheese'),
      );
      expect(await _read(engine), isEmpty);
    });
  });

  group('words: describe only', () {
    for (final bad in [
      'Little water causes your headaches.',
      'Your headaches are triggered by drinking too little.',
      'You should drink more water to avoid headaches.',
      'This looks like dehydration.',
      'Your headaches are linked to water.',
      'Je hoofdpijn wordt veroorzaakt door te weinig water.',
    ]) {
      test('dropped: "$bad"', () async {
        final engine = _FakeEngine(_link(bad, [0, 2, 5]));
        expect(await _read(engine), isEmpty);
      });
    }

    test('a condition is not named next to a complaint', () {
      expect(
        PatternReader.fits(
          'Your headaches came with migraine days.',
          'headache',
        ),
        isFalse,
      );
      // The user's own complaint may be named as they called it.
      expect(
        PatternReader.fits(
          'Your migraines came after late nights.',
          'migraine',
        ),
        isTrue,
      );
    });

    test('bad model JSON gives no link, and the rules take over', () async {
      final engine = _FakeEngine({'links': 'nope'});
      expect(await _read(engine), isEmpty);
      final none = _FakeEngine({});
      expect(await _read(none), isEmpty);
    });
  });

  group('without a model: built-in rules', () {
    test('little water and headaches, in fixed words without counts', () async {
      final links = await PatternReader(() => null).read(
        table: _water(),
        words: _words('en'),
        entries: 7,
        translate: _lang('en'),
      );
      final water = links.firstWhere((l) => l.thingId == 'th:little_water');
      expect(water.byModel, isFalse);
      expect(water.dates, [_day(0), _day(2), _day(5)]);
      expect(
        water.observation,
        'Your headaches often came on or just after days you drank little '
        'water.',
      );
      expect(water.observation, isNot(matches(RegExp(r'\d'))));
      expect(PatternReader.fits(water.observation, 'headache'), isTrue);
    });

    test('the same in Dutch', () async {
      final links = PatternReader.rules(
        _water(),
        _words('nl'),
        translate: _lang('nl'),
      );
      final water = links.firstWhere((l) => l.thingId == 'th:little_water');
      expect(water.observation, contains('vaak op of vlak na'));
      expect(PatternReader.fits(water.observation, 'hoofdpijn'), isTrue);
    });

    test('one day together is not enough', () {
      final t = DayTable.build(
        from: _start,
        to: _day(6),
        entries: [
          _entry(0, ['pain|Headache'], 'only one glass of water'),
          for (var d = 1; d < 6; d++) _entry(d, [], 'fine'),
        ],
      );
      expect(
        PatternReader.rules(t, _words('en'), translate: _lang('en')),
        isEmpty,
      );
    });
  });

  group('without a model: the pairs the trial planted', () {
    DayTable table(
      List<(int, List<String>, String)> days, {
      List<ExerciseSession> sessions = const [],
    }) => DayTable.build(
      from: _start,
      to: _day(days.map((d) => d.$1).reduce((a, b) => a > b ? a : b)),
      entries: [for (final (d, c, w) in days) _entry(d, c, w)],
      sessions: sessions,
    );

    test('alcohol, then tired the next day', () {
      final t = table([
        (0, [], '2 glasses of wine with dinner'),
        (1, ['fatigue'], 'Knackered, no energy at all'),
        (2, [], 'Good mood today'),
        (3, [], 'Pints watching the match'),
        (4, ['fatigue'], 'Flat and tired all day'),
        (5, [], 'Nothing much to report'),
        (6, [], 'Drinks after work, bit too many'),
        (7, ['fatigue'], 'Shattered'),
      ]);
      final links = PatternReader.rules(
        t,
        _words('en'),
        translate: _lang('en'),
      );
      final l = links.firstWhere((l) => l.thingId == 'th:alcohol');
      expect(l.complaintId, 'cx:fatigue');
      expect(l.dates, [_day(1), _day(4), _day(7)]);
      expect(PatternReader.fits(l.observation, 'fatigue'), isTrue);
    });

    test('alcohol and a low mood the day after, from check-ins too', () {
      final t = DayTable.build(
        from: _start,
        to: _day(8),
        entries: [
          _entry(0, [], 'Bottle of wine with mates'),
          _entry(2, [], 'Quiet day'),
          _entry(3, [], 'Couple of gin and tonics'),
          _entry(6, [], 'Few beers at the pub'),
        ],
        checkIns: [
          for (final (d, mood) in [
            (1, 2),
            (2, 8),
            (4, 2),
            (5, 8),
            (7, 2),
            (8, 8),
          ])
            CheckIn(
              day: CheckIn.dayKey(_day(d)),
              timestamp: _day(d),
              mood: mood,
              energy: 6,
            ),
        ],
      );
      final links = PatternReader.rules(
        t,
        _words('en'),
        translate: _lang('en'),
      );
      expect(
        links.where((l) => l.thingId == 'th:alcohol').map((l) => l.complaintId),
        contains('mood_low'),
      );
    });

    test('dairy and the stomach', () {
      final t = table([
        (0, ['digestive'], 'Ice cream after dinner, stomach cramps'),
        (1, [], 'Rice and dal, nice walk'),
        (2, ['digestive'], 'Cereal with milk for breakfast. So bloated'),
        (3, [], 'Oat milk porridge'),
        (4, ['digestive'], 'Mac n cheese for tea, belly pain'),
        (5, [], 'Chicken salad for lunch'),
      ]);
      final links = PatternReader.rules(
        t,
        _words('en'),
        translate: _lang('en'),
      );
      final l = links.firstWhere((l) => l.thingId == 'th:dairy');
      expect(l.complaintId, 'cx:digestive');
      expect(l.dates, [_day(0), _day(2), _day(4)]);
    });

    test('a skipped meal and dizziness, in Dutch', () {
      final t = table([
        (0, [], 'Netjes 3 maaltijden gegeten'),
        (1, ['dizziness'], 'Lunch vergeten door vergaderingen, duizelig'),
        (2, [], 'Lekkere lunch gehad'),
        (3, ['dizziness'], 'Geen tijd gehad voor lunch. Even draaierig'),
        (4, [], 'Goed ontbeten'),
        (
          5,
          ['dizziness'],
          'Pas om 4 uur iets gegeten. Duizelig bij het opstaan',
        ),
      ]);
      final links = PatternReader.rules(
        t,
        _words('nl'),
        translate: _lang('nl'),
      );
      final l = links.firstWhere((l) => l.thingId == 'th:skipped_meal');
      expect(l.complaintId, 'cx:dizziness');
      expect(l.dates, [_day(1), _day(3), _day(5)]);
      expect(l.observation, contains('kwam vaak op of vlak na'));
    });

    test('a party is not alcohol: no alcohol link for headaches after one', () {
      final t = table([
        (0, [], 'Feestje, pas om half 3 thuis'),
        (1, ['headache'], 'Hoofdpijn achter mn ogen'),
        (2, [], 'Koffie gedronken met een collega'),
        (3, ['headache'], 'Hoofdpijn'),
        (4, [], 'Prima dag, feestje'),
        (5, ['headache'], 'Barstende hoofdpijn'),
      ]);
      expect(t.features['th:alcohol'], isNull);
      final links = PatternReader.rules(
        t,
        _words('nl'),
        translate: _lang('nl'),
      );
      expect(links.where((l) => l.thingId == 'th:alcohol'), isEmpty);
    });

    test('one day together is still not enough', () {
      final t = table([
        (0, [], 'Ice cream after dinner'),
        (1, ['digestive'], 'Bloated'),
        (2, [], 'Rice and dal'),
        (3, [], 'Cheese on toast'),
        (5, ['digestive'], 'Bloated again'),
      ]);
      final links = PatternReader.rules(
        t,
        _words('en'),
        translate: _lang('en'),
      );
      expect(links.where((l) => l.thingId == 'th:dairy'), isEmpty);
    });
  });

  group('long runs', () {
    ExerciseSession run(int d, double km) => ExerciseSession(
      id: 'r$d',
      at: _day(d).add(const Duration(hours: 8)),
      activity: Activity.run,
      minutes: 0,
      distanceKm: km,
      fromJournal: true,
    );

    // The runner of the trial: knee pain after the long runs, not the
    // short ones.
    DayTable runner(String lang) => DayTable.build(
      from: _start,
      to: _day(13),
      entries: [
        _entry(0, [
          'pain|knee',
        ], 'Long run today, 18k along the river. Knee pain'),
        _entry(1, [], 'Rest day'),
        _entry(2, [], 'Quick 5km before work'),
        _entry(3, ['pain|knee'], '19 km in the rain, right knee aching'),
        _entry(4, [], 'Easy 5k'),
        _entry(5, [], '6km recovery jog'),
        _entry(6, ['pain|knee'], 'Sunday long run, 16 km. Knee is niggling'),
        _entry(7, [], '8k tempo run'),
        _entry(8, [], 'Rest day'),
        _entry(9, ['pain|knee'], 'Big one today, 20k, knee is sore'),
        _entry(10, [], 'Easy 5k'),
        _entry(11, [], '6km recovery jog'),
        _entry(12, [], 'Rest day'),
        _entry(13, [], '7k with some intervals'),
      ],
      sessions: [
        run(0, 18),
        run(2, 5),
        run(3, 19),
        run(4, 5),
        run(5, 6),
        run(6, 16),
        run(7, 8),
        run(9, 20),
        run(10, 5),
        run(11, 6),
        run(13, 7),
      ],
    );

    test('a run of 15 km or more is a long run', () {
      final t = runner('en');
      final f = t.features['act_long'];
      expect(f?.kind, FeatureKind.activityLong);
      expect(f?.ref, 'run');
      expect(t.rowOf(_day(0))!['act_long'], isTrue);
      expect(t.rowOf(_day(2))!['act_long'], isFalse);
      expect(_words('en').featureName(f!), 'long runs');
    });

    test('"long run" in the words counts too, not when skipped', () {
      expect(DayTable.longIn('Long run today along the river'), {'run'});
      expect(DayTable.longIn('Lange duurloop gedaan'), {'run'});
      expect(DayTable.longIn('Skipped my long run, too tired'), isEmpty);
      expect(DayTable.longIn('Watched the marathon on tv'), isEmpty);
    });

    test('the knee link names the long runs', () {
      PatternWords named(String lang) => PatternWords(
        translate: _lang(lang),
        complaintName: (k) => k == 'pain|knee'
            ? (lang == 'en' ? 'Knee pain' : 'Kniepijn')
            : k.split('|').last,
      );
      final en = PatternReader.rules(
        runner('en'),
        named('en'),
        translate: _lang('en'),
      );
      final knee = en.where((l) => l.complaintId == 'cx:pain|knee').toList();
      expect(knee, hasLength(1));
      expect(knee.single.thingId, 'act_long');
      expect(
        knee.single.observation,
        'Your knee pain often came after long runs.',
      );
      expect(knee.single.dates, [_day(0), _day(3), _day(6), _day(9)]);
      final nl = PatternReader.rules(
        runner('nl'),
        named('nl'),
        translate: _lang('nl'),
      );
      expect(
        nl.firstWhere((l) => l.complaintId == 'cx:pain|knee').observation,
        'Je kniepijn kwam vaak na lange duurlopen.',
      );
    });
  });

  group('the model\'s things count as days', () {
    test('a thing only the model read becomes a feature', () {
      final t = _water(
        modelThings: [
          (at: _day(0), things: const [Thing('pad thai', ThingCategory.food)]),
          (at: _day(2), things: const [Thing('pad thai', ThingCategory.food)]),
        ],
      );
      expect(t.features['th:pad thai']?.kind, FeatureKind.thing);
      expect(t.rowOf(_day(0))!['th:pad thai'], isTrue);
      expect(t.rowOf(_day(1))!['th:pad thai'], isFalse);
      // Not logged: unknown.
      expect(t.rowOf(_day(8))!['th:pad thai'], isNull);
    });
  });

  test('the digest leaves out what the day said did not happen', () {
    final t = DayTable.build(
      from: _start,
      to: _day(2),
      entries: [
        _entry(0, ['pain|Headache'], 'no coffee today. had tea'),
        _entry(1, [], 'coffee and tea'),
        _entry(2, [], 'coffee and tea'),
      ],
    );
    final digest = PatternReader.digest(t, _words('en'));
    final first = digest.split('\n').first;
    expect(first, contains('headache'));
    expect(first, contains('tea'));
    expect(first, isNot(contains('coffee')));
  });

  group('each time the thing came counts once', () {
    // The control the trial caught: pizza on two days with a stomach
    // ache, the ache still there the day after the second, and pizza once
    // more with no ache. Three ache days, but pizza twice.
    DayTable pizza() => DayTable.build(
      from: _start,
      to: _day(20),
      entries: [
        _entry(0, ['digestive'], 'Stomach ache. Pizza.'),
        _entry(3, [], 'Long walk.'),
        _entry(7, ['digestive'], 'Pizza. stomach ache'),
        _entry(8, ['digestive'], 'stomach ache. busy'),
        _entry(14, [], 'Pizza.'),
        _entry(20, [], 'Gym.'),
      ],
    );

    test('one pizza is not the ache that day and the next', () {
      final t = pizza();
      final days = [_day(0), _day(7), _day(8)];
      for (final d in days) {
        expect(
          PatternReader.holds(t, 'cx:digestive', 'th:fast_food', d),
          isTrue,
        );
      }
      expect(PatternReader.separateTimes(t, 'th:fast_food', days), 2);
      final short = <String>[];
      final names = PatternReader.nameMap(t, _words('en'));
      String nameOf(String id) =>
          names.entries.firstWhere((e) => e.value == id).key;
      final found = PatternReader.ground(
        {
          'links': [
            {
              'complaint': nameOf('cx:digestive'),
              'thing': nameOf('th:fast_food'),
              'observation': 'Your stomach ache came on days with takeaway.',
              'dates': [_iso(0), _iso(7), _iso(8)],
            },
          ],
        },
        t,
        names,
        words: _words('en'),
        complaintLabel: (_) => 'Stomach ache',
        onShort: (c, th) => short.add('$th>$c'),
      );
      expect(found, isEmpty);
      expect(short, ['th:fast_food>cx:digestive']);
      expect(
        PatternReader.rules(t, _words('en'), translate: _lang('en')),
        isEmpty,
      );
    });

    test('a thing two days running, the complaint the day after each', () {
      final t = DayTable.build(
        from: _start,
        to: _day(12),
        entries: [
          _entry(0, [], 'Pizza.'),
          _entry(1, ['digestive'], 'Pizza again. stomach ache'),
          _entry(2, ['digestive'], 'stomach ache'),
          _entry(9, [], 'Pizza.'),
          _entry(10, ['digestive'], 'stomach ache'),
          _entry(12, [], 'fine'),
        ],
      );
      expect(
        PatternReader.separateTimes(t, 'th:fast_food', [
          _day(1),
          _day(2),
          _day(10),
        ]),
        3,
      );
    });
  });

  group('the model and the rules together', () {
    final w = PatternWords(
      translate: (k, {args}) => k,
      complaintName: (k) => {'sleep': 'Poor sleep'}[k] ?? k,
    );
    const sleep = Feature(
      'cx:sleep',
      FeatureKind.complaint,
      'sleep',
      exposure: true,
      outcome: true,
    );
    const headache = Feature(
      'cx:headache',
      FeatureKind.complaint,
      'headache',
      exposure: true,
      outcome: true,
    );
    const lateNight = Feature(
      'th:late_night',
      FeatureKind.thing,
      'late_night',
      exposure: true,
      outcome: false,
    );

    test('a complaint is not linked to another, nor sleep to short nights', () {
      expect(PatternReader.circular(headache, sleep, w), isTrue);
      expect(PatternReader.circular(sleep, lateNight, w), isTrue);
      expect(PatternReader.circular(headache, lateNight, w), isFalse);
    });

    SpottedLink link(
      String c,
      String th,
      List<int> days, {
      bool model = true,
    }) => SpottedLink(
      complaintId: c,
      thingId: th,
      observation: '',
      dates: [for (final d in days) _day(d)],
      byModel: model,
    );

    test('a rule link the model left out is added', () {
      final model = [
        link('cx:knee', 'th:walking', [1, 4, 8]),
      ];
      final rules = [
        link('cx:knee', 'act_long', [2, 9, 15], model: false),
        // The model named this one already.
        link('cx:knee', 'th:walking', [1, 4, 8], model: false),
        // Its days are the model link's: the same thing, called otherwise.
        link('cx:knee', 'th:hiking', [1, 4, 8], model: false),
      ];
      final out = PatternReader.withRules(model, rules);
      expect(out.map((l) => l.thingId), ['th:walking', 'act_long']);
      expect(out.last.byModel, isFalse);
    });

    test('a sharper rule link on the same days takes the model link\'s '
        'place', () {
      // The ache came on the three pizza days; the gym was on those days
      // too, and on four more without it. The model said gym; the rules
      // say pizza, which fits the days much better.
      final t = DayTable.build(
        from: _start,
        to: _day(20),
        entries: [
          for (final d in [0, 7, 14])
            _entry(d, ['digestive'], 'Stomach ache. Pizza. Gym.'),
          for (final d in [2, 4, 10, 12]) _entry(d, [], 'Gym.'),
          for (final d in [1, 5, 9, 16, 18, 20]) _entry(d, [], 'Quiet day.'),
        ],
      );
      expect(t.features.keys, containsAll(['th:gym', 'th:fast_food']));
      final model = [
        link('cx:digestive', 'th:gym', [0, 7, 14]),
      ];
      final rules = [
        link('cx:digestive', 'th:fast_food', [0, 7, 14], model: false),
      ];
      final out = PatternReader.withRules(model, rules, table: t);
      expect(out.map((l) => l.thingId), ['th:fast_food']);
      // Without the days to weigh them, the model's link stays.
      expect(PatternReader.withRules(model, rules).map((l) => l.thingId), [
        'th:gym',
      ]);
      // The other way round, the model's sharper link stays.
      final kept = PatternReader.withRules(
        [
          link('cx:digestive', 'th:fast_food', [0, 7, 14]),
        ],
        [
          link('cx:digestive', 'th:gym', [0, 7, 14], model: false),
        ],
        table: t,
      );
      expect(kept.map((l) => l.thingId), ['th:fast_food']);
      expect(kept.single.byModel, isTrue);
    });

    test('at most ${PatternReader.maxLinks} links in all', () {
      final model = [
        for (var i = 0; i < PatternReader.maxLinks; i++)
          link('cx:c$i', 'th:t$i', [i, i + 7, i + 14]),
      ];
      final out = PatternReader.withRules(model, [
        link('cx:other', 'th:x', [1, 2, 3], model: false),
      ]);
      expect(out, hasLength(PatternReader.maxLinks));
    });
  });
}
