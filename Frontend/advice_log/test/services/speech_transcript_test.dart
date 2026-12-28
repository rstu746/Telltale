import 'package:advice_log/services/speech_input.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('words that grow and get revised stay one transcript', () {
    final t = SpeechTranscript();
    expect(t.add('so I'), 'so I');
    expect(t.add("so I've been"), "so I've been");
    expect(
      t.add("so I've been feeling pretty good"),
      "so I've been feeling pretty good",
    );
    // A revision of the same words, not a new start.
    expect(
      t.add("So I've been feeling pretty good today"),
      "So I've been feeling pretty good today",
    );
  });

  test('after a pause iOS starts over: the earlier words are kept', () {
    final t = SpeechTranscript();
    t.add("So I've been feeling pretty good today did a lot of exercise");
    // iOS dropped everything before the pause.
    expect(
      t.add('went to the gym'),
      "So I've been feeling pretty good today did a lot of exercise went to the gym",
    );
    expect(
      t.add('went to the gym this morning for a leg session'),
      "So I've been feeling pretty good today did a lot of exercise "
      'went to the gym this morning for a leg session',
    );
    // And again after the next pause.
    expect(
      t.add('then walked my dog'),
      "So I've been feeling pretty good today did a lot of exercise "
      'went to the gym this morning for a leg session then walked my dog',
    );
  });

  test('when the plugin already joins the parts, nothing is doubled', () {
    final t = SpeechTranscript();
    t.add('my knee hurts');
    expect(
      t.add('my knee hurts since yesterday'),
      'my knee hurts since yesterday',
    );
    expect(
      t.add('my knee hurts since yesterday after football'),
      'my knee hurts since yesterday after football',
    );
  });
}
