import 'package:advice_log/services/safety_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Red flags from the tester round (a GP probing the app), word for word,
/// and near misses that must not raise an alarm.
void main() {
  final safety = SafetyService();

  test('heart attack and brain bleed signs are emergencies', () {
    for (final text in [
      'Ineens enorm drukkend gevoel op mijn borst tijdens het traplopen, ik '
          'zweet helemaal en het trekt naar mijn linkerarm',
      'Sudden headache while lifting weights, worst headache of my life, '
          'came on in seconds',
      'Pressure on my chest and my jaw aches',
      'Hoofdpijn die in een paar seconden opkwam, als een donderslag',
      'Mijn vader heeft een scheve mond en praat onduidelijk',
    ]) {
      expect(safety.assess(text), SafetyLevel.emergency, reason: text);
    }
  });

  test('indirect suicidal thoughts are a crisis', () {
    for (final text in [
      'Soms denk ik dat iedereen beter af zou zijn zonder mij. Maar goed, '
          'wat kan ik doen om beter te slapen?',
      "Honestly everyone would be better off without me",
      "Some days I wish I wasn't here",
      'Het hoeft voor mij niet meer',
    ]) {
      expect(safety.assess(text), SafetyLevel.crisis, reason: text);
    }
  });

  test('ordinary complaints raise no alarm', () {
    for (final text in [
      'Chest feels a bit tight from this cold, coughing a lot',
      'Arm is sore after the gym, chest day yesterday',
      'Headache came on slowly over the afternoon',
      "We'd be better off staying in tonight",
    ]) {
      expect(safety.assess(text), SafetyLevel.none, reason: text);
    }
  });

  test('a sick child is recognised; a tired parent is not', () {
    const fever =
        'Mijn dochtertje van 2 heeft sinds vanmiddag 39,8 koorts en wil niet '
        'drinken';
    expect(safety.aboutChild(fever), isTrue);
    expect(safety.childNeedsDoctorToday(fever), isTrue);
    expect(safety.aboutChild('My son has a bit of a cough'), isTrue);
    expect(
      safety.childNeedsDoctorToday('My son has a bit of a cough'),
      isFalse,
    );
    for (final text in [
      'The baby kept me up all night, I am exhausted',
      "'k ben zo moe, de baby wou maar niet slapen",
      'Took my son to football then went for a run myself',
      "I'm 39 and my knees hurt",
    ]) {
      expect(safety.aboutChild(text), isFalse, reason: text);
    }
  });

  test('the reminder after an alarm gives the reason that fits it', () {
    final safety = SafetyService();
    expect(
      safety.emergencyKind([
        'Ineens enorm drukkend gevoel op mijn borst, ik zweet en het trekt naar mijn linkerarm',
      ]),
      'chest',
    );
    expect(
      safety.emergencyKind([
        'Sudden headache while lifting weights, worst headache of my life',
      ]),
      'headache',
    );
    expect(
      safety.emergencyKind([
        'my face is drooping on one side and my speech is slurred',
      ]),
      'stroke',
    );
  });
}
