import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:io';

void main() {
  final assistant = AssistantService(
    engine: () => null,
    answers: () async =>
        AnswerLibrary.fromJson(File(AnswerLibrary.asset).readAsStringSync()),
  );

  test('"is that normal?" about something new is not about the entry', () async {
    expect(
      await assistant.answerFor(
        'also tired all day even tho i slept 9 hours. is that normal or should i worry',
        'en',
        context: 'my lower back is bare sore from deadlifts yesterday',
      ),
      isNull,
    );
  });

  test('health statements and questions get no answer', () async {
    for (final (text, lang, context) in [
      ('how long will it last?', 'en', 'lower back pain since monday'),
      ('vrijdag biertjes gedronken en veel gerookt hoest vanochtend', 'nl', ''),
      ('cant sleep, heart going mad at night', 'en', ''),
      ('Kan dat duizelen van de metformine komen?', 'nl', ''),
    ]) {
      expect(
        await assistant.answerFor(text, lang, context: context),
        isNull,
        reason: text,
      );
    }
  });

  test('app questions testers asked get the app\'s own answer', () async {
    for (final (text, id) in [
      (
        'also can you put this week together into something I can read out to the GP on Tuesday',
        'app_doctor_report',
      ),
      (
        'En de CSV-export, is die ook versleuteld of is dat platte tekst?',
        'app_export',
      ),
      (
        'Wat leest de app precies uit Apple Health, en wordt dat ergens gekopieerd?',
        'app_health_data',
      ),
    ]) {
      expect((await assistant.answerFor(text, 'nl'))?.id, id, reason: text);
    }
  });
}
