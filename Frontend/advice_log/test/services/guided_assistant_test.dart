import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:flutter_test/flutter_test.dart';

String _t(String key, {Map<String, String>? args}) =>
    args == null ? key : '$key${args.values.join()}';

void main() {
  final guided = GuidedAssistant(translate: _t);

  String reply(
    List<String> previous,
    String userText, {
    HealthDomain domain = HealthDomain.pain,
    SafetyLevel safety = SafetyLevel.none,
    String name = '',
  }) => guided.reply(
    domain: domain,
    previousReplies: previous,
    userText: userText,
    safety: safety,
    name: name,
  );

  test('walks through the questions in order, then finishes', () {
    expect(reply([], 'my knee hurts'), 'guided.added guided.symptom.0');
    expect(
      reply(['guided.added guided.symptom.0'], 'my knee hurts\nnot sure'),
      'guided.symptom.1',
    );
    expect(
      reply([
        'x guided.symptom.0',
        'guided.symptom.1',
        'guided.symptom.2',
      ], 'knee'),
      'guided.symptom.3',
    );
    expect(
      reply([
        'x guided.symptom.0',
        'guided.symptom.1',
        'guided.symptom.2',
        'guided.symptom.3',
      ], 'knee'),
      'guided.done',
    );
  });

  test('skips questions the user already answered', () {
    // Onset and severity are in the first message.
    expect(
      reply([], 'Back pain since yesterday, about 7/10'),
      'guided.added guided.symptom.2',
    );
    // Severity given in a later answer.
    expect(
      reply([
        'guided.added guided.symptom.0',
      ], 'back pain\nSince Monday, about 6/10'),
      'guided.symptom.2',
    );
    expect(
      reply([], 'Ran 5 km this morning', domain: HealthDomain.fitness),
      'guided.added guided.lifestyle.1',
    );
  });

  test('uses domain specific flows and the name', () {
    expect(
      reply([], 'stressed', domain: HealthDomain.mental, name: 'Sam'),
      'guided.thanks_nameSam guided.mental.0',
    );
    expect(
      reply([], 'slept badly', domain: HealthDomain.sleep),
      'guided.added guided.sleep.0',
    );
  });

  test('safety replies take priority', () {
    expect(
      reply([], 'chest pain', safety: SafetyLevel.emergency),
      'guided.emergency',
    );
    expect(
      reply(
        ['a'],
        'x',
        domain: HealthDomain.mental,
        safety: SafetyLevel.crisis,
      ),
      'guided.crisis',
    );
  });
}
