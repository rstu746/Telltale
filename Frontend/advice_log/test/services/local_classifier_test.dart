import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/services/local_classifier.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final classifier = LocalClassifier();

  group('LocalClassifier', () {
    test('classifies back pain with body part tag', () {
      final c = classifier.classify(
        'Sharp pain in my lower back since yesterday',
      );
      expect(c.domain, HealthDomain.pain);
      expect(c.tag, 'Lower back pain');
    });

    test('prefers injury over pain when both match', () {
      final c = classifier.classify('I sprained my ankle and it hurts');
      expect(c.domain, HealthDomain.injury);
      expect(c.tag, 'Ankle injury');
    });

    test('stomach ache is digestive, not pain', () {
      expect(
        classifier.classify('stomach ache and nausea after dinner').domain,
        HealthDomain.digestive,
      );
    });

    test('headache does not match the generic "ache" keyword', () {
      final c = classifier.classify('Bad headaches all week');
      expect(c.domain, HealthDomain.headache);
    });

    test('mental, sleep, respiratory and fitness', () {
      expect(
        classifier.classify('Feeling anxious and overwhelmed at work').domain,
        HealthDomain.mental,
      );
      expect(
        classifier.classify("Couldn't sleep, insomnia again").domain,
        HealthDomain.sleep,
      );
      expect(
        classifier.classify('Coughing with a sore throat and fever').domain,
        HealthDomain.respiratory,
      );
      expect(
        classifier.classify('Went running for 5k this morning').domain,
        HealthDomain.fitness,
      );
    });

    test('home screen suggestions are classified sensibly', () {
      expect(
        classifier.classify('I have a headache').domain,
        HealthDomain.headache,
      );
      expect(classifier.classify('I slept badly').domain, HealthDomain.sleep);
      expect(
        classifier.classify('I slept badly and woke up three times').domain,
        HealthDomain.sleep,
      );
      expect(
        classifier.classify("I'm feeling stressed").domain,
        HealthDomain.mental,
      );
      expect(classifier.classify('My back hurts').domain, HealthDomain.pain);
      expect(
        classifier.classify('I went for a workout').domain,
        HealthDomain.fitness,
      );
      expect(
        classifier.classify('Feeling down today').domain,
        HealthDomain.mental,
      );
      expect(classifier.classify('I slept badly').tag, 'Poor sleep');
      expect(classifier.classify("I'm feeling stressed").tag, 'Stress');
      expect(
        classifier.classify('crushing chest pain').tag,
        'Chest discomfort',
      );
    });

    test('understands Dutch', () {
      expect(
        classifier.classify('Ik heb hoofdpijn sinds vanochtend').domain,
        HealthDomain.headache,
      );
      expect(
        classifier.classify('Ik heb slecht geslapen en ben moe').domain,
        HealthDomain.sleep,
      );
    });

    test('falls back to general', () {
      final c = classifier.classify('Just a note for today');
      expect(c.domain, HealthDomain.general);
      expect(c.tag, 'General note');
    });

    test('estimates severity from ratings and wording, on 0-10', () {
      // A typed rating is kept as typed: 3/10 stays 3, never 4.
      expect(classifier.estimateSeverity('it is about 8/10'), 8);
      expect(classifier.estimateSeverity('10 out of 10'), 10);
      expect(classifier.estimateSeverity('2/10'), 2);
      expect(classifier.estimateSeverity('back pain 3/10'), 3);
      expect(classifier.estimateSeverity('rugpijn 3/10'), 3);
      expect(classifier.estimateSeverity('a mild ache'), 4);
      expect(classifier.estimateSeverity('unbearable pain'), 10);
      expect(classifier.estimateSeverity('my knee hurts'), isNull);
    });

    test('creates a short title', () {
      final c = classifier.classify(
        'My lower back has been hurting a lot after moving boxes all weekend. It is worse in the morning.',
      );
      expect(c.title!.length, lessThanOrEqualTo(49));
      expect(c.title, startsWith('My lower back'));
    });
  });
}
