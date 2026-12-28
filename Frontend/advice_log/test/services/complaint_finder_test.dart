import 'package:advice_log/models/classification.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/complaint_finder.dart';
import 'package:flutter_test/flutter_test.dart';

/// (category, body part) of each complaint found in [text].
Future<Set<(String, String?)>> _found(String text) async => {
  for (final c in await ComplaintFinder().find(text))
    (c.isBody ? 'body' : c.domain.id, c.part),
};

void main() {
  group('one problem or several', () {
    test('pain in two places is two complaints', () async {
      expect(await _found('rug en schouder allebei zeer'), {
        ('body', 'back'),
        ('body', 'shoulder'),
      });
      expect(await _found('rug iets beter maar schouder zeurt nog'), {
        ('body', 'back'),
        ('body', 'shoulder'),
      });
      expect(await _found('Shin is sore again and my achilles is tight too'), {
        ('body', 'shin'),
        ('body', 'achilles'),
      });
      expect(await _found('Pijn in mn heup en mn onderrug als ik lang sta'), {
        ('body', 'hip'),
        ('body', 'back'),
      });
    });

    test('one problem told in many words is one complaint', () async {
      expect(
        await _found(
          'my right shoulder has been aching for days, its stiff in the '
          'morning, clicks when i lift my arm and sore at night',
        ),
        {('body', 'shoulder')},
      );
      expect(await _found('lower back is killing me, shooting down my leg'), {
        ('body', 'back'),
      });
      expect(
        await _found(
          'Mn nek zit weer vast. Het trekt door tot in mijn schouder.',
        ),
        {('body', 'neck')},
      );
      expect(
        await _found(
          'rolled my ankle on the kerb, its swollen and bruised and I can '
          'barely put weight on it',
        ),
        {('body', 'ankle')},
      );
    });

    test('different categories are separate complaints', () async {
      expect(
        await _found(
          'mn knie zeurt al weken en ik ben echt gestrest over de toetsen, '
          'slaap ook slecht',
        ),
        {('body', 'knee'), ('mental', null), ('sleep', null)},
      );
      expect(await _found('ik heb hoofdpijn en mn maag draait om'), {
        ('headache', null),
        ('digestive', null),
      });
    });

    test('words that belong to another complaint are not pain', () async {
      // A sore throat is the cold; "hoofdpijn" is the headache.
      expect(await _found('Keel doet pijn, ik moet hoesten'), {
        ('respiratory', null),
      });
      expect(await _found('Hoofdpijn sinds vanmiddag, kloppend aan mn slaap'), {
        ('headache', null),
      });
      // A chesty cough is the airways, a rash on the elbows is the skin.
      expect(await _found('Chesty cough and a runny nose since Tuesday'), {
        ('respiratory', null),
      });
      expect(await _found('eczema flaring on my elbows again'), {
        ('skin', null),
      });
      // A racing heart in a panic attack is the panic.
      expect(await _found('had a panic attack on the train, heart pounding'), {
        ('mental', null),
      });
    });

    test('side effects are one complaint, even without the word', () async {
      expect(await _found('Side effects are dizziness and a dry mouth'), {
        ('medication', null),
      });
      expect(
        await _found(
          'Since they upped the amitriptyline my mouth is bone dry all day',
        ),
        {('medication', null)},
      );
    });

    test('what is not a complaint is left out', () async {
      expect(
        await _found('Had two coffees and ran 5k, feeling great'),
        isEmpty,
      );
      expect(
        await _found(
          'Good day today. Slept right through, no knee trouble at all.',
        ),
        isEmpty,
      );
      expect(
        await _found('Bloeddruk efkes gemeten: 122/78. Alles goed.'),
        isEmpty,
      );
      expect(await _found("how do I export? cough's gone btw"), isEmpty);
      expect(await _found('Shin splints are back, sore on every run'), {
        ('body', 'shin'),
      });
    });
  });

  group('found in the tester weeks', () {
    test('a part that was fine, then hurts, is still that part', () async {
      expect(
        await _found(
          "shin was fine for the first few miles but now it's a proper "
          'niggle, 5/10. And my right Achilles is tight',
        ),
        {('body', 'shin'), ('body', 'achilles')},
      );
    });

    test('chest pressure spreading to the arm is one complaint', () async {
      expect(
        await _found(
          'Enorm drukkend gevoel op mijn borst, het trekt naar mijn linkerarm',
        ),
        {('heart', null)},
      );
    });

    test('tablets that make you dizzy are a side effect', () async {
      expect(
        await _found(
          "My knees are sore and I've a bit of a headache as well, and my "
          'blood pressure tablets make me dizzy when I stand up.',
        ),
        {('body', 'knee'), ('headache', null), ('medication', null)},
      );
    });

    test(
      'falling asleep, a question or "neither ... nor" is not a complaint',
      () async {
        expect(await _found('Fell asleep around 9am, woke at 1pm.'), isEmpty);
        expect(await _found('Should I be worried about it?'), isEmpty);
        expect(
          await _found(
            'Het is draaierig noch misselijk, meer licht in het hoofd',
          ),
          {('headache', null)},
        );
      },
    );

    test('a scrape is an injury', () async {
      expect(
        await _found(
          'met mn hand tegen een steiger geschraapt, bloed een beetje',
        ),
        {('body', 'hand')},
      );
      final c = await ComplaintFinder().find('hand geschraapt, bloedt');
      expect(c.single.domain, HealthDomain.injury);
    });
  });

  test('suicidal thoughts are never folded into another mental topic', () {
    final others = Classification.cleanOthers(HealthDomain.sleep, const [
      Topic(HealthDomain.mental, 'Angst'),
      Topic(HealthDomain.pain, 'Rugpijn'),
      Topic(HealthDomain.respiratory, 'Hoest'),
      Topic(HealthDomain.nutrition, 'Cafeïne'),
      Topic(HealthDomain.mental, 'Suïcidale gedachten'),
    ]);
    expect(
      others.first,
      const Topic(HealthDomain.mental, 'Suïcidale gedachten'),
    );
    expect(others, contains(const Topic(HealthDomain.mental, 'Angst')));
  });

  test('an entry is saved with every complaint, in Dutch', () async {
    final c = await AssistantService(
      engine: () => null,
    ).classify('Mn rug en schouder doen allebei zeer', languageCode: 'nl');
    expect(c.domain, HealthDomain.pain);
    expect(c.tag, 'Rugpijn');
    expect(c.others.map((t) => t.tag), ['Schouderpijn']);
  });
}
