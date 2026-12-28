import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/levels.dart';
import 'package:advice_log/services/patterns/day_table.dart';
import 'package:advice_log/services/patterns/fisher.dart';
import 'package:advice_log/services/patterns/pattern_engine.dart';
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

final DateTime _start = DateTime(2026, 9, 7); // a Monday

DayEntry _entry(int day, List<String> complaints, [String words = '']) => (
  at: Days.add(_start, day).add(const Duration(hours: 20)),
  complaints: complaints,
  words: words,
);

DayTable _table(
  int days,
  List<DayEntry> entries, {
  List<ExerciseSession> sessions = const [],
  List<CheckIn> checkIns = const [],
}) => DayTable.build(
  from: _start,
  to: Days.add(_start, days - 1),
  entries: entries,
  sessions: sessions,
  checkIns: checkIns,
);

ExerciseSession _session(int day, String activity, int minutes) =>
    ExerciseSession(
      id: 's$day$activity',
      at: Days.add(_start, day).add(const Duration(hours: 8)),
      activity: Activity.fromId(activity),
      minutes: minutes,
    );

/// Ilse's week, eight times over: a busy day, then a crash within two
/// days most of the time, and now and then a crash out of nowhere.
DayTable _ilse(int seed, {int weeks = 8}) {
  final r = Random(seed);
  final entries = <DayEntry>[];
  final crash = <int>{};
  final busy = <int>{};
  final days = weeks * 7;
  for (var d = 0; d < days; d++) {
    if (r.nextDouble() < 0.22) busy.add(d);
  }
  for (final b in busy) {
    if (r.nextDouble() < 0.85) crash.add(b + 1 + r.nextInt(2));
  }
  for (var d = 0; d < days; d++) {
    if (r.nextDouble() < 0.06) crash.add(d);
  }
  for (var d = 0; d < days; d++) {
    if (r.nextDouble() < 0.12 && !busy.contains(d)) continue; // not logged
    entries.add(
      _entry(d, [
        if (crash.contains(d)) 'fatigue|Crash',
      ], busy.contains(d) ? 'office day, then dinner with friends' : 'quiet'),
    );
  }
  return _table(days, entries);
}

/// A journal with nothing planted: random exposures and complaints that
/// have nothing to do with each other.
DayTable _noise(int seed, {int days = 60}) {
  final r = Random(seed);
  final entries = <DayEntry>[];
  final sessions = <ExerciseSession>[];
  final checkIns = <CheckIn>[];
  final rates = {
    'pain|Headache': 0.1 + r.nextDouble() * 0.3,
    'digestive|Stomach ache': 0.05 + r.nextDouble() * 0.2,
    'pain|Back pain': 0.05 + r.nextDouble() * 0.3,
    'fatigue|Fatigue': 0.1 + r.nextDouble() * 0.3,
    'sleep|Poor sleep': 0.05 + r.nextDouble() * 0.2,
  };
  const phrases = [
    'busy day at work',
    'had a coffee',
    'glass of wine',
    'stressful deadline',
    'it was so hot',
    'pizza for dinner',
    'on my laptop all day',
  ];
  for (var d = 0; d < days; d++) {
    if (r.nextDouble() < 0.15) continue;
    final words = [
      for (final p in phrases)
        if (r.nextDouble() < 0.2) p,
    ].join(', ');
    entries.add(
      _entry(d, [
        for (final e in rates.entries)
          if (r.nextDouble() < e.value) e.key,
      ], words),
    );
    if (r.nextDouble() < 0.25) sessions.add(_session(d, 'run', 30));
    if (r.nextDouble() < 0.15) sessions.add(_session(d, 'walk', 60));
    // Was a dose marked taken, which is no longer compared. Drawn still, so
    // these stay the same journals.
    r.nextDouble();
    checkIns.add(
      CheckIn(
        day: CheckIn.dayKey(Days.add(_start, d)),
        // Stored the way the five faces store them: 2, 4, 6, 8 or 10.
        mood: Levels.fromFiveStep(1 + r.nextInt(5)),
        energy: Levels.fromFiveStep(1 + r.nextInt(5)),
        timestamp: Days.add(_start, d).add(const Duration(hours: 21)),
      ),
    );
  }
  return _table(days, entries, sessions: sessions, checkIns: checkIns);
}

void main() {
  const engine = PatternEngine();

  group('Fisher', () {
    test('matches known values', () {
      // The tea-tasting table: 3 of 4 right, p = 0.243 one-sided.
      expect(Fisher.greater(3, 1, 1, 3), closeTo(0.2429, 0.001));
      expect(Fisher.less(1, 3, 3, 1), closeTo(0.2429, 0.001));
      expect(Fisher.greater(0, 4, 4, 0), closeTo(1, 1e-9));
    });
  });

  group('finds what is really there', () {
    test('a crash within two days of a busy day (Ilse)', () {
      var found = 0;
      for (var seed = 0; seed < 20; seed++) {
        final report = engine.find(_ilse(seed, weeks: 16));
        expect(report.enoughData, isTrue);
        final hit = report.patterns.where(
          (p) =>
              p.count.exposure.id == 'busy' &&
              p.count.outcome.id == 'cx:fatigue|Crash' &&
              p.direction == Direction.more,
        );
        if (hit.isNotEmpty) {
          found++;
          expect(hit.first.count.lag, isNot(Lag.sameDay));
        }
      }
      // Sixteen weeks is enough to see it nearly every time.
      expect(found, greaterThanOrEqualTo(18));
    });

    test('before it is sure, it shows an early sign, never a pattern', () {
      var early = 0, patterns = 0;
      for (var seed = 0; seed < 20; seed++) {
        final report = engine.find(_ilse(seed, weeks: 6));
        if (report.earlySigns.any((p) => p.count.exposure.id == 'busy')) {
          early++;
        }
        patterns += report.patterns
            .where((p) => p.count.exposure.id != 'busy')
            .length;
      }
      expect(early, greaterThanOrEqualTo(5));
      expect(patterns, 0);
    });

    test('a migraine around the start of a period (Chloe)', () {
      final r = Random(7);
      final entries = <DayEntry>[];
      const days = 200;
      final starts = [3, 31, 59, 86, 114, 142, 170];
      for (var d = 0; d < days; d++) {
        if (r.nextDouble() < 0.1) continue;
        final start = starts.contains(d);
        final near = starts.any((s) => d - s >= 0 && d - s <= 1);
        final migraine = near ? r.nextDouble() < 0.9 : r.nextDouble() < 0.06;
        entries.add(
          _entry(d, [
            if (migraine) 'headache|Migraine',
          ], start ? 'period started today' : 'ok day'),
        );
      }
      final report = engine.find(_table(days, entries));
      final hit = report.patterns.where(
        (p) => p.count.isCycle && p.count.outcome.id == 'cx:headache|Migraine',
      );
      expect(hit, isNotEmpty, reason: report.patterns.toString());
    });

    test('knee pain after runs but not after rides (Dev)', () {
      final r = Random(3);
      final entries = <DayEntry>[];
      final sessions = <ExerciseSession>[];
      const days = 56;
      final knee = <int>{};
      for (var d = 0; d < days; d++) {
        if (d % 7 == 1 || d % 7 == 4) {
          sessions.add(_session(d, 'run', 45));
          if (r.nextDouble() < 0.8) knee.add(d + 1);
        } else if (d % 7 == 6) {
          sessions.add(_session(d, 'cycle', 60));
        }
      }
      for (var d = 0; d < days; d++) {
        if (r.nextDouble() < 0.08) continue;
        final k = knee.contains(d) || r.nextDouble() < 0.05;
        entries.add(_entry(d, [if (k) 'pain|Knee pain']));
      }
      final report = engine.find(_table(days, entries, sessions: sessions));
      expect(
        report.patterns.any(
          (p) =>
              p.count.exposure.id == 'act:run' &&
              p.count.outcome.id == 'cx:pain|Knee pain' &&
              p.direction == Direction.more,
        ),
        isTrue,
        reason: report.patterns.toString(),
      );
      expect(
        report.patterns.any((p) => p.count.exposure.id == 'act:cycle'),
        isFalse,
      );
    });

    test('less often after something (a walk)', () {
      final r = Random(11);
      final entries = <DayEntry>[];
      final sessions = <ExerciseSession>[];
      const days = 63;
      final walks = {
        for (var d = 0; d < days; d++)
          if (d % 3 == 0) d,
      };
      for (final w in walks) {
        sessions.add(_session(w, 'walk', 40));
      }
      for (var d = 0; d < days; d++) {
        final afterWalk = walks.contains(d - 1);
        final headache = r.nextDouble() < (afterWalk ? 0.05 : 0.6);
        entries.add(_entry(d, [if (headache) 'pain|Headache']));
      }
      final report = engine.find(_table(days, entries, sessions: sessions));
      expect(
        report.patterns.any(
          (p) =>
              p.count.exposure.id == 'act:walk' &&
              p.count.outcome.id == 'cx:pain|Headache' &&
              p.direction == Direction.less,
        ),
        isTrue,
        reason: report.patterns.toString(),
      );
    });
  });

  group('claims nothing that is not there', () {
    test('no patterns in 300 journals of random noise', () {
      final false_ = <String>[];
      for (var seed = 0; seed < 300; seed++) {
        final report = engine.find(_noise(seed));
        for (final p in report.patterns) {
          false_.add('seed $seed: $p');
        }
      }
      expect(false_, isEmpty, reason: false_.join('\n'));
    });

    test('a medicine is never compared, wherever it was noted', () {
      final table = DayTable.build(
        from: _start,
        to: Days.add(_start, 59),
        entries: [
          for (var d = 0; d < 60; d++)
            _entry(d, [
              if (d % 4 == 0) 'medicine',
              if (d % 4 == 0) 'side-effects',
              if (d % 4 == 1) 'pain|Headache',
            ], d % 4 == 0 ? 'took ibuprofen' : 'quiet'),
        ],
        trackers: [
          for (final (id, name) in [
            ('t', 'Ibuprofen 400'),
            ('w', 'Stretching'),
          ])
            Tracker(id: id, name: name, kind: TrackerKind.yesNo, added: _start),
        ],
        trackerValues: [
          for (var d = 0; d < 60; d++)
            for (final id in ['t', 'w'])
              TrackerValue(
                trackerId: id,
                day: CheckIn.dayKey(Days.add(_start, d)),
                value: d % 4 == 0 ? 1 : 0,
              ),
        ],
        modelThings: [
          for (var d = 0; d < 60; d += 4)
            (
              at: Days.add(_start, d),
              things: const [
                Thing('ibuprofen', ThingCategory.other),
                Thing('pad thai', ThingCategory.food),
              ],
            ),
        ],
      );
      final all = [
        for (final f in table.features.values) '${f.id} ${f.ref}'.toLowerCase(),
      ];
      expect(
        all.where((f) => RegExp('ibuprofen|medic|side-eff').hasMatch(f)),
        isEmpty,
      );
      // The same days under another name are compared.
      expect(all.any((f) => f.contains('stretching')), isTrue);
      expect(all.any((f) => f.contains('pad thai')), isTrue);
    });

    test('says so when there are too few days', () {
      final short = engine.find(_ilse(1, weeks: 2));
      expect(short.enoughData, isFalse);
      expect(short.patterns, isEmpty);
      expect(short.spanDays, 14);

      // Five weeks, but entries on only one day in three.
      final entries = [
        for (var d = 0; d < 35; d++)
          if (d % 3 == 0) _entry(d, ['pain|Headache'], 'busy day'),
      ];
      final sparse = engine.find(_table(35, entries));
      expect(sparse.enoughData, isFalse);
    });

    test('a day without an entry is not a day without the complaint', () {
      final t = _table(5, [
        _entry(0, [], 'busy day'),
        // Day 1 not logged.
        _entry(2, ['pain|Headache']),
      ]);
      final row1 = t.rows[1];
      expect(row1.logged, isFalse);
      expect(row1['cx:pain|Headache'], isNull);
      expect(t.rows[0]['cx:pain|Headache'], isFalse);
      // Busy day 0: the next day is unknown, so it isn't counted.
      final c = engine.count(
        t,
        t.features['busy']!,
        t.features['cx:pain|Headache']!,
        Lag.nextDay,
      );
      expect(c, isNull);
    });

    test('a complaint that carries on does not "follow" anything', () {
      // Headache every day from day 0; a busy day on day 2.
      final entries = [
        for (var d = 0; d < 6; d++)
          _entry(d, ['pain|Headache'], d == 2 ? 'busy day' : ''),
      ];
      final t = _table(6, entries);
      final c = engine.count(
        t,
        t.features['busy']!,
        t.features['cx:pain|Headache']!,
        Lag.nextDay,
      );
      // Day 2 already had the headache: left out.
      expect(c, isNull);
    });
  });

  group('hunches', () {
    test('counts the user\'s own hunch from the second time', () {
      final entries = [
        _entry(0, [], 'busy day'),
        _entry(1, ['fatigue|Crash']),
        _entry(2, []),
        _entry(3, [], 'drukke dag'),
        _entry(4, ['fatigue|Crash']),
        _entry(5, []),
      ];
      final report = engine.find(
        _table(6, entries),
        hunches: [const Hunch('busy', 'cx:fatigue|Crash', Lag.within2)],
      );
      expect(report.hunches, hasLength(1));
      final h = report.hunches.single;
      expect(h.level, FindingLevel.earlySign);
      expect(h.count.a, 2);
      expect(h.count.exposed, 2);
      final words = PatternWords(
        translate: _lang('en'),
        complaintName: (k) => k.split('|').last,
      );
      expect(
        words.hunchProgress(h),
        'Crash after busy days: 2 of 2 so far. 2 more needed before it '
        'counts.',
      );
    });

    test('round-trips through json', () {
      const h = Hunch('busy', 'cx:fatigue|Crash', Lag.within2);
      expect(Hunch.fromJson(h.toJson()), h);
    });
  });

  group('wording', () {
    test('a finding reads as counts and days', () {
      final report = engine.find(_ilse(2, weeks: 16));
      final p = report.patterns.firstWhere(
        (p) => p.count.exposure.id == 'busy',
      );
      final en = PatternWords(
        translate: _lang('en'),
        complaintName: (k) => k.split('|').last,
      ).sentence(p);
      expect(en, startsWith('After '));
      expect(en, contains('busy days, you logged crash'));
      expect(en, contains('After other days: '));
      final nl = PatternWords(
        translate: _lang('nl'),
        complaintName: (k) => k.split('|').last,
      ).sentence(p);
      expect(nl, contains('drukke dagen, noteerde je'));
    });

    test('templates never claim a cause', () {
      final banned = RegExp(
        r'\b(because|causes?|caused|triggers?|triggered|due to|linked|'
        r'likely|probably|suggests?|should|veroorzaakt|oorzaak|komt door|'
        r'doordat|waarschijnlijk|wijst op|moet)\b',
        caseSensitive: false,
      );
      for (final code in ['en', 'nl']) {
        final data =
            jsonDecode(
                  File('assets/translations/$code.json').readAsStringSync(),
                )
                as Map;
        void walk(Object? node, String path) {
          if (node is Map) {
            node.forEach((k, v) => walk(v, '$path.$k'));
          } else if (node is String && !path.endsWith('.note')) {
            expect(banned.hasMatch(node), isFalse, reason: '$code$path');
          }
        }

        walk(data['finder'], '.finder');
      }
    });
  });
}
