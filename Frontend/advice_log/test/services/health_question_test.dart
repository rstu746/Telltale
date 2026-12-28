import 'dart:io';

import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Only a real health question is passed to the GP or pharmacist; surprise
/// ("decent day??") and questions about the app are not.
void main() {
  final assistant = AssistantService(
    engine: () => null,
    answers: () async =>
        AnswerLibrary.fromJson(File(AnswerLibrary.asset).readAsStringSync()),
  );

  for (final text in [
    'lower belly and my lower back. can i take more ibuprofen before my shift ends at 4?',
    'happens literally every period. is that a thing or am i just cursed',
    'is this just my ibs or should i be doing something different',
    'Moet ik hiermee naar de huisarts?',
    'Is het normaal dat mijn knie zo lang dik blijft?',
  ]) {
    test('for the GP: $text', () async {
      expect(await assistant.isHealthQuestion(text), isTrue);
    });
  }

  for (final text in [
    'actually a decent day?? no stomach stuff, had rice and chicken, walked to uni, slept like 7 hours',
    'is that even worth logging or are you just gonna say great job',
    'be honest are you an actual ai or just a script that asks the same 3 questions',
    'Wat een dag?! Eindelijk eens lekker geslapen.',
  ]) {
    test('not for the GP: $text', () async {
      expect(await assistant.isHealthQuestion(text), isFalse);
    });
  }
}
