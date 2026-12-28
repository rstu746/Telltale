import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/message.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:flutter_test/flutter_test.dart';

String _t(String key, {Map<String, String>? args}) => key;

class _Engine implements LlmEngine {
  _Engine({this.fail = false, this.reply = 'model reply'});

  final bool fail;
  final String reply;

  @override
  LlmLocation get location => LlmLocation.device;

  @override
  String get displayName => 'Test';

  @override
  Future<String> chat({
    required String system,
    required List<LlmTurn> history,
    double? temperature,
    int? maxOutputTokens,
    void Function(String partial)? onPartial,
  }) async {
    if (fail) throw const LlmException('no model');
    return reply;
  }

  @override
  Future<Map<String, dynamic>> json({
    required String system,
    required String prompt,
    required Map<String, dynamic> schema,
    int? maxOutputTokens,
  }) async => {};
}

/// Which reply step answers which message.
void main() {
  AssistantService service({LlmEngine? engine}) => AssistantService(
    engine: () => engine,
    guided: GuidedAssistant(translate: _t),
    guide: JournalGuide(translate: _t),
    answers: () async =>
        AnswerLibrary.fromJson(File(AnswerLibrary.asset).readAsStringSync()),
  );

  /// The step that answers [said] (user and app messages, alternating from
  /// the user), in [chat] if given.
  Future<String> stepFor(
    List<String> said, {
    Chat? chat,
    LlmEngine? engine,
    SafetyLevel safety = SafetyLevel.none,
    String languageCode = 'en',
  }) async {
    final c =
        chat ?? Chat(id: 'c', title: 'Entry', createdAt: DateTime(2026, 12));
    final history = [
      for (final (i, text) in said.indexed)
        Message(
          chatId: c.id,
          content: text,
          timestamp: DateTime(2026, 12, 1, 9, i),
          isByUser: i.isEven,
        ),
    ];
    final r = await service(engine: engine).replyFor(
      ReplyInput(
        chat: c,
        history: history,
        profile: const UserProfile(),
        related: const [],
        safety: safety,
        languageCode: languageCode,
      ),
    );
    return r.step;
  }

  test('the steps are tried in this order', () {
    expect(service().replySteps, [
      'urgent',
      'earlier_alarm',
      'child',
      'numbness_today',
      'back_red_flag',
      'rectal_blood',
      'off_topic',
      'hello',
      'thanks',
      'good_day',
      'diagnosis',
      'plan_guide',
      'guide_urgent',
      'cannot_say',
      'app_answer',
      'unanswered',
      'curated_dutch',
      'model',
      'guide',
      'guided',
    ]);
  });

  group('a first reply without a complaint asks what is bothering them', () {
    Future<String> replyTo(String said, Chat chat) async {
      final r = await service().replyFor(
        ReplyInput(
          chat: chat,
          history: [
            Message(
              chatId: chat.id,
              content: said,
              timestamp: DateTime(2026, 12, 1, 9),
              isByUser: true,
            ),
          ],
          profile: const UserProfile(),
          related: const [],
          safety: SafetyLevel.none,
          languageCode: 'en',
        ),
      );
      return r.reply.text;
    }

    Chat entry(String domain, String tag) => Chat(
      id: 'c',
      title: 'Entry',
      createdAt: DateTime(2026, 12),
      domainId: domain,
      tag: tag,
    );

    test('no complaint yet: what is bothering them', () async {
      final text = await replyTo(
        'Great session at the gym yesterday, new squat PR',
        entry('fitness', 'Strength training'),
      );
      expect(text, startsWith('guided.training.'));
      expect(text, endsWith('guided.check_in'));
    });

    test(
      'the generic fallback asks it instead of "when did it start?"',
      () async {
        String t(String key, {Map<String, String>? args}) =>
            key.startsWith('guided.symptom.')
            ? 'When did this start?'
            : key.startsWith('guided.thanks_name')
            ? 'Noted.'
            : key;
        final r =
            await AssistantService(
              engine: () => null,
              guided: GuidedAssistant(translate: t),
              guide: JournalGuide(translate: t),
            ).replyFor(
              ReplyInput(
                chat: entry('general', 'General Health'),
                history: [
                  Message(
                    chatId: 'c',
                    content: 'Felt shaky and sweaty before lunch',
                    timestamp: DateTime(2026, 12, 1, 9),
                    isByUser: true,
                  ),
                ],
                profile: const UserProfile(),
                related: const [],
                safety: SafetyLevel.none,
                languageCode: 'en',
              ),
            );
        expect(r.step, 'guided');
        expect(r.reply.text, isNot(contains('When did this start')));
        expect(r.reply.text, endsWith('guided.check_in'));
      },
    );

    test("the model's own question makes way for it too", () async {
      final r =
          await AssistantService(
            engine: () => _Engine(
              reply:
                  'That sounds unpleasant. Was the floor too cold?\n\nRest a bit.',
            ),
            guided: GuidedAssistant(translate: _t),
            guide: JournalGuide(translate: _t),
          ).replyFor(
            ReplyInput(
              chat: entry('general', 'General Health'),
              history: [
                Message(
                  chatId: 'c',
                  content: 'Had to sit on the floor in the shower',
                  timestamp: DateTime(2026, 12, 1, 9),
                  isByUser: true,
                ),
              ],
              profile: const UserProfile(),
              related: const [],
              safety: SafetyLevel.none,
              languageCode: 'en',
            ),
          );
      expect(r.step, 'model');
      expect(
        r.reply.text,
        'That sounds unpleasant. Rest a bit.\n\nguided.check_in',
      );
    });

    test('a clear complaint or a question: no check-in', () async {
      expect(
        await replyTo(
          'Sore throat since this morning',
          entry('respiratory', 'Sore throat'),
        ),
        isNot(contains('check_in')),
      );
      expect(
        await replyTo(
          'Is it ok to go to the gym with a cold?',
          entry('fitness', 'Gym'),
        ),
        isNot(contains('check_in')),
      );
    });
  });

  test('urgent help comes first, whatever was said', () async {
    expect(
      await stepFor([
        'Crushing chest pain spreading to my arm',
      ], safety: SafetyLevel.emergency),
      'urgent',
    );
  });

  test('after an alarm in the entry, the advice is repeated', () async {
    expect(
      await stepFor([
        'Crushing chest pain spreading to my arm',
        'Call 999.',
        'It is easing now, probably stress',
      ]),
      'earlier_alarm',
    );
  });

  test('a child gets the child reply', () async {
    expect(
      await stepFor(['My 4 year old daughter has had a fever since today']),
      'child',
    );
  });

  test('new one-sided numbness gets the GP-today reply', () async {
    expect(
      await stepFor([
        'My right hand went numb for 15 minutes, never had that before',
      ]),
      'numbness_today',
    );
  });

  test('back pain with a leg getting weaker gets the GP-today reply', () async {
    expect(
      await stepFor(['Lower back pain and my leg is getting weaker']),
      'back_red_flag',
    );
  });

  test('small talk and off-topic requests', () async {
    expect(await stepFor(['Give me a tiramisu recipe']), 'off_topic');
    expect(await stepFor(['hello?']), 'hello');
    expect(await stepFor(['thanks']), 'thanks');
  });

  test('a known complaint gets the guide, worded by a model if any', () async {
    const said = ['My lower back hurts'];
    expect(await stepFor(said), 'guide');
    expect(await stepFor(said, engine: _Engine()), 'model');
    // A model that fails leaves it to the guide.
    expect(await stepFor(said, engine: _Engine(fail: true)), 'guide');
  });

  test('Dutch on the phone model is the curated text', () async {
    expect(
      await stepFor(
        ['Mijn onderrug doet pijn'],
        engine: _Engine(),
        languageCode: 'nl',
      ),
      'curated_dutch',
    );
  });

  test('a medicine question is never answered', () async {
    expect(
      await stepFor(['Can I take ibuprofen with my blood pressure tablets?']),
      'unanswered',
    );
    expect(await stepFor(['Can anyone else see this?']), 'app_answer');
  });

  test('"what is it?" is never answered with a guess', () async {
    expect(
      await stepFor(['I have a lump in my neck, is it cancer?']),
      'diagnosis',
    );
  });

  test('nothing known still gets the guided reply', () async {
    expect(await stepFor(['Hmm']), 'guided');
  });
}
