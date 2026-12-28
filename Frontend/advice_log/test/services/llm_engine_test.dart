import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/message.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/llm/on_device_llm_engine.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Engine double that records what it was asked.
class FakeEngine implements LlmEngine {
  FakeEngine({this.fail = false, this.jsonReply});

  final bool fail;
  final Map<String, dynamic>? jsonReply;
  String? lastSystem;
  List<LlmTurn>? lastHistory;
  Map<String, dynamic>? lastSchema;

  @override
  LlmLocation get location => LlmLocation.device;

  @override
  String get displayName => 'Fake';

  @override
  Future<String> chat({
    required String system,
    required List<LlmTurn> history,
    double? temperature,
    int? maxOutputTokens,
    void Function(String partial)? onPartial,
  }) async {
    if (fail) throw const LlmException('boom');
    lastSystem = system;
    lastHistory = history;
    onPartial?.call('When');
    onPartial?.call('When did it start?');
    return 'When did it start?';
  }

  @override
  Future<Map<String, dynamic>> json({
    required String system,
    required String prompt,
    required Map<String, dynamic> schema,
    int? maxOutputTokens,
  }) async {
    if (fail) throw const LlmException('boom');
    lastSchema = schema;
    return jsonReply ?? {};
  }
}

String _t(String key, {Map<String, String>? args}) => key;

Message _m(String text, bool user) => Message(
  chatId: 'c',
  content: text,
  timestamp: DateTime(2026),
  isByUser: user,
);

void main() {
  final chat = Chat(
    id: 'c',
    title: 'Knee',
    createdAt: DateTime(2026),
    domainId: 'pain',
    tag: 'Knee pain',
  );

  group('AssistantService with an engine', () {
    test('classifies through the engine with a constrained schema', () async {
      final engine = FakeEngine(
        jsonReply: {
          'domain': 'injury',
          'tag': 'Sprained ankle',
          'severity': 4,
          'symptoms': ['swelling'],
          'title': 'Twisted ankle',
        },
      );
      final service = AssistantService(engine: () => engine);
      final c = await service.classify('I twisted my ankle playing football');

      expect(c.domain, HealthDomain.injury);
      expect(c.tag, 'Sprained ankle');
      // A model's severity guess is not used; only what the user says.
      expect(c.severity, isNull);
      expect(
        (await service.classify('Twisted my ankle, about 7/10')).severity,
        7,
      );
      expect(c.title, 'Twisted ankle');
      final domainEnum =
          (engine.lastSchema!['properties'] as Map)['domain']['enum'] as List;
      expect(domainEnum, containsAll(['pain', 'sleep', 'mental']));
    });

    test('keeps the keyword domain when the model says "general"', () async {
      final engine = FakeEngine(
        jsonReply: {
          'domain': 'general',
          'tag': 'Heelwege',
          'symptoms': <String>[],
          'title': 'Hoofdpijn en moe',
        },
      );
      final service = AssistantService(engine: () => engine);
      final c = await service.classify(
        'Ik heb al drie dagen hoofdpijn en ben erg moe.',
      );
      expect(c.domain, HealthDomain.headache);
      expect(c.tag, 'Headache');
      expect(c.title, 'Hoofdpijn en moe');
    });

    test('streams the reply and reports where it ran', () async {
      final engine = FakeEngine();
      final service = AssistantService(engine: () => engine);
      final partials = <String>[];
      final reply = await service.reply(
        chat: chat,
        // Outside the curated guide, so the model writes the reply.
        history: [_m('Had a strange day', true)],
        profile: const UserProfile(name: 'Sam'),
        related: const [],
        safety: SafetyLevel.none,
        languageCode: 'nl',
        onPartial: partials.add,
      );

      expect(reply.text, 'When did it start?');
      expect(reply.location, LlmLocation.device);
      expect(partials, ['When', 'When did it start?']);
      expect(engine.lastSystem, contains('Reply in Dutch'));
      expect(engine.lastHistory!.single.text, 'Had a strange day');
    });

    test('falls back to local logic when the model fails', () async {
      final service = AssistantService(
        engine: () => FakeEngine(fail: true),
        guided: GuidedAssistant(translate: _t),
      );
      final c = await service.classify('My lower back hurts');
      expect(c.tag, 'Lower back pain');

      final reply = await service.reply(
        chat: chat,
        history: [_m('My knee hurts', true)],
        profile: const UserProfile(),
        related: const [],
        safety: SafetyLevel.none,
        languageCode: 'en',
      );
      expect(reply.guided, isTrue);
      expect(reply.text, 'guide.pain.ack guide.pain.question');

      final summary = await service.summarize(
        chat: chat,
        history: [_m('Knee hurts', true)],
        languageCode: 'en',
      );
      expect(summary, 'Knee hurts.');
    });

    test('device health data goes to the on-device model only', () async {
      final device = FakeEngine();
      await AssistantService(engine: () => device).reply(
        chat: chat,
        history: [_m('Headache today', true)],
        profile: const UserProfile(),
        related: const [],
        safety: SafetyLevel.none,
        languageCode: 'en',
        healthContext: 'Sleep last night: 4 h 50 min',
      );
      expect(device.lastSystem, contains('Sleep last night: 4 h 50 min'));

      final cloud = _CloudFake();
      await AssistantService(engine: () => cloud).reply(
        chat: chat,
        history: [_m('Headache today', true)],
        profile: const UserProfile(),
        related: const [],
        safety: SafetyLevel.none,
        languageCode: 'en',
        healthContext: 'Sleep last night: 4 h 50 min',
      );
      expect(cloud.lastSystem, isNot(contains('Sleep last night')));
    });

    test('no engine means guided mode', () async {
      final service = AssistantService(engine: () => null);
      expect(service.hasModel, isFalse);
      expect(service.location, isNull);
    });
  });

  group('OnDeviceLlmEngine helpers', () {
    test('fitToWindow keeps the latest turns and starts with the user', () {
      final history = [
        for (var i = 0; i < 40; i++)
          LlmTurn(isUser: i.isEven, text: 'message number $i ' * 20),
        const LlmTurn(isUser: true, text: 'latest question'),
      ];
      final kept = OnDeviceLlmEngine.fitToWindow(
        system: 'system prompt',
        history: history,
        contextTokens: 1024,
        maxOutputTokens: 200,
      );
      expect(kept.length, lessThan(history.length));
      expect(kept.last.text, 'latest question');
      expect(kept.first.isUser, isTrue);
    });

    test('fitToWindow always keeps the last message', () {
      final kept = OnDeviceLlmEngine.fitToWindow(
        system: 's',
        history: [LlmTurn(isUser: true, text: 'x' * 10000)],
        contextTokens: 1024,
        maxOutputTokens: 200,
      );
      expect(kept, hasLength(1));
    });

    test('buildPrompt sends earlier turns as a transcript', () {
      expect(
        OnDeviceLlmEngine.buildPrompt(const [
          LlmTurn(isUser: true, text: 'Only message'),
        ]),
        'Only message',
      );
      final prompt = OnDeviceLlmEngine.buildPrompt(const [
        LlmTurn(isUser: true, text: 'My back hurts'),
        LlmTurn(isUser: false, text: 'Since when?'),
        LlmTurn(isUser: true, text: 'Since yesterday, 6/10'),
      ]);
      expect(prompt, contains('User: My back hurts\nAssistant: Since when?'));
      expect(prompt, contains('The user now says: Since yesterday, 6/10'));
      expect(prompt, isNot(contains('User: Since yesterday')));
    });

    test('cleanReply strips chat-template tokens', () {
      expect(
        OnDeviceLlmEngine.cleanReply('Hello there<end_of_turn>'),
        'Hello there',
      );
      expect(OnDeviceLlmEngine.cleanReply(' Hi <|im_end|>'), 'Hi');
    });
  });
}

class _CloudFake extends FakeEngine {
  @override
  LlmLocation get location => LlmLocation.cloud;
}
