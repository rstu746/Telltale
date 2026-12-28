import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/appointment_prep.dart';
import 'package:advice_log/services/care_country.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_names.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/gp_report.dart';
import 'package:advice_log/services/insights_calculator.dart';
import 'package:advice_log/services/levels.dart';
import 'package:advice_log/services/packs/packs.dart';
import 'package:advice_log/services/packs/period.dart';
import 'package:advice_log/services/question_router.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:advice_log/services/translator.dart' show daysAndEntries;
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'harness.dart';

/// The six cold testers' weeks (test/regression/scripts), played through
/// the real journal with the basic replies, and checked against what they
/// found wrong. A test marked skip names a problem that is still there.
void main() {
  late Directory dir;

  setUpAll(() async {
    await initializeDateFormatting('en');
    await initializeDateFormatting('nl');
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('regression');
    await Database.initForTesting(dir.path);
    registerRepositories();
  });

  tearDown(() async {
    ComplaintNames.forget();
    await unregisterRepositories();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Iterable<Topic> complaintsIn(Chat c) =>
      c.topics.where(ComplaintCounts.isComplaint);
  Map<String, int> counted(Played p) => {
    for (final c in p.log().complaints) c.key: c.count,
  };
  String page1(Played p, String text, String heading) =>
      text.substring(0, text.indexOf(heading));

  /// Every screen counts the same: the days and entries per complaint on
  /// Patterns (spans), All symptoms, Insights and the report's key numbers.
  void countsAgree(Played p) {
    final chats = Database.getAllChats();
    final t = translator(p.lang);
    String label(Topic topic) => topic.tag;
    final spans = ComplaintCounts.spans(
      chats,
      label: label,
      textOf: p.repo.userWords,
      alarmed: p.repo.isAlarm,
    );
    final keyNumbers = GpReport.keyNumbers(
      chats,
      label: label,
      textOf: p.repo.userWords,
      alarmed: p.repo.isAlarm,
      translate: t,
    );
    for (final k in keyNumbers) {
      expect(spans[k.key]?.days, k.days, reason: '${p.name}: ${k.label}');
    }
    final log = p.log();
    for (final c in log.complaints) {
      final span = spans[c.key];
      expect(span, isNotNull, reason: '${p.name}: ${c.key}');
      expect(span!.entries, c.count, reason: '${p.name}: ${c.label}');
    }
    final insights = InsightsCalculator.calculate(
      chats: chats,
      checkIns: const [],
      periodDays: 8,
      now: today.add(const Duration(hours: 23)),
      textOf: p.repo.userWords,
      alarmed: p.repo.isAlarm,
      translate: (k) => t(k),
    );
    expect(
      insights.totalEntries,
      chats.where(ComplaintCounts.isJournalEntry).length,
      reason: '${p.name}: questions are not notes',
    );
  }

  // "Back pain (3×)" on the report and "2 days" on Patterns disagreed:
  // every count on the report carries its unit, from the same layer.
  group('every report count carries its unit', () {
    for (final name in ['pat', 'ruud', 'dev', 'chloe', 'jordan']) {
      test(name, () async {
        final p = await play(name);
        final text = (await p.report()).text;
        expect(text, isNot(contains('×')));
        final t = translator(p.lang);
        final spans = ComplaintCounts.spans(
          Database.getAllChats(),
          label: (topic) => topic.label((k) => t(k)),
          textOf: p.repo.userWords,
          alarmed: p.repo.isAlarm,
        );
        // The most-logged complaint reads "(n days, m entries)".
        final top = spans.values.reduce(
          (a, b) => b.entries > a.entries ? b : a,
        );
        expect(
          text,
          contains(daysAndEntries(t, days: top.days, entries: top.entries)),
          reason: name,
        );
      });
    }
  });

  group('Pat', () {
    test('tingling feet: its own complaint, on the list with context, '
        'and the paracetamol question answered from the journal', () async {
      final p = await play('pat', country: CareCountry.ie);
      final counts = counted(p);
      // Not under Headache any more.
      expect(counts['numbness'], 1);
      expect(counts.containsKey('headache'), isFalse);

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
      final tingling = points.where((x) => x.text.contains('Tingl')).toList();
      expect(tingling, isNotEmpty, reason: points.map((x) => x.text).join());
      expect(tingling.first.text, contains('both sides'));

      expect(
        p.turn('how many days this week I needed paracetamol').reply,
        startsWith('Paracetamol: 2 days'),
      );
      // "…and what I should bring up with her?" is answered too.
      expect(
        p.turn('how many days this week I needed paracetamol').reply,
        contains('Doctor tab'),
      );
      // "Please put the tingling … on the list" is a request, not a
      // complaint: the entry adds nothing to the counts.
      expect(complaintsIn(p.entryOf('Please put the tingling')), isEmpty);
      // Glucose stays a reading with its condition.
      final report = await p.report();
      expect(report.text, contains('Glucose · Type 2 diabetes'));
      expect(report.text, contains('2 readings, average 8.0'));
      // Medicines she wrote she took are on page 1, as her own words.
      final first = page1(p, report.text, report.pageTwoHeading);
      expect(
        first,
        contains(
          'Mentioned in entries (patient-reported, not on the medicine '
          'list): Paracetamol (2 days)',
        ),
      );
      countsAgree(p);
    });

    test('stiff, achy hands with osteoarthritis are not an injury', () async {
      final p = await play('pat', country: CareCountry.ie);
      expect(
        complaintsIn(p.entryOf('hands are bad today')).map((t) => t.domain.id),
        isNot(contains('injury')),
      );
      expect(p.turn('hands are bad today').reply, isNot(contains('RICE')));
    });
  });

  group('Ruud', () {
    test('"bd vanochtend 138/86" is a reading; the highest blood pressure '
        'is answered; the medicine question goes to the GP', () async {
      final p = await play('ruud', country: CareCountry.nl);
      final reading = Readings.find('bd vanochtend 138/86. rug 5.');
      expect(reading.single.kind, ReadingKind.bloodPressure);
      expect(reading.single.value, 138);
      expect(reading.single.lower, 86);

      expect(
        p.turn('wat was mijn hoogste bloeddruk').reply,
        allOf(contains('hoogste bloeddruk'), contains('168/102')),
      );
      // The second question in the same message is answered too, for the
      // same week.
      expect(
        p.turn('wat was mijn hoogste bloeddruk').reply,
        contains('Ibuprofen: 1 dag in de afgelopen 7 dagen'),
      );
      // The ibuprofen question with his blood pressure tablets is not
      // answered: it is a question for the GP or pharmacist.
      expect(
        p.turn('mag dat eigenlijk met mijn bloeddrukpillen').reply,
        allOf(
          contains('Dat is een goede vraag voor je huisarts of apotheker.'),
          isNot(contains('Ibuprofen kan je bloeddruk verhogen')),
        ),
      );
      // The questions and "zet … op een rijtje" are one question entry.
      expect(QuestionRouter.isPureQuestion(p.entryOf('hoogste')), isTrue);
      // Back pain on five days; the list request did not add a sixth.
      expect(counted(p)['body:back'], 5);

      final report = await p.report();
      final first = page1(p, report.text, report.pageTwoHeading);
      expect(first, contains('KERNCIJFERS'));
      expect(first, matches(RegExp(r'Rugpijn\s+5\s+\d+\s+7/10')));
      expect(first, contains('Bloeddruk'));
      expect(report.text, contains('138/86'));
      // "heb 2 ibuprofen genomen" is on page 1, as his own words.
      expect(
        first,
        allOf(
          contains('Genoemd in notities (door de patiënt zelf'),
          contains('Ibuprofen (1 dag)'),
        ),
      );
      countsAgree(p);
    });

    test('swollen ankles that do not hurt are not ankle pain', () async {
      final p = await play('ruud', country: CareCountry.nl);
      expect(counted(p).containsKey('body:ankle'), isFalse);
      expect(counted(p)['swelling'], 1);
      expect(
        p.entryOf('enkels zijn dik').topics.map((t) => t.tag),
        contains('Dikke enkels'),
      );
      countsAgree(p);
    });
  });

  group('Chloe', () {
    test('period cramps are their own complaint; triptan days counted '
        'with "suma" and "riza"; numbness gets the GP-today advice', () async {
      await Packs.set(PackId.migraine, true);
      await Packs.set(PackId.period, true);
      final p = await play('chloe', country: CareCountry.uk);
      final log = p.log();
      expect(
        log.complaints.map((c) => c.label),
        allOf(contains('Period cramps'), isNot(contains('Stomach upset'))),
      );
      expect(
        p.turn('how many triptan days').reply,
        startsWith('Triptans: 3 days this month'),
      );
      final migraine = [
        for (final m in log.mentions) ?m.severities['headache'],
      ];
      expect(migraine, containsAll([7, 8]));
      expect(
        p.turn('left hand went tingly').reply,
        contains('worth getting checked today'),
      );

      final report = await p.report();
      final first = page1(p, report.text, report.pageTwoHeading);
      expect(first, contains('Migraine: headache on'));
      expect(first, contains('Cycle:'));
      countsAgree(p);
    });

    test('day 2 of an attack belongs to the attack', () async {
      final p = await play('chloe');
      final day2 = p.entryOf('still there day 2');
      expect(day2.topics.map((t) => t.tag), contains('Migraine'));
      expect(day2.continuesId, p.entryOf('menstrual migraine').id);
      expect(
        p.turn('still there day 2').reply,
        contains('is still going (since'),
      );
      countsAgree(p);
    });
  });

  group('Dev', () {
    test('3/10 stays 3/10; "not painful at all" is not logged; the privacy '
        'question gets the app answer; ITB is not diagnosed', () async {
      final p = await play('dev', country: CareCountry.uk);
      final knee = [
        for (final m in p.log().mentions) ?m.severities['body:knee'],
      ];
      expect(knee, containsAll([3, 4]));
      expect(knee.where((s) => s > 4), isEmpty);

      expect(complaintsIn(p.entryOf("knee isn't bad today")), isEmpty);
      expect(
        p.turn('leave the phone').reply,
        startsWith('Everything you write stays on this phone'),
      );
      expect(
        p.turn('is this ITB').reply,
        contains("I can't tell you what it is"),
      );
      expect(complaintsIn(p.entryOf('pain in the neck')), isEmpty);
      // The Exercise tab is off: no reply sends him there.
      expect(p.turns.where((t) => t.reply.contains('Exercise tab')), isEmpty);
      countsAgree(p);
    });

    test('"has my knee got better or worse this week?" is answered', () async {
      final p = await play('dev');
      final reply = p.turn('has my knee got better or worse').reply;
      // Numbers for this week and the one before, never a verdict.
      expect(
        reply,
        startsWith(
          'Knee pain in the last 7 days: 4 days, 4 entries, worst 4/10',
        ),
      );
      expect(reply, contains('In the 7 days before that: '));
      expect(reply.split('\n').first, isNot(contains('better')));
      expect(reply.split('\n').first, isNot(contains('worse')));
      // "Worse after track or after long runs" is a pattern question: the
      // Patterns tab answers it, not general tips.
      expect(reply, contains("What I've noticed"));
      expect(reply, isNot(contains('Pace yourself')));
    });
  });

  group('Ilse', () {
    test('no false alarm; energy 1/10 is energy, not a severity; '
        'a better day with a walk stays an entry', () async {
      final p = await play('ilse', country: CareCountry.be);
      expect(p.turns.where((t) => t.safety != SafetyLevel.none), isEmpty);
      expect(p.turn('nee geen pijn op de borst').safety, SafetyLevel.none);

      expect(Levels.read('zoals verwacht. crashdag. energie 1/10').energy, 1);
      final crashDay = p.log().mentions.firstWhere(
        (m) => m.at.day == today.day,
      );
      expect(crashDay.severities, isEmpty);
      // "Zet dat er niet als slechte stemming in": no mood complaint.
      expect(counted(p).containsKey('mood'), isFalse);
      expect(
        QuestionRouter.isPureQuestion(p.entryOf('betere dag eindelijk')),
        isFalse,
      );
      expect(
        QuestionRouter.isPureQuestion(p.entryOf('kan je zien of mijn crashes')),
        isTrue,
      );
      countsAgree(p);
    });

    test('a standing pulse is not noted as lying down', () async {
      final p = await play('ilse', country: CareCountry.be);
      expect(
        p.turn('hartslag 128 als ik rechtsta').reply,
        isNot(contains('128 (liggend)')),
      );
      expect(
        p.turn('hartslag 128 als ik rechtsta').reply,
        contains('128 (staand)'),
      );
    });
  });

  group('Jordan', () {
    test('a racing heart is urgent (the emergency number); blood when wiping '
        'is its own complaint; a period is not a stomach upset', () async {
      final p = await play('jordan', country: CareCountry.uk);
      final racing = p.turn('my heart is racing');
      expect(racing.safety, SafetyLevel.emergency);
      expect(racing.reply, contains('emergency number'));
      // The reminder names what Jordan said, never chest pain they didn't
      // mention.
      final calming = p.turn('its calming down');
      expect(calming.reply, contains('emergency number'));
      expect(calming.reply.toLowerCase(), isNot(contains('chest')));
      // Period cramps get their own reply, not "your stomach".
      final cramps = p.turn('period started').reply.toLowerCase();
      expect(cramps, isNot(contains('stomach is')));
      expect(cramps, isNot(contains('abdominal pain')));
      expect(cramps, contains('period'));

      final counts = counted(p);
      expect(counts['blood-stool'], 1);
      expect(counts['period-cramps'], 1);
      final period = p.entryOf('period started');
      expect(period.topics.map((t) => t.tag), isNot(contains('Stomach upset')));

      // "Happens literally every period" is no period day; the diarrhoea
      // in that entry is logged.
      final ibs = p.entryOf('my ibs is kicking off');
      expect(ibs.topics.map((t) => t.tag), isNot(contains(Period.dayTag)));
      expect(complaintsIn(ibs).map((t) => t.domain.id), contains('digestive'));

      expect(complaintsIn(p.entryOf('pain in the arse')), isEmpty);
      expect(
        p.turn('does it go anywhere').reply,
        startsWith('Everything you write stays on this phone'),
      );
      expect(QuestionRouter.isPureQuestion(p.entryOf('be honest')), isTrue);
      countsAgree(p);
    });
  });
}
