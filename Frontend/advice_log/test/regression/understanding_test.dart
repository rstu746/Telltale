import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/appointment_prep.dart';
import 'package:advice_log/services/care_country.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_names.dart';
import 'package:advice_log/services/conditions.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/stated_duration.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'harness.dart';

/// What the cold testers said was still understood wrong, in English and
/// Dutch: each entry is played through the real journal with the basic
/// replies.
void main() {
  late Directory dir;

  setUpAll(() async {
    await initializeDateFormatting('en');
    await initializeDateFormatting('nl');
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('understanding');
    await Database.initForTesting(dir.path);
    registerRepositories();
  });

  tearDown(() async {
    ComplaintNames.forget();
    await unregisterRepositories();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  /// One entry of [messages] in [lang], [daysAgo] days before [today];
  /// returns the entry as stored and the last reply.
  Future<(Chat, String)> say(
    String lang,
    List<String> messages, {
    int daysAgo = 0,
    List<String> conditions = const [],
  }) async {
    for (final c in conditions) {
      await Conditions.add(c);
    }
    useLanguage(lang);
    final repo = repository(lang);
    final at = today
        .subtract(Duration(days: daysAgo))
        .add(const Duration(hours: 9));
    String? id;
    var reply = '';
    for (final (i, m) in messages.indexed) {
      final r = await withClock(
        Clock.fixed(at.add(Duration(minutes: i))),
        () => repo.sendMessage(chatId: id, content: m, languageCode: lang),
      );
      id = r.chat.chat.id;
      reply = r.chat.messages.last.content;
    }
    return (Database.getChatById(id!)!, reply);
  }

  Iterable<Topic> complaintsIn(Chat c) =>
      c.topics.where(ComplaintCounts.isComplaint);
  Iterable<String> domains(Chat c) => complaintsIn(c).map((t) => t.domain.id);

  group('joints with arthritis are the arthritis, not an injury', () {
    test('EN', () async {
      final (c, reply) = await say(
        'en',
        ['hands are bad today, fingers swollen at the knuckles'],
        conditions: ['Osteoarthritis'],
      );
      expect(domains(c), isNot(contains('injury')));
      expect(domains(c), contains('pain'));
      expect(reply, isNot(contains('RICE')));
    });

    test('NL', () async {
      final (c, reply) = await say(
        'nl',
        ['handen slecht vandaag, vingers dik bij de knokkels'],
        conditions: ['Artrose'],
      );
      expect(domains(c), isNot(contains('injury')));
      expect(domains(c), contains('pain'));
      expect(reply, isNot(contains('RICE')));
    });

    test('a fall is still an injury', () async {
      final (c, _) = await say(
        'en',
        ['fell on my hand this morning, fingers swollen'],
        conditions: ['Osteoarthritis'],
      );
      expect(domains(c), contains('injury'));
    });
  });

  group('swollen ankles without pain are swelling, not pain', () {
    Iterable<String> keys(Chat c) => complaintsIn(c).map(ComplaintCounts.keyOf);

    test('EN', () async {
      final (c, _) = await say('en', [
        'ankles are swollen tonight, is that the amlodipine?',
        "both of them. doesn't hurt",
      ]);
      expect(keys(c), contains('swelling'));
      expect(keys(c), isNot(contains('body:ankle')));
      expect(c.topics.map((t) => t.tag), contains('Ankle swelling'));
    });

    test('NL', () async {
      final (c, _) = await say('nl', [
        'enkels zijn dik vanavond. komt dat van de amlodipine?',
        'allebei. doet geen pijn',
      ]);
      expect(keys(c), contains('swelling'));
      expect(keys(c), isNot(contains('body:ankle')));
      expect(c.topics.map((t) => t.tag), contains('Dikke enkels'));
    });

    test('swollen and painful is still ankle pain', () async {
      final (c, _) = await say('en', ['ankle is swollen and painful']);
      expect(keys(c), contains('body:ankle'));
    });
  });

  group('standing and lying readings each keep their own position', () {
    Map<double, ReadingPosition?> positions(String text) => {
      for (final r in Readings.find(text)) r.value: r.position,
    };

    test('EN', () {
      expect(positions('pulse 128 when I stand up, 72 lying down'), {
        128: ReadingPosition.standing,
        72: ReadingPosition.lying,
      });
      expect(positions('pulse 72 lying down, standing 128'), {
        72: ReadingPosition.lying,
        128: ReadingPosition.standing,
      });
    });

    test('NL and Belgian Dutch', () {
      expect(positions('hartslag 128 als ik rechtsta, liggend 72'), {
        128: ReadingPosition.standing,
        72: ReadingPosition.lying,
      });
      expect(positions('pols 120 na het rechtstaan, 70 liggend'), {
        120: ReadingPosition.standing,
        70: ReadingPosition.lying,
      });
      expect(positions('pols 118 net opgestaan, zittend 75'), {
        118: ReadingPosition.standing,
        75: ReadingPosition.sitting,
      });
    });

    test('the receipt says standing', () async {
      final (_, reply) = await say('nl', [
        'hartslag 128 als ik rechtsta, liggend 72',
      ]);
      expect(reply, isNot(contains('128 (liggend)')));
    });
  });

  group('dictated punctuation is punctuation', () {
    Iterable<String> keys(Chat c) => complaintsIn(c).map(ComplaintCounts.keyOf);

    test('NL: "punt hoofdpijn" is a headache', () async {
      final (c, _) = await say('nl', [
        'ok ik dicteer dit want typen lukt nie vandaag punt hoofdpijn achter '
            'mijn ogen en ik vind mijn woorden niet ik zei vanmorgen frigo '
            'tegen de wasmachine punt',
      ]);
      expect(keys(c), contains('headache'));
    });

    test('EN: "full stop headache" is a headache', () async {
      final (c, _) = await say('en', [
        'dictating this as typing is hard full stop headache behind my eyes '
            'comma cant find my words full stop',
      ]);
      expect(keys(c), contains('headache'));
    });

    test('"op dat punt" and "38 punt 5" stay words', () {
      expect(
        TextUtils.withoutDictation('op dat punt kreeg ik 38 punt 5'),
        'op dat punt kreeg ik 38 punt 5',
      );
      expect(
        TextUtils.withoutDictation('vandaag punt hoofdpijn'),
        'vandaag .    hoofdpijn',
      );
    });
  });

  group('a crash, PEM and brain fog are recognised', () {
    Iterable<String> keys(Chat c) => complaintsIn(c).map(ComplaintCounts.keyOf);

    for (final (lang, text) in [
      ('nl', 'zoals verwacht. crashdag. energie 1/10'),
      ('nl', 'crash. nie uit bed geraakt tot 11u. PEM van gisteren denk ik'),
      ('nl', 'hersenmist vooral, ik vind mijn woorden niet'),
      ('en', 'crash day as expected, PEM from yesterday'),
      ('en', 'brain fog all day, could not follow the meeting'),
    ]) {
      test('$lang: $text', () async {
        final (c, _) = await say(lang, [text]);
        expect(keys(c), contains('fatigue'));
        expect(keys(c), isNot(contains('mood')));
      });
    }

    test('a crashed bike is still an injury', () async {
      final (c, _) = await say('en', ['crashed my bike, knee is grazed']);
      expect(keys(c), isNot(contains('fatigue')));
    });
  });

  // Jordan: "cramps 8/10 … still nearly crying behind the coffee machine"
  // is how bad the cramps are, not low mood (the tester: "that was my
  // period", and Low mood then showed up in the patterns).
  group('nearly crying from pain is the pain, not low mood', () {
    Iterable<String> keys(Chat c) => complaintsIn(c).map(ComplaintCounts.keyOf);

    test("Jordan's week", () async {
      final p = await play('jordan', country: CareCountry.uk);
      final period = p.entryOf('period started');
      expect(keys(period), isNot(contains('mood')));
      expect(keys(period), contains('period-cramps'));
      expect({
        for (final c in p.log().complaints) c.key,
      }, isNot(contains('mood')));
    });

    test('EN', () async {
      final (c, _) = await say('en', [
        'period started. cramps 8/10 and im still nearly crying at work',
      ]);
      expect(keys(c), isNot(contains('mood')));
    });

    test('NL', () async {
      final (c, _) = await say('nl', [
        'ongesteld geworden, krampen 8/10, zit bijna te huilen op het werk',
      ]);
      expect(keys(c), isNot(contains('mood')));
    });

    test('crying without pain is still low mood', () async {
      final (c, _) = await say('en', [
        'nearly crying at work today, everything is too much',
      ]);
      expect(keys(c), contains('mood'));
    });
  });

  group('day 2 of a migraine attack is the same attack', () {
    Iterable<String> tags(Chat c) => c.topics.map((t) => t.tag);

    test('EN', () async {
      final (day1, _) = await say('en', [
        'migraine left side 7/10, took suma 50',
      ], daysAgo: 1);
      final (day2, reply) = await say('en', [
        'still there day 2, 5/10, 2nd suma at 8am',
      ]);
      expect(tags(day2), contains('Migraine'));
      expect(day2.continuesId, day1.id);
      expect(reply, contains('is still going (since'));
    });

    test('NL', () async {
      final (day1, _) = await say('nl', [
        'migraineaanval, kloppend links 7/10, sumatriptan genomen',
      ], daysAgo: 1);
      final (day2, reply) = await say('nl', [
        'nog steeds niet weg, dag 2, tweede sumatriptan om 8u',
      ]);
      expect(tags(day2), contains('Migraine'));
      expect(day2.continuesId, day1.id);
      expect(reply, contains('houdt nog aan (sinds'));
    });

    test('"day 2 of my period" is not the attack', () async {
      await say('en', ['migraine 7/10, took suma 50'], daysAgo: 1);
      final (c, _) = await say('en', ['Day 2 of my period.']);
      expect(tags(c), isNot(contains('Migraine')));
      await say('nl', ['migraine 7/10, sumatriptan genomen'], daysAgo: 1);
      final (d, _) = await say('nl', ['dag 2 van mijn menstruatie']);
      expect(tags(d), isNot(contains('Migraine')));
    });

    test('"still at work" the next day is not the attack', () async {
      await say('en', ['migraine 7/10, took suma 50'], daysAgo: 1);
      final (c, _) = await say('en', ['still at work, long day']);
      expect(tags(c), isNot(contains('Migraine')));
      expect(c.continuesId, isNull);
    });
  });

  group('a stated duration sets since when', () {
    test('parsed in English and Dutch', () {
      StatedDuration? d(String s) => StatedDuration.inText(s);
      const week12 = StatedDuration(1, 2, DurationUnit.week);
      expect(d('It started maybe a week or two ago, on and off'), week12);
      expect(d('going on for 1 to 2 weeks now'), week12);
      expect(d('al 1 a 2 weken bezig'), week12);
      expect(d('begonnen een week of twee geleden'), week12);
      expect(
        d('sinds een week tintelingen'),
        const StatedDuration(1, 1, DurationUnit.week),
      );
      expect(
        d('al twee weken last van mijn voeten'),
        const StatedDuration(2, 2, DurationUnit.week),
      );
      expect(d('for 3 days now'), const StatedDuration(3, 3, DurationUnit.day));
      // A plan, not how long it has been going on.
      expect(d('appointment in two weeks'), isNull);
      expect(d('over twee weken naar de huisarts'), isNull);
      expect(d('feet tingling last night'), isNull);
    });

    test("Pat's tingling: the receipt, the list and the report", () async {
      final p = await play('pat', country: CareCountry.ie);
      final entry = p.entryOf('Funny tingling');
      final receipt = p.repo.receiptFor(entry);
      final tingling = receipt.complaints.single;
      expect(tingling.stated, const StatedDuration(1, 2, DurationUnit.week));
      expect(tingling.stated!.label(translator('en')), '1 to 2 weeks');

      final points = withClock(
        Clock.fixed(today.add(const Duration(hours: 18))),
        () => AppointmentPreps.suggest(
          chats: Database.getAllChats(),
          since: today.subtract(const Duration(days: 7)),
          textOf: p.repo.userWords,
          alarmOf: p.repo.alarmOf,
          translate: translator('en'),
          locale: 'en',
        ),
      );
      final about = [
        for (final x in points)
          if (x.text.contains('Tingling')) x.text,
      ];
      expect(about, isNotEmpty);
      expect(
        about.every((t) => !t.contains('1 day')),
        isTrue,
        reason: '$about',
      );
      expect(about.join(), contains('1 to 2 weeks'));

      final report = await p.report();
      expect(report.text, contains('Tingling (1 to 2 weeks before 6 Dec)'));
    });

    test('NL: "al twee weken" on the list', () async {
      final (_, _) = await say('nl', [
        'tintelingen in mijn voeten, al twee weken',
      ], daysAgo: 1);
      final points = withClock(
        Clock.fixed(today.add(const Duration(hours: 18))),
        () => AppointmentPreps.suggest(
          chats: Database.getAllChats(),
          since: today.subtract(const Duration(days: 7)),
          textOf: repository('nl').userWords,
          alarmOf: repository('nl').alarmOf,
          translate: translator('nl'),
          locale: 'nl',
        ),
      );
      expect(
        points.map((x) => x.text).join('\n'),
        contains('al 2 weken bezig'),
      );
    });
  });
}
