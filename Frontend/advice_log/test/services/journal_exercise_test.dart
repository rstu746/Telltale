import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:advice_log/services/journal_exercise.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('exercise written about in the journal', () {
    void expectFound(String text, List<(Activity, int?)> expected) =>
        expect(JournalExercise.find(text), expected, reason: text);

    test('what was done, with the minutes when given', () {
      expectFound(
        'Na de middagwandeling met de hond (50 minuten, stevig doorgestapt) '
        'pijn in de rechterknie, binnenkant',
        [(Activity.walk, 50)],
      );
      expectFound('18 miles this morning, longest run so far', [
        (Activity.run, null),
      ]);
      expectFound('Mint run today! Easy 5k recovery jog then 4x1k', [
        (Activity.run, null),
      ]);
      expectFound('Parkrun this morning, went for a PB and rolled my ankle', [
        (Activity.run, null),
      ]);
      expectFound('walked along the Taff after work with my sister', [
        (Activity.walk, null),
      ]);
      expectFound('Ma knees are awfy sore again after the walk to the shops', [
        (Activity.walk, null),
      ]);
      expectFound('Gisteren een uur gefietst naar mn moeder', [
        (Activity.cycle, 60),
      ]);
    });

    test('questions, plans, negations and figures of speech are not', () {
      for (final text in [
        'Can I run on shin splints?',
        'Plan says 6 mile tempo tomorrow',
        "'k ga proberen een wandeling te doen met de buggy",
        'my nose is running',
        'had to run to the loo',
        'Felt like I might go grey walking to the car',
        'sore when I walk down the stairs',
        'I can walk on it but it hurts, limping',
        'Should I bin off the long run on Sunday?',
        "Skipped my run, didn't feel up to it",
        'Vandaag niet gewandeld, te moe',
        'Hurt my back lifting a bariatric patient at work',
      ]) {
        expect(JournalExercise.find(text), isEmpty, reason: text);
      }
    });
  });

  test('an entry where urgent help was advised is not "came back"', () {
    Chat entry(String id, int day, String tag) => Chat(
      id: id,
      title: tag,
      createdAt: DateTime(2026, 11, day, 9),
      domainId: 'headache',
      tag: tag,
    );
    final timeline = ComplaintTimeline([
      entry('a', 22, 'Headache'),
      entry('b', 26, 'Headache'),
    ], alarmed: (c) => c.id == 'a');
    // One headache episode: the everyday one, not the sudden severe one.
    expect(timeline.episodes.map((e) => e.entryIds), [
      ['b'],
    ]);
    expect(timeline.byEntry['b']!.values.single.course, Course.fresh);
  });
}
