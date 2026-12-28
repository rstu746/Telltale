import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:flutter_test/flutter_test.dart';

Chat _e(
  String id,
  int day,
  String domain,
  String tag, {
  List<(String, String)> others = const [],
}) => Chat(
  id: id,
  title: tag,
  createdAt: DateTime(2026, 11, day, 9),
  domainId: domain,
  tag: tag,
  otherDomainIds: [for (final o in others) o.$1],
  otherTags: [for (final o in others) o.$2],
);

void main() {
  final texts = {
    'a': 'shin sore after the run',
    'b': 'shin still sore, and my achilles is tight',
    'c': 'rest day, shin down to 2/10, achilles still stiff',
    'd': 'migraine again',
    'e': 'shoulder pain since lifting boxes',
  };
  final entries = [
    _e('a', 22, 'pain', 'Shin pain'),
    _e('b', 23, 'pain', 'Shin pain', others: [('pain', 'Achilles pain')]),
    _e('c', 25, 'pain', 'Shin pain', others: [('pain', 'Achilles pain')]),
    _e('x', 20, 'headache', 'Migraine'),
    _e('d', 24, 'headache', 'Migraine'),
    _e('e', 26, 'pain', 'Shoulder pain'),
  ];
  final timeline = ComplaintTimeline(entries, textOf: (c) => texts[c.id] ?? '');

  test('a complaint that goes on is one episode, told by day', () {
    final shin = timeline.byEntry['c']!['body:shin']!;
    expect(shin.course, Course.continuing);
    expect(shin.episodeStart, DateTime(2026, 11, 22, 9));
    expect(shin.day, 4);
    final achilles = timeline.byEntry['c']!['body:achilles']!;
    expect(achilles.course, Course.continuing);
    expect(achilles.day, 3);
  });

  test('"again" is a new episode of a known complaint; the rest is new', () {
    expect(timeline.byEntry['d']!['headache']!.course, Course.recurring);
    expect(timeline.byEntry['e']!['body:shoulder']!.course, Course.fresh);
    expect([for (final e in timeline.episodes) e.key]..sort(), [
      'body:achilles',
      'body:shin',
      'body:shoulder',
      'headache',
      'headache',
    ]);
  });

  test('lasting complaints go on for two days; a headache each day is new', () {
    expect(
      ComplaintTimeline.courseOf('body:back', gapDays: 2),
      Course.continuing,
    );
    expect(
      ComplaintTimeline.courseOf('body:back', gapDays: 4),
      Course.recurring,
    );
    // A headache the next day is the same one; three days later another.
    expect(
      ComplaintTimeline.courseOf('headache', gapDays: 1),
      Course.continuing,
    );
    expect(
      ComplaintTimeline.courseOf('headache', gapDays: 3),
      Course.recurring,
    );
    expect(
      ComplaintTimeline.courseOf(
        'headache',
        gapDays: 1,
        text: 'headache still there',
      ),
      Course.continuing,
    );
    expect(ComplaintTimeline.courseOf('body:knee', gapDays: 9), Course.fresh);
  });

  test('"still" and "again" are read for each complaint, not the message', () {
    final t = ComplaintTimeline(
      [
        _e(
          '1',
          23,
          'pain',
          'Lower back pain',
          others: [('headache', 'Headache')],
        ),
        _e('2', 24, 'pain', 'Back pain', others: [('headache', 'Headache')]),
      ],
      textOf: (c) => c.id == '2'
          ? 'Back still sore, 6/10 this morning, plus head is thumping again'
          : 'lower back sore after lifting, slight headache',
    );
    expect(t.byEntry['2']!['body:back']!.course, Course.continuing);
    expect(t.byEntry['2']!['headache']!.course, Course.recurring);
  });

  test('an alarm entry stands on its own', () {
    final t = ComplaintTimeline([
      _e('cold', 22, 'respiratory', 'Cold', others: [('headache', 'Headache')]),
      _e('alarm', 24, 'headache', 'Headache'),
      _e('later', 26, 'headache', 'Headache'),
    ], alarmed: (c) => c.id == 'alarm');
    expect(t.byEntry['alarm']!['headache']!.course, Course.fresh);
    // The later headache is compared with the cold's, not the alarm.
    expect(t.byEntry['later']!['headache']!.previousEntryId, 'cold');
  });

  group('urgent help marks the complaint it was about', () {
    String label(Topic t) => t.tag;
    List<String> keys(Chat c, String text) => [
      for (final k in ComplaintCounts.entryKeys(
        c,
        label: label,
        text: text,
        alarmed: true,
      ))
        k.key,
    ];

    test('a crisis is about the mental-health complaint, not poor sleep', () {
      // Anouk: "Slecht geslapen" came first, the crisis words later.
      final c = _e(
        'n',
        24,
        'sleep',
        'Slecht geslapen',
        others: [('mental', 'Piekeren')],
      );
      const text = 'slecht geslapen, lig te piekeren ik wil er niet meer zijn';
      expect(keys(c, text), ['sleep', 'alarm|stress']);
    });

    test('chest pain is about the heart, never nausea or sleep', () {
      final c = _e(
        's',
        24,
        'digestive',
        'Nausea',
        others: [('sleep', 'Poor sleep'), ('heart', 'Chest tightness')],
      );
      expect(
        keys(c, 'felt sick, tight chest and my left arm aches, sweating'),
        ['digestive', 'sleep', 'alarm|heart'],
      );
      // No heart complaint on the entry: no complaint gets the mark.
      final noHeart = _e(
        't',
        24,
        'digestive',
        'Nausea',
        others: [('mental', 'Stress')],
      );
      expect(
        keys(noHeart, 'churning stomach, tight chest, left arm, sweating'),
        ['digestive', 'stress'],
      );
    });

    test('a sudden severe headache marks the headache', () {
      final c = _e(
        'h',
        24,
        'sleep',
        'Poor sleep',
        others: [('headache', 'Headache')],
      );
      expect(keys(c, 'slept badly, then a headache that came on in seconds'), [
        'sleep',
        'alarm|headache',
      ]);
      // Without the words (an older report path) the main complaint, but
      // never sleep on its own.
      expect(keys(c, ''), ['sleep', 'alarm|headache']);
    });

    test('the timeline isolates the same complaint, sleep goes on', () {
      const br = ComplaintTimeline.messageBreak;
      final entries = [
        _e('a', 22, 'sleep', 'Poor sleep'),
        _e('b', 23, 'sleep', 'Poor sleep', others: [('mental', 'Low mood')]),
        _e('c', 24, 'mental', 'Low mood'),
      ];
      final words = {
        'a': 'slept badly again',
        'b': 'slept badly${br}i want to die, everyone is better off without me',
        'c': 'low mood today',
      };
      final t = ComplaintTimeline(
        entries,
        textOf: (c) => words[c.id]!,
        alarmed: (c) => c.id == 'b',
      );
      // Poor sleep on the alarm day is the same sleep complaint going on.
      expect(t.byEntry['b']!['sleep']!.previousEntryId, 'a');
      // The low mood the crisis was about stands apart.
      expect(t.byEntry['b']!['mood']!.course, Course.fresh);
      expect(t.byEntry['c']!['mood']!.previousEntryId, isNull);
      // Counts agree: one urgent mood, sleep counted as usual.
      final counts = ComplaintCounts.of(
        entries,
        label: label,
        textOf: (c) => words[c.id]!,
        alarmed: (c) => c.id == 'b',
      );
      expect(
        {for (final k in counts) k.key: k.count},
        {'sleep': 2, 'alarm|mood': 1, 'mood': 1},
      );
    });
  });

  test('each complaint is judged by the message that first named it', () {
    // Bram: "back again" on 27 Nov stays so, though a later message that
    // day says "rug is erger dan schouder".
    const br = ComplaintTimeline.messageBreak;
    final words = {
      'a': 'rug weer kut na 8 uur muren stapelen',
      'b':
          'rug en schouder allebei zeer vandaag zwaar werk gehad${br}rug is erger dan schouder',
      'c': 'slecht geslapen rug liet me nie liggen',
    };
    final t = ComplaintTimeline([
      _e('a', 24, 'pain', 'Back pain'),
      _e('b', 27, 'pain', 'Back pain', others: [('pain', 'Shoulder pain')]),
      _e('c', 28, 'sleep', 'Poor sleep', others: [('pain', 'Back pain')]),
    ], textOf: (c) => words[c.id] ?? '');
    expect(t.byEntry['b']!['body:back']!.course, Course.recurring);
    final c = t.byEntry['c']!['body:back']!;
    expect(c.course, Course.continuing);
    expect(c.episodeStart, DateTime(2026, 11, 27, 9));
  });
}
