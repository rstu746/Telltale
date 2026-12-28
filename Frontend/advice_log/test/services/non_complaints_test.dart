import 'package:advice_log/services/text_utils.dart';
import 'package:flutter_test/flutter_test.dart';

String _left(String text) =>
    TextUtils.normalize(TextUtils.withoutNonComplaints(text));

void main() {
  test('symptoms they say they do not have are left out', () {
    // From the tester round, word for word.
    expect(
      _left('Vandaag geen hoofdpijn! Wel super moe'),
      'vandaag wel super moe',
    );
    expect(_left('No shin pain at all, Achilles fine'), 'at all achilles fine');
    expect(
      _left('Cold slightly better, nose still blocked, headache gone.'),
      'cold slightly better nose still blocked',
    );
    expect(_left('Good day today!! no cramps at all'), 'good day today at all');
    expect(
      _left('Geen koorts geloof ik, wel een beetje hoofdpijn'),
      'geloof ik wel een beetje hoofdpijn',
    );
    expect(
      _left('ik heb 5 uur aan een stuk geslapen, dat was zalig'),
      'ik heb 5 uur dat was zalig',
    );
    expect(
      _left('Knackered, slept fine but still shattered by 2pm'),
      'knackered but still shattered by 2pm',
    );
  });

  test('complaints that contain "no" or "not" stay', () {
    for (final text in [
      'Got no sleep at all',
      'no energy today',
      'geen energie en geen fut',
      "couldn't sleep",
      'kan niet slapen',
      'niet lekker, hoofdpijn',
      'No idea why but my back hurts',
    ]) {
      expect(_left(text), TextUtils.normalize(text), reason: text);
    }
  });

  test('a pulse is not a wrist, a back-up is not a back', () {
    expect(_left('Bloeddruk 148/92, pols 71.'), 'bloeddruk 148/92');
    expect(
      _left('Vraag over de back-up. Waar staat de sleutel?'),
      'vraag over de waar staat de sleutel',
    );
    expect(_left('mijn pols doet zeer'), 'mijn pols doet zeer');
  });
}
