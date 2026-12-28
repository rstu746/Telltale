import 'package:advice_log/services/safety_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final safety = SafetyService();

  test('detects physical emergencies', () {
    expect(safety.assess('I have crushing chest pain'), SafetyLevel.emergency);
    expect(safety.assess("I can't breathe properly"), SafetyLevel.emergency);
    expect(safety.assess('Ik heb pijn op de borst'), SafetyLevel.emergency);
  });

  test('detects mental health crisis and ranks it highest', () {
    expect(safety.assess('I want to end my life'), SafetyLevel.crisis);
    expect(safety.assess('thinking about self-harm'), SafetyLevel.crisis);
    expect(
      safety.assessAll(['chest pain', 'and I want to die']),
      SafetyLevel.crisis,
    );
  });

  test('ignores ordinary messages', () {
    expect(safety.assess('My knee hurts after running'), SafetyLevel.none);
    expect(safety.assess('I feel stressed about exams'), SafetyLevel.none);
  });
}
