import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/patterns/day_table.dart';
import 'package:advice_log/services/patterns/pattern_engine.dart';
import 'package:advice_log/services/patterns/pattern_finder.dart';
import 'package:advice_log/services/patterns/pattern_reader.dart';
import 'package:advice_log/services/patterns/pattern_words.dart';
import 'package:advice_log/services/patterns/spotted_patterns.dart';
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

/// Complaint names as the journal gives them.
const _names = {
  'en': {
    'headache': 'Headache',
    'side-effects': 'Side effects',
    'body:calf+leg': 'Calf pain',
    'dizziness': 'Dizziness',
  },
  'nl': {
    'headache': 'Hoofdpijn',
    'side-effects': 'Bijwerkingen',
    'body:calf+leg': 'Kuitpijn',
    'dizziness': 'Duizeligheid',
  },
};

PatternWords _words(String lang) => PatternWords(
  translate: _lang(lang),
  complaintName: (k) => _names[lang]![k] ?? k,
);

/// Every day from 0 to [last] logged: [days] maps a day to its complaints
/// and words, the rest "fine".
DayTable _table(
  int last,
  Map<int, (List<String>, String)> days, {
  List<ExerciseSession> sessions = const [],
}) => DayTable.build(
  from: _start,
  to: _day(last),
  entries: [
    for (var d = 0; d <= last; d++)
      (
        at: _day(d).add(const Duration(hours: 20)),
        complaints: days[d]?.$1 ?? const <String>[],
        words: days[d]?.$2 ?? 'fine',
      ),
  ],
  sessions: sessions,
);

List<SpottedLink> _rules(DayTable t, [String lang = 'en']) =>
    PatternReader.rules(t, _words(lang), translate: _lang(lang));

final _tally = RegExp(r'\d|\b(times|twice|keer)\b', caseSensitive: false);

void main() {
  group('two things on the same days are one line', () {
    // A deadline always at the laptop: screens and the deadline rest on
    // the very same days.
    DayTable confounded() => _table(9, {
      0: (['headache'], 'deadline day, on the laptop all day'),
      3: (['headache'], 'exam prep, on the laptop all day'),
      6: (['headache'], 'deadline again, laptop all day'),
    });

    test('named together, in one link', () {
      final links = _rules(confounded());
      final head = links.where((l) => l.complaintId == 'cx:headache').toList();
      expect(head, hasLength(1));
      expect(
        head.single.observation,
        'Your headaches often came on or just after days you mentioned '
        'screens and a deadline or exam.',
      );
      expect(head.single.dates, [_day(0), _day(3), _day(6)]);
    });

    test('in Dutch too', () {
      final head = _rules(confounded(), 'nl').single;
      expect(
        head.observation,
        'Je hoofdpijn kwam vaak op of vlak na dagen dat je schermen en een '
        'deadline of tentamen noemde.',
      );
    });

    test('a link with days of its own stays its own line', () {
      // Every day of the second is a day of the first: one line.
      expect(
        PatternReader.covered(
          [_day(0), _day(3), _day(6)],
          by: [_day(0), _day(3), _day(6), _day(9)],
        ),
        1,
      );
      // Half its days are its own: two lines.
      expect(
        PatternReader.covered(
          [_day(0), _day(3), _day(6), _day(9)],
          by: [_day(0), _day(3)],
        ),
        0.5,
      );
    });

    test('once inside a stronger line, it stays there while its days '
        'stay the same', () {
      // Little water on every headache day, the laptop on most of them:
      // one line, whatever the water days do next.
      final days = <int, (List<String>, String)>{
        0: (['headache'], 'barely drank any water, laptop all day'),
        3: (['headache'], 'barely drank any water, laptop all day'),
        6: (['headache'], 'barely drank any water, laptop all day'),
        9: (['headache'], 'barely drank any water'),
      };
      for (final last in [9, 12, 15]) {
        if (last > 9) {
          days[last] = (['headache'], 'barely drank any water');
        }
        final head = _rules(_table(last, days));
        expect(head.map((l) => l.thingId), [
          'th:little_water',
        ], reason: '$last');
        expect(head.single.observation, contains('screens'));
      }
    });
  });

  group('few links, the strongest first', () {
    test('at most two links per complaint', () {
      final t = _table(35, {
        0: (['headache'], 'barely drank any water'),
        2: (['headache'], 'barely drank any water'),
        4: (['headache'], 'barely drank any water'),
        8: (['headache'], 'on the laptop all day'),
        10: (['headache'], 'on the laptop all day'),
        12: (['headache'], 'on the laptop all day'),
        16: (['headache'], 'a few beers at the pub'),
        18: (['headache'], 'a few beers at the pub'),
        20: (['headache'], 'a few beers at the pub'),
        24: (['headache'], 'slept badly'),
        26: (['headache'], 'slept badly'),
        28: (['headache'], 'slept badly'),
      });
      final head = _rules(t).where((l) => l.complaintId == 'cx:headache');
      expect(head, hasLength(PatternReader.maxRuleLinksPerComplaint));
    });

    test('a thing the complaint came as often without is no link', () {
      // Little water: a headache every time. The laptop: more days with a
      // headache, but as many without one.
      final t = _table(19, {
        0: (['headache'], 'barely drank any water'),
        5: (['headache'], 'barely drank any water'),
        10: (['headache'], 'barely drank any water'),
        2: ([], 'on the laptop all day'),
        3: (['headache'], 'on the laptop all day'),
        7: ([], 'on the laptop all day'),
        8: (['headache'], 'on the laptop all day'),
        12: ([], 'on the laptop all day'),
        13: (['headache'], 'on the laptop all day'),
        15: ([], 'on the laptop all day'),
        16: (['headache'], 'on the laptop all day'),
        17: ([], 'on the laptop all day'),
        18: ([], 'on the laptop all day'),
      });
      final head = _rules(
        t,
      ).where((l) => l.complaintId == 'cx:headache').toList();
      expect(head.map((l) => l.thingId), ['th:little_water']);
    });

    test('two days that happened to share an entry are no link', () {
      // The control persona from the trial: beer and a headache in the
      // same entry twice, but headaches just as often on other days.
      final t = _table(24, {
        3: (['headache'], 'a few beers at the pub'),
        6: ([], 'a few beers at the pub'),
        9: (['headache'], 'nothing much'),
        11: (['headache'], 'a few beers at the pub'),
        14: (['headache'], 'nothing much'),
        16: ([], 'a few beers at the pub'),
        18: (['headache'], 'nothing much'),
        21: (['headache'], 'nothing much'),
        23: ([], 'a few beers at the pub'),
      });
      final head = _rules(t).where((l) => l.complaintId == 'cx:headache');
      expect(head.map((l) => l.thingId), isNot(contains('th:alcohol')));
    });

    test('the evidence: with the thing against the other days', () {
      final t = _table(8, {
        0: (['headache'], 'barely drank any water'),
        3: (['headache'], 'barely drank any water'),
        6: (['headache'], 'barely drank any water'),
      });
      final e = PatternReader.evidence(t, 'cx:headache', 'th:little_water');
      // Days 0, 1, 3, 4, 6, 7: the thing that day or the day before.
      expect(e, (withDays: 6, withHits: 3, otherDays: 3, otherHits: 0));
      expect(PatternReader.strengthOf(e), closeTo(3.5 / 7 - 0.5 / 4, 1e-9));
    });
  });

  group('what people do, and where it hurts', () {
    // Three days with the complaint and the thing, three days of the thing
    // alone would be weaker; here the thing comes with it every time.
    List<SpottedLink> three(String complaint, String words) => _rules(
      _table(14, {
        1: ([complaint], words),
        5: ([complaint], words),
        9: ([complaint], words),
      }),
    );

    for (final (complaint, words, thing) in [
      ('body:back', 'mowed and weeded all morning', 'th:gardening'),
      ('skin', 'itchy. 40 lengths at the pool', 'th:swimming'),
      ('neck', 'three hours in the car to my mum', 'th:driving'),
      ('body:calf+leg', 'long bike ride, cramp after', 'th:cycling'),
      ('digestive', 'pizza and a few beers', 'th:alcohol'),
    ]) {
      test('$thing and $complaint', () {
        expect(three(complaint, words).map((l) => l.thingId), contains(thing));
      });
    }

    test('in Dutch too', () {
      final t = _table(14, {
        1: (['neck'], 'stijve nek, lange rit naar oma'),
        5: (['neck'], 'lange rit naar Groningen'),
        9: (['neck'], 'uur gereden, nek zeer'),
      });
      expect(_rules(t, 'nl').map((l) => l.thingId), contains('th:driving'));
    });
  });

  group('long runs', () {
    ExerciseSession run(int d, int minutes) => ExerciseSession(
      id: 'r$d',
      at: _day(d).add(const Duration(hours: 8)),
      activity: Activity.run,
      minutes: minutes,
    );

    test('an hour and a half is long for anyone, sooner for short runners', () {
      List<ExerciseSession> runs(List<int> m) => [
        for (final (i, x) in m.indexed) run(i, x),
      ];
      // Mostly long runs: the line stays at 90 minutes.
      expect(
        DayTable.longMinutes(runs([115, 121, 43, 109, 135, 130, 117])),
        DayTable.longForAnyone,
      );
      // Short runs: half as long again as the usual one, never under an
      // hour.
      expect(DayTable.longMinutes(runs([30, 30, 35, 40, 25, 30])), 60);
      expect(DayTable.longMinutes(runs([50, 55, 60, 45, 50, 52])), 78);
      // Too few timed runs, or runs without minutes: 90.
      expect(DayTable.longMinutes(runs([30, 30, 30])), 90);
      expect(DayTable.longMinutes(runs([0, 0, 0, 0, 0, 0, 30])), 90);
    });

    // The runner of the trial: calf pain after the long runs (about two
    // hours, only in the phone), a few short runs in between, written up
    // one entry at a time.
    const minutes = {
      4: 115,
      7: 121,
      9: 43,
      12: 109,
      13: 135,
      17: 130,
      18: 117,
      19: 123,
      21: 107,
      22: 137,
      23: 31,
    };
    const calf = {4, 7, 12, 13, 17, 18, 19, 21};

    DayTable upTo(int last) => _table(
      last,
      {
        for (var d = 0; d <= last; d++)
          d: (
            calf.contains(d) ? ['body:calf+leg'] : <String>[],
            minutes.containsKey(d) ? 'rondje gelopen' : 'thuisgewerkt',
          ),
      },
      sessions: [
        for (final e in minutes.entries)
          if (e.key <= last) run(e.key, e.value),
      ],
    );

    test('every long run counts, whatever else was run', () {
      final t = upTo(23);
      for (final e in minutes.entries) {
        expect(
          t.rowOf(_day(e.key))!['act_long'],
          e.value >= 90,
          reason: 'day ${e.key}: ${e.value} minutes',
        );
      }
    });

    test('the link stays with the long runs, one entry after another', () {
      final seen = <String>[];
      List<DateTime>? last;
      // From the third day of calf pain after a run.
      for (var day = 12; day <= 23; day++) {
        final link = _rules(
          upTo(day),
          'nl',
        ).where((l) => l.complaintId == 'cx:body:calf+leg').single;
        seen.add(link.thingId);
        // Days only come, never go.
        if (last != null) expect(link.dates, containsAll(last));
        last = link.dates;
      }
      expect(seen.toSet(), {'act_long'});
      expect(last, [for (final d in calf) _day(d)]);
      expect(
        _rules(upTo(23), 'nl').single.observation,
        'Je kuitpijn kwam vaak na lange duurlopen.',
      );
    });
  });

  group('warm words, addressed to you, without numbers', () {
    test('a name as more than one where it comes and goes', () {
      for (final (name, text, plural) in [
        ('headache', 'headaches', true),
        ('stomach ache', 'stomach aches', true),
        ('migraine', 'migraines', true),
        ('knee pain', 'knee pain', false),
        ('dizziness', 'dizziness', false),
        ('stress', 'stress', false),
        ('side effects', 'side effects', true),
        ('hoofdpijn', 'hoofdpijn', false),
        ('bijwerkingen', 'bijwerkingen', true),
        ('buikklachten', 'buikklachten', true),
      ]) {
        expect(PatternWords.pluralName(name), (
          text: text,
          plural: plural,
        ), reason: name);
      }
    });

    test('the sentences, in English and in Dutch', () {
      final water = _table(8, {
        0: (['headache'], 'barely drank any water'),
        3: (['headache'], 'barely drank any water'),
        6: (['headache'], 'barely drank any water'),
      });
      expect(
        _rules(water).single.observation,
        'Your headaches often came on or just after days you drank little '
        'water.',
      );
      expect(
        _rules(water, 'nl').single.observation,
        'Je hoofdpijn kwam vaak op of vlak na dagen dat je weinig dronk.',
      );
      final night = _table(8, {
        0: (['headache'], 'slept badly'),
        3: (['headache'], 'slept badly'),
        6: (['headache'], 'slept badly'),
      });
      expect(
        _rules(night).single.observation,
        'Your headaches often came after a short night.',
      );
      expect(
        _rules(night, 'nl').single.observation,
        'Je hoofdpijn kwam vaak na een korte nacht.',
      );
      final meal = _table(8, {
        0: (['dizziness'], 'skipped lunch'),
        3: (['dizziness'], 'skipped lunch'),
        6: (['dizziness'], 'skipped lunch'),
      });
      expect(
        _rules(meal).single.observation,
        'Your dizziness often came on or just after days you skipped a meal.',
      );
      expect(
        _rules(meal, 'nl').single.observation,
        'Je duizeligheid kwam vaak op of vlak na dagen dat je een maaltijd '
        'oversloeg.',
      );
      for (final l in [..._rules(water), ..._rules(night, 'nl')]) {
        expect(l.observation, isNot(matches(_tally)));
        expect(l.observation, isNot(matches(PatternReader.forbidden)));
      }
    });

    test('a plural name takes a plural verb in Dutch', () {
      final w = _words('nl');
      const f = Feature(
        'cx:side-effects',
        FeatureKind.complaint,
        'side-effects',
        exposure: true,
        outcome: true,
      );
      expect(w.subject(f), (text: 'je bijwerkingen', plural: true));
      expect(
        _lang('nl')(
          'spotted.rule_plural',
          args: {'complaint': 'Je bijwerkingen', 'days': 'drukke dagen'},
        ),
        'Je bijwerkingen kwamen vaak op of vlak na drukke dagen.',
      );
      expect(
        _words('en').subject(
          const Feature(
            'mood_low',
            FeatureKind.moodLow,
            '',
            exposure: true,
            outcome: true,
          ),
        ),
        (text: 'your low moods', plural: true),
      );
      // A mood complaint named only "Mood": what came was a low one.
      expect(
        PatternWords(
          translate: _lang('en'),
          complaintName: (_) => 'Mood',
        ).subject(
          const Feature(
            'cx:mood',
            FeatureKind.complaint,
            'mood',
            exposure: true,
            outcome: true,
          ),
        ),
        (text: 'your low moods', plural: true),
      );
    });

    test("the model's headline never tallies", () {
      expect(
        PatternReader.fits('Your headaches came 3 times after coffee.', 'x'),
        isFalse,
      );
      expect(
        PatternReader.fits('Je hoofdpijn kwam twee keer na koffie.', 'x'),
        isFalse,
      );
      expect(
        PatternReader.fits('Your headaches often came after coffee.', 'x'),
        isTrue,
      );
    });
  });

  test('the doctor report keeps its counts, in plain words', () {
    final t = _table(9, {
      0: (['headache'], 'barely drank any water'),
      4: (['headache'], 'barely drank any water'),
      8: (['headache'], 'barely drank any water'),
    });
    final link = _rules(t).single;
    for (final (lang, want) in [
      ('en', RegExp(r'^Counted: headache (on|the day after) \d+ of the \d+ ')),
      ('nl', RegExp(r'^Geteld: hoofdpijn (op|de dag na) \d+ van de \d+ ')),
    ]) {
      final s = Spotted(
        links: [link],
        entries: 10,
        run: PatternRun(
          table: t,
          report: const PatternEngine().find(t),
          words: _words(lang),
        ),
      );
      final counted = SpottedLinks.counted(s, link, _lang(lang));
      expect(counted, isNotNull, reason: lang);
      expect(counted!, matches(want));
    }
  });

  test('little water, as people write it', () {
    for (final text in [
      'Only had like one glass of water all day',
      'water intake was terrible today lol',
      "didn't drink much at all today",
      'Vandaag bijna niets gedronken',
    ]) {
      expect(
        BuiltInThings.inText(text).map((t) => t.key),
        contains('little_water'),
        reason: text,
      );
    }
    expect(
      BuiltInThings.inText(
        "didn't drink much alcohol this week",
      ).map((t) => t.key),
      isNot(contains('little_water')),
    );
  });
}
