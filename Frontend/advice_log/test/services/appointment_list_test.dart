import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/appointment_prep.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_names.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/insights_calculator.dart';
import 'package:advice_log/services/readings.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';

String Function(String, {Map<String, String>? args}) _strings(String lang) {
  final data = jsonDecode(
    File('assets/translations/$lang.json').readAsStringSync(),
  );
  return (key, {args}) {
    Object? node = data;
    for (final part in key.split('.')) {
      if (node is! Map || !node.containsKey(part)) return key;
      node = node[part];
    }
    var text = node is Map ? node['other'] as String : node as String;
    args?.forEach((k, v) => text = text.replaceAll('{$k}', v));
    return text;
  };
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('en');
    await initializeDateFormatting('nl');
  });
  tearDown(ComplaintNames.forget);
  final now = DateTime(2026, 12, 4, 12);
  final m = ComplaintTimeline.messageBreak;

  Chat e(
    String id,
    DateTime at,
    String domain,
    String tag, {
    List<(String, String)> others = const [],
    int? sev,
  }) => Chat(
    id: id,
    title: tag,
    createdAt: at,
    domainId: domain,
    tag: tag,
    severity: sev,
    otherDomainIds: [for (final o in others) o.$1],
    otherTags: [for (final o in others) o.$2],
  );

  List<PrepPoint> suggest(
    List<Chat> chats,
    Map<String, String> words, {
    String lang = 'en',
    Set<String> alarms = const {},
    List<Reading> readings = const [],
    List<PrepExchange> Function(Chat)? repliesOf,
  }) => withClock(
    Clock.fixed(now),
    () => AppointmentPreps.suggest(
      chats: chats,
      since: DateTime(2026, 11, 5),
      textOf: (c) => words[c.id] ?? '',
      alarmOf: (c) =>
          alarms.contains(c.id) ? (kind: 'crisis', words: words[c.id]!) : null,
      translate: _strings(lang),
      locale: lang,
      readings: readings,
      repliesOf: repliesOf,
    ),
  );

  group('most important first, the rest folded away', () {
    // A knee that came back, a cough once, a question, and a dark remark.
    final chats = [
      e('k1', DateTime(2026, 11, 8, 9), 'pain', 'Knee pain', sev: 2),
      e('c1', DateTime(2026, 11, 10, 9), 'respiratory', 'Cough'),
      e('k2', DateTime(2026, 11, 20, 9), 'pain', 'Knee pain', sev: 3),
      e('q1', DateTime(2026, 11, 22, 9), 'skin', 'Rash'),
      e('x1', DateTime(2026, 11, 28, 22), 'mental', 'Low mood'),
    ];
    final words = {
      'k1': 'knee hurts after football',
      'c1': 'a bit of a cough',
      'k2': 'knee sore again after the stairs',
      'q1': 'rash on my arm. Should I get this looked at?',
      'x1': "Bad day. I don't want to live anymore.",
    };

    test('alarm, own question, came back, then the rest', () {
      final points = suggest(chats, words, alarms: {'x1'});
      expect(points.map((p) => p.kind).take(3), [
        PrepKind.alarm,
        PrepKind.question,
        PrepKind.complaint,
      ]);
      // "this" points back: the sentence it points to comes along.
      expect(points[1].text, 'Rash on my arm. Should I get this looked at?');
      expect(points[2].text, startsWith('Knee pain: on 2 days (2 entries)'));
      expect(points[2].top, isTrue);
      final cough = points.firstWhere((p) => p.text.startsWith('Cough'));
      expect(cough.top, isFalse);
      expect(points.indexOf(cough), greaterThan(2));
      // Only the sentence that raised the alarm, and where to get help.
      expect(points.first.text, contains("I don't want to live anymore"));
      expect(points.first.text, isNot(contains('Bad day')));
      expect(points.first.text, contains('A crisis line in your country'));
    });

    test('Dutch: the same order, help line in Dutch', () {
      final nl = {
        'k1': 'knie doet pijn na voetbal',
        'c1': 'beetje hoesten',
        'k2': 'knie weer pijn na de trap',
        'q1': 'uitslag op mijn arm. Moet ik dit laten bekijken?',
        'x1': 'Slechte dag. Ik wil er niet meer zijn.',
      };
      final dutch = [
        e('k1', DateTime(2026, 11, 8, 9), 'pain', 'Kniepijn'),
        e('c1', DateTime(2026, 11, 10, 9), 'respiratory', 'Hoest'),
        e('k2', DateTime(2026, 11, 20, 9), 'pain', 'Kniepijn'),
        e('q1', DateTime(2026, 11, 22, 9), 'skin', 'Uitslag'),
        e('x1', DateTime(2026, 11, 28, 22), 'mental', 'Somber'),
      ];
      final points = suggest(dutch, nl, lang: 'nl', alarms: {'x1'});
      expect(points.first.kind, PrepKind.alarm);
      expect(points.first.text, contains('Een crisislijn in je land'));
      expect(
        points[1].text,
        'Uitslag op mijn arm. Moet ik dit laten bekijken?',
      );
      expect(points[2].text, startsWith('Kniepijn: '));
      expect(points[2].text, contains('8 nov'));
    });

    test('3 to 5 shown before "Show all"', () {
      PrepPoint p(String id, {bool top = false, PrepKind? kind}) => PrepPoint(
        id: id,
        text: id,
        kind: kind ?? PrepKind.complaint,
        top: top,
      );
      final few = [p('a', top: true), p('b'), p('c'), p('d'), p('e'), p('f')];
      expect(AppointmentPreps.shownCount(few), 3);
      final many = [for (var i = 0; i < 8; i++) p('$i', top: true)];
      expect(AppointmentPreps.shownCount(many), 5);
      expect(AppointmentPreps.shown(many).length, 5);
      expect(AppointmentPreps.shownCount([p('a'), p('b')]), 2);
      // The user's own points count as important.
      final own = [
        for (var i = 0; i < 4; i++) p('$i', kind: PrepKind.own),
        p('x'),
        p('y'),
      ];
      expect(AppointmentPreps.shownCount(own), 4);
      // Kept when saved.
      expect(PrepPoint.fromJson(p('t', top: true).toJson())!.top, isTrue);
    });
  });

  group('only the user\'s own points', () {
    test('no app questions, no one else\'s complaint or remarks', () {
      final chats = [
        e('a', DateTime(2026, 11, 20, 9), 'general', 'App question'),
        e('b', DateTime(2026, 11, 21, 9), 'general', 'Vraag over de app'),
        e('c', DateTime(2026, 11, 22, 9), 'respiratory', 'About a child'),
        e('h', DateTime(2026, 11, 23, 9), 'headache', 'Headache'),
      ];
      final words = {
        'a': 'Is this private? Can anyone else see my notes?',
        'b': 'Met welk algoritme wordt het versleuteld?',
        'c': 'My little one has a fever. Should she see a doctor?',
        'h':
            'My mum asked what I was typing. Headache since lunch. '
            'Can I see that somewhere in the app? '
            'My wife thinks I should rest?',
      };
      final points = suggest(chats, words);
      final text = points.map((p) => p.text).join('\n');
      expect(text, isNot(contains('private')));
      expect(text, isNot(contains('algoritme')));
      expect(text, isNot(contains('fever')));
      expect(text, isNot(contains('mum')));
      expect(text, isNot(contains('in the app')));
      expect(text, isNot(contains('wife')));
      expect(points.where((p) => p.kind == PrepKind.question), isEmpty);
      expect(text, contains('"Headache since lunch."'));
    });

    test('app questions are not counted as entries anywhere', () {
      final q = e('a', now, 'general', 'App question');
      final h = e('h', now, 'headache', 'Headache');
      expect(ComplaintCounts.isAppQuestion(q), isTrue);
      expect(ComplaintCounts.isJournalEntry(q), isFalse);
      expect(ComplaintCounts.isJournalEntry(h), isTrue);
      final data = InsightsCalculator.calculate(
        chats: [q, h],
        checkIns: const [],
        periodDays: 7,
        now: now,
      );
      expect(data.totalEntries, 1);
    });
  });

  group('questions', () {
    test('one per question; a short follow-up stays with it (NL)', () {
      expect(
        AppointmentPreps.questionsIn(
          'Mijn knie doet pijn na het fietsen. Mag ik daar iets voor nemen? '
          'Paracetamol of zo?',
        ),
        [
          'Mijn knie doet pijn na het fietsen. Mag ik daar iets voor nemen? '
              'Paracetamol of zo?',
        ],
      );
    });

    test('the complaint before the question is not part of it (EN)', () {
      expect(
        AppointmentPreps.questionsIn(
          'Headache again, could the coffee be making it worse?',
        ),
        ['Could the coffee be making it worse?'],
      );
      // Two messages are two questions, never glued together.
      expect(
        AppointmentPreps.questionsIn(
          'Is it normal to ache after a run?${m}Should I use ice or heat?',
        ),
        ['Is it normal to ache after a run?', 'Should I use ice or heat?'],
      );
    });

    test('a question the app answered drops off, unless still asked', () {
      final chats = [
        e('h', DateTime(2026, 11, 23, 9), 'headache', 'Headache'),
        e('k', DateTime(2026, 11, 24, 9), 'pain', 'Knee pain'),
      ];
      final words = {
        'h': 'Headache. What is a normal amount of water per day?',
        'k': 'Knee sore. Can I take ibuprofen with my blood pressure pills?',
      };
      List<PrepExchange> replies(Chat c) => [
        if (c.id == 'h')
          (
            said: words['h']!,
            reply:
                'Most adults need about 1.5 to 2 litres a day. More when '
                'it is hot.',
          ),
        if (c.id == 'k')
          (said: words['k']!, reply: 'Ibuprofen can raise blood pressure.'),
      ];
      final questions = suggest(
        chats,
        words,
        repliesOf: replies,
      ).where((p) => p.kind == PrepKind.question).map((p) => p.text);
      // Answered: off the list. A medicine with another medicine is for
      // the doctor, whatever the app said.
      expect(questions, ['Can I take ibuprofen with my blood pressure pills?']);
      expect(
        AppointmentPreps.answered(
          'Hoeveel water per dag is normaal?',
          'Vraag het je huisarts, dat kan ik niet zeggen.',
        ),
        isFalse,
      );
      expect(
        AppointmentPreps.answered(
          'Hoeveel water per dag is normaal?',
          'Vergeleken met je vorige notities: nieuw. Meestal 1,5 tot 2 liter.',
        ),
        isTrue,
      );
      // Kept "for my GP".
      final kept = suggest(chats, {
        ...words,
        'h': '${words['h']!} Question for my GP.',
      }, repliesOf: replies).where((p) => p.kind == PrepKind.question);
      expect(kept.length, 2);
    });
  });

  group('one point per complaint, in its own words', () {
    test('the quote is only about that complaint', () {
      const knee = Topic(HealthDomain.pain, 'Knee pain');
      const head = Topic(HealthDomain.headache, 'Headache');
      const dizzy = Topic(HealthDomain.headache, 'Dizziness');
      expect(
        AppointmentPreps.quoteFor(
          "My knees are sore and I've a wee bit of a headache as well, and "
          'ma tablets make me dizzy',
          head,
          [knee, head, dizzy],
        ),
        "I've a wee bit of a headache as well.",
      );
      expect(
        AppointmentPreps.quoteFor(
          'Mijn knie doet pijn. Ook hoofdpijn sinds vanochtend.',
          const Topic(HealthDomain.pain, 'Kniepijn'),
          const [
            Topic(HealthDomain.pain, 'Kniepijn'),
            Topic(HealthDomain.headache, 'Hoofdpijn'),
          ],
        ),
        'Mijn knie doet pijn.',
      );
    });

    test('a question is never the quote', () {
      const knee = Topic(HealthDomain.pain, 'Knee pain');
      const cold = Topic(HealthDomain.respiratory, 'Cold / flu');
      // Only a question names the cold: no quote.
      expect(
        AppointmentPreps.quoteFor(
          'Do you think the cold is making the knees worse?',
          cold,
          const [knee, cold],
        ),
        isNull,
      );
      // An earlier statement about the knees is used instead.
      expect(
        AppointmentPreps.quoteFor(
          'My knees are stiff this morning.${ComplaintTimeline.messageBreak}'
          'Do you think the cold is making the knees worse?',
          knee,
          const [knee, cold],
        ),
        'My knees are stiff this morning.',
      );
      expect(
        AppointmentPreps.quoteFor(
          'Mijn knie is dik. Komt dat door de kou?',
          const Topic(HealthDomain.pain, 'Kniepijn'),
          const [Topic(HealthDomain.pain, 'Kniepijn')],
        ),
        'Mijn knie is dik.',
      );
    });

    test('blood pressure is a reading, not also a complaint', () {
      final chats = [
        e('b', DateTime(2026, 11, 30, 8), 'heart', 'Blood pressure'),
      ];
      final words = {'b': 'blood pressure 148/92 this morning'};
      final points = suggest(
        chats,
        words,
        readings: Readings.fromEntries(chats, textOf: (c) => words[c.id]!),
      );
      expect(points.map((p) => p.kind), [PrepKind.reading]);
    });
  });

  group('the list starts where the journal does', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('prep_since');
      await Database.initForTesting(dir.path);
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    test('30 days back, never before the first entry', () {
      withClock(Clock.fixed(now), () {
        expect(AppointmentPreps.defaultSince(), DateTime(2026, 11, 5));
        expect(
          AppointmentPreps.defaultSince(firstEntry: DateTime(2026, 11, 29, 20)),
          DateTime(2026, 11, 29),
        );
        expect(
          AppointmentPreps.defaultSince(firstEntry: DateTime(2026, 9, 1)),
          DateTime(2026, 11, 5),
        );
      });
    });
  });

  test('days and entries per complaint, as every screen counts them', () {
    final chats = [
      e('1', DateTime(2026, 11, 20, 8), 'pain', 'Knee pain'),
      e('2', DateTime(2026, 11, 20, 20), 'pain', 'Knee pain'),
      e('3', DateTime(2026, 11, 25, 9), 'injury', 'Knee injury'),
      e('4', DateTime(2026, 11, 26, 9), 'general', 'App question'),
    ];
    final spans = ComplaintCounts.spans(
      chats.where(ComplaintCounts.isJournalEntry),
      label: (t) => t.tag,
    );
    final knee = spans['body:knee']!;
    expect(knee.days, 2);
    expect(knee.entries, 3);
    expect(knee.first, DateTime(2026, 11, 20));
    expect(knee.last, DateTime(2026, 11, 25));
  });
}
