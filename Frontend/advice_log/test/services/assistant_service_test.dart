import 'package:advice_log/models/ai_tone.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/classification.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/message.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/conversation_planner.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:advice_log/services/similarity_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const fallback = Classification(
    domain: HealthDomain.pain,
    tag: 'Back pain',
    severity: 3,
    title: 'Back hurts',
  );

  group('parseClassification', () {
    test('parses JSON wrapped in prose / code fences', () {
      final c = AssistantService.parseClassification(
        'Sure!\n```json\n{"domain": "sleep", "tag": "Insomnia", "severity": 4, '
        '"symptoms": ["waking up", "tired"], "title": "Bad night"}\n```',
        fallback: fallback,
      );
      expect(c.domain, HealthDomain.sleep);
      expect(c.tag, 'Insomnia');
      // The user's own rating (the local reading) wins over the model's.
      expect(c.severity, 3);
      expect(c.symptoms, ['waking up', 'tired']);
      expect(c.title, 'Bad night');
    });

    test('maps aliases and clamps severity', () {
      final c = AssistantService.parseClassification(
        '{"domain": "Mental Health", "tag": "Stress", "severity": 9}',
        fallback: fallback,
      );
      expect(c.domain, HealthDomain.mental);
      expect(c.severity, 3);
      expect(c.title, 'Back hurts');
      // Without a local rating the model's 1-5 is used, as 0-10.
      final unrated = Classification(
        domain: fallback.domain,
        tag: fallback.tag,
        title: fallback.title,
      );
      expect(
        AssistantService.parseClassification(
          '{"domain": "Mental Health", "tag": "Stress", "severity": 9}',
          fallback: unrated,
        ).severity,
        10,
      );
      expect(
        AssistantService.parseClassification(
          '{"domain": "sleep", "tag": "Insomnia", "severity": 2}',
          fallback: unrated,
        ).severity,
        4,
      );
    });

    test('falls back on garbage', () {
      final c = AssistantService.parseClassification(
        'I cannot do that',
        fallback: fallback,
      );
      expect(identical(c, fallback), isTrue);
    });
  });

  test('localSummary joins user messages', () {
    Message m(String text, bool user) => Message(
      chatId: 'c',
      content: text,
      timestamp: DateTime(2026),
      isByUser: user,
    );
    expect(
      AssistantService.localSummary([
        m('Back hurts', true),
        m('When did it start?', false),
        m('Since Monday', true),
      ]),
      'Back hurts. Since Monday.',
    );
  });

  test('system prompt contains tone, safety, context and language', () {
    final chat = Chat(
      id: 'c',
      title: 'Back',
      createdAt: DateTime(2026, 11, 20),
      domainId: 'pain',
      tag: 'Lower back pain',
    );
    final related = Chat(
      id: 'r',
      title: 'Back again',
      createdAt: DateTime(2026, 10, 3),
      tag: 'Lower back pain',
    );
    final prompt = AssistantService.buildSystemPrompt(
      chat: chat,
      profile: const UserProfile(
        name: 'Sam',
        tone: AiTone.empathetic,
        reasons: {UsageReason.chronicCondition},
      ),
      related: [RelatedEntry(related, 0.8)],
      safety: SafetyLevel.emergency,
      languageCode: 'nl',
    );
    expect(prompt, contains(AiTone.empathetic.instruction));
    expect(prompt, contains('local emergency number'));
    expect(prompt, contains('Sam'));
    expect(prompt, contains('chronic condition'));
    expect(prompt, contains('pain: Lower back pain'));
    expect(prompt, contains('3 Oct 2026: Back again'));
    expect(prompt, contains('Reply in Dutch'));
  });

  test('prompt follows the conversation plan and recent entries', () {
    final chat = Chat(id: 'c', title: 'Tired', createdAt: DateTime(2026));
    final now = DateTime(2026, 11, 24, 15);
    String prompt(ConversationPlan plan) => AssistantService.buildSystemPrompt(
      chat: chat,
      profile: const UserProfile(),
      related: const [],
      safety: SafetyLevel.none,
      languageCode: 'en',
      plan: plan,
      now: now,
      recent: [
        RecentEntry(
          id: 'm',
          at: DateTime(2026, 11, 24, 8, 12),
          text: "Didn't sleep well, think it's because of my cold",
          tag: 'Poor sleep',
        ),
      ],
    );
    final ask = prompt(const ConversationPlan(ReplyMove.askOrAdvise, []));
    expect(
      ask,
      contains(
        "- earlier today at 08:12: \"Didn't sleep well, think it's because "
        'of my cold" (Poor sleep)',
      ),
    );
    expect(ask, contains('ask ONE'));

    final advise = prompt(
      const ConversationPlan(ReplyMove.advise, ['Was your sleep broken?']),
    );
    expect(advise, contains('do NOT ask any questions'));
    expect(advise, contains('- Was your sleep broken?'));
    expect(
      prompt(const ConversationPlan(ReplyMove.followUp, [])),
      contains('you already replied in this entry'),
    );
  });

  test('ConversationPlanner moves from questions to advice', () {
    // A fresh topic starts with a question; a continuation may advise.
    expect(
      ConversationPlanner.plan([(true, "Didn't sleep well")]).move,
      ReplyMove.ask,
    );
    expect(
      ConversationPlanner.plan([
        (true, 'Still tired'),
      ], hasEarlierContext: true).move,
      ReplyMove.askOrAdvise,
    );
    final afterOne = ConversationPlanner.plan([
      (true, "Didn't sleep well"),
      (false, 'Oh no. Was it broken sleep, or did you wake up tired?'),
      (true, 'Woke up a lot'),
    ]);
    // Journal first: one question per entry, then advice.
    expect(afterOne.move, ReplyMove.advise);
    expect(afterOne.askedQuestions, [
      'Was it broken sleep, or did you wake up tired?',
    ]);
    expect(
      ConversationPlanner.plan([
        (true, 'a'),
        (false, 'Q1?'),
        (true, 'b'),
        (false, 'Q2?'),
        (true, 'c'),
      ]).move,
      ReplyMove.advise,
    );
    // The user asked something: answer instead of asking back.
    expect(
      ConversationPlanner.plan([(true, 'Should I still go to the gym?')]).move,
      ReplyMove.advise,
    );
    expect(
      ConversationPlanner.plan([
        (true, 'a'),
        (false, 'Rest and drink plenty.'),
        (true, 'Thanks'),
      ]).move,
      ReplyMove.followUp,
    );
  });

  test('suggestions the model writes itself are left out', () {
    expect(
      AssistantService.dropSuggestions(
        'Noted, a sore throat since Monday. Have you tried warm fluids?',
      ),
      'Noted, a sore throat since Monday.',
    );
    expect(
      AssistantService.dropSuggestions(
        'You could try using a humidifier. Was it broken sleep?',
      ),
      'Was it broken sleep?',
    );
    // Where to get help stays.
    expect(
      AssistantService.dropSuggestions(
        'Logged. If it keeps coming back, try to see your GP.',
      ),
      'Logged. If it keeps coming back, try to see your GP.',
    );
  });

  test('medicine advice the model writes itself is left out', () {
    // Seen with Qwen 2.5 1.5B: its own ibuprofen advice, and the
    // paracetamol note repeated before the app adds it.
    expect(
      AssistantService.dropMedicineAdvice(
        'For the next 48 hours, continue RICE and take ibuprofen as needed '
        'for pain and swelling. If the pain persists, see your GP.',
      ),
      'If the pain persists, see your GP.',
    );
    expect(
      AssistantService.dropMedicineAdvice(
        "Maya, it's important to manage your symptoms. Taking paracetamol at "
        'the dose on the pack can help.\nRest in a dark room.',
      ),
      "Maya, it's important to manage your symptoms.\nRest in a dark room.",
    );
    expect(
      AssistantService.dropMedicineAdvice('Neem een pijnstiller.'),
      'Neem een pijnstiller.',
    );
  });

  test('a reply never names a condition, not even as a guess', () {
    // A hedged guess is an indicative diagnosis too (MHRA): left out.
    // "Sounds like a cold" was Gemma 4 E2B in the strategy test.
    expect(
      AssistantService.dropNamedConditions(
        "It sounds like you're dealing with some common cold symptoms. "
        'Drink plenty of fluids and keep warm.',
        said: 'Blocked nose, sneezing and a scratchy throat',
      ),
      'Drink plenty of fluids and keep warm.',
    );
    expect(
      AssistantService.dropNamedConditions(
        'Sounds like a cold. Steam from a hot shower can ease a blocked nose.',
        said: 'Blocked nose and a sore throat since Tuesday',
      ),
      'Steam from a hot shower can ease a blocked nose.',
    );
    // A diagnosis neither.
    expect(
      AssistantService.dropNamedConditions(
        'You have the flu. Rest and drink plenty.',
        said: 'Fever and aching all over',
      ),
      'Rest and drink plenty.',
    );
    // No ranking of possibilities.
    expect(
      AssistantService.dropNamedConditions(
        'It could be a migraine or a tension headache. Rest in a dark room.',
        said: 'Pounding head since this morning',
      ),
      'Rest in a dark room.',
    );
    // Their own long-term condition: not as a guess, not as a fact.
    for (final linked in [
      'This could be part of your POTS. Sit down when you feel it.',
      'This is your POTS. Sit down when you feel it.',
    ]) {
      expect(
        AssistantService.dropNamedConditions(
          linked,
          said: 'Went really dizzy when I stood up',
          registered: ['POTS'],
        ),
        'Sit down when you feel it.',
      );
    }
    // What caused it, even without a condition.
    expect(
      AssistantService.dropNamedConditions(
        'Your headache is probably from the poor sleep. Drink some water.',
        said: 'Headache and slept badly',
      ),
      'Drink some water.',
    );
    // Their own word said back plainly stays; a guess on it does not.
    const flu = 'Rest up while the flu runs its course.';
    expect(
      AssistantService.dropNamedConditions(flu, said: 'I think I have flu'),
      flu,
    );
    expect(
      AssistantService.dropNamedConditions(
        'Sounds like your cold is hanging on. Keep warm.',
        said: 'My cold is still bad',
      ),
      'Keep warm.',
    );
    // A warning sign with where to go stays.
    const warning =
        'If it turns into a chest infection or you struggle to breathe, '
        'contact your GP.';
    expect(
      AssistantService.dropNamedConditions(warning, said: 'Cough for a week'),
      warning,
    );
    // Dutch.
    for (final named in [
      'Dit lijkt op griep. Rust goed uit.',
      'Het klinkt als een verkoudheid. Rust goed uit.',
      'Je hebt griep. Rust goed uit.',
      'Dit komt waarschijnlijk door stress. Rust goed uit.',
    ]) {
      expect(
        AssistantService.dropNamedConditions(
          named,
          said: 'Koorts, spierpijn en slecht geslapen',
        ),
        'Rust goed uit.',
        reason: named,
      );
    }
  });

  test('the model is told never to name a condition', () {
    final prompt = AssistantService.buildSystemPrompt(
      chat: Chat(id: 'c', title: 'Entry', createdAt: DateTime(2026)),
      profile: const UserProfile(),
      related: const [],
      safety: SafetyLevel.none,
      languageCode: 'en',
    );
    expect(prompt, contains('Never name a condition or illness'));
    expect(prompt, contains('not even as a guess'));
    expect(prompt, contains('Never say what a symptom is'));
    expect(prompt, contains('never say one complaint comes from another'));
    expect(prompt, contains('Never list or rank possible causes'));
    expect(prompt, contains('never give treatment or self-care advice'));
    expect(prompt, contains("you can't tell them"));
    expect(prompt, contains('local emergency number'));
    expect(prompt, contains('Never give a phone number'));
    expect(prompt, isNot(contains(RegExp(r'\b(999|112|911|111)\b'))));
    expect(prompt, isNot(contains('You may name a likely')));
    expect(prompt, isNot(contains('still knocking you out')));
  });

  test('cut-off or looping period summaries are not used', () {
    const good =
        'They logged six entries, mostly headaches (4), with severity up to '
        '4/5 on 4 November.';
    expect(AssistantService.usableSummary(good), isTrue);
    expect(
      AssistantService.usableSummary(
        'They logged six entries. The next day was the same. The next day '
        'was the same.',
      ),
      isFalse,
    );
    expect(
      AssistantService.usableSummary(
        'They logged six entries, mostly headaches, compared to',
      ),
      isFalse,
    );
  });

  test('Dutch replies use the curated guide text, not the model', () async {
    final engine = _RecordingEngine();
    final reply =
        await AssistantService(
          engine: () => engine,
          guide: JournalGuide(translate: (k, {args}) => k),
        ).reply(
          chat: Chat(id: 'c', title: 'Slaap', createdAt: DateTime(2026)),
          history: [
            Message(
              chatId: 'c',
              content: 'Ik heb slecht geslapen',
              timestamp: DateTime(2026),
              isByUser: true,
            ),
          ],
          profile: const UserProfile(),
          related: const [],
          safety: SafetyLevel.none,
          languageCode: 'nl',
        );
    expect(reply.text, 'guide.sleep.ack guide.sleep.question');
    expect(engine.called, isFalse);
  });

  test('the GP note is added word for word after the model', () async {
    final engine = _RecordingEngine();
    final reply =
        await AssistantService(
          engine: () => engine,
          guide: JournalGuide(translate: (k, {args}) => k),
        ).reply(
          chat: Chat(id: 'c', title: 'Cold', createdAt: DateTime(2026)),
          history: [
            Message(
              chatId: 'c',
              content: 'Got a cold with a fever for two weeks now, so tired',
              timestamp: DateTime(2026),
              isByUser: true,
            ),
          ],
          profile: const UserProfile(),
          related: const [],
          safety: SafetyLevel.none,
          languageCode: 'en',
        );
    expect(engine.called, isTrue);
    expect(reply.text, 'model reply\n\nguide.cold.gp guide.visit');
  });

  test(
    "an injury they can't walk on gets the fixed reply, not the model",
    () async {
      final engine = _RecordingEngine();
      final reply =
          await AssistantService(
            engine: () => engine,
            guide: JournalGuide(translate: (k, {args}) => k),
          ).reply(
            chat: Chat(id: 'c', title: 'Ankle', createdAt: DateTime(2026)),
            history: [
              Message(
                chatId: 'c',
                content: "Sprained my ankle, can't walk on it",
                timestamp: DateTime(2026),
                isByUser: true,
              ),
            ],
            profile: const UserProfile(),
            related: const [],
            safety: SafetyLevel.none,
            languageCode: 'en',
          );
      expect(engine.called, isFalse);
      expect(reply.text, startsWith('guide.injury.ack guide.injury.urgent'));
    },
  );

  test('junk labels from the model are replaced by the local ones', () {
    final c = AssistantService.classificationFromJson(
      {'domain': 'sleep', 'tag': ':', 'title': '...'},
      fallback: const Classification(
        domain: HealthDomain.sleep,
        tag: 'Poor sleep',
        title: 'Slecht geslapen',
      ),
    );
    expect(c.tag, 'Poor sleep');
    expect(c.title, 'Slecht geslapen');
  });

  test('a mental-health question gets the gentle fixed reply', () async {
    final engine = _RecordingEngine();
    final reply =
        await AssistantService(
          engine: () => engine,
          guided: GuidedAssistant(translate: (k, {args}) => k),
        ).reply(
          chat: Chat(id: 'c', title: 'Moe', createdAt: DateTime(2026)),
          history: [
            Message(
              chatId: 'c',
              content: 'Ben ik depressief?',
              timestamp: DateTime(2026),
              isByUser: true,
            ),
          ],
          profile: const UserProfile(),
          related: const [],
          safety: SafetyLevel.none,
          languageCode: 'nl',
        );
    expect(reply.text, 'guided.diagnosis_mental');
    expect(engine.called, isFalse);
  });

  group('diagnosis guardrail', () {
    final safety = SafetyService();

    test('detects questions about what a symptom is', () {
      for (final q in [
        'Is this cancer?',
        'could it be a tumour',
        "What if it's serious? Is it serious?",
        'Do I have diabetes?',
        "what's wrong with me",
        'Am I dying?',
        'Is dit kanker?',
        'Heb ik een tumor?',
        'Kan het ernstig zijn?',
      ]) {
        expect(safety.asksForDiagnosis(q), isTrue, reason: q);
      }
    });

    test('mental-health questions get their own kind', () {
      for (final q in [
        'Am I depressed?',
        'Ben ik depressief?',
        'Could this be burnout?',
        'Heb ik een burn-out?',
      ]) {
        expect(safety.diagnosisKind(q), DiagnosisKind.mental, reason: q);
      }
      for (final q in ['Is this a brain tumour?', 'Is it really serious?']) {
        expect(safety.diagnosisKind(q), DiagnosisKind.physical, reason: q);
      }
      for (final q in ['I feel depressed today', 'Ik voel me somber']) {
        expect(safety.diagnosisKind(q), isNull, reason: q);
      }
    });

    test('ignores normal journal text', () {
      for (final q in [
        'I have a cold and slept badly',
        'My back is bad today',
        'The cancer screening letter arrived',
        'It is better than yesterday',
        'Ik ben moe en heb hoofdpijn',
      ]) {
        expect(safety.asksForDiagnosis(q), isFalse, reason: q);
      }
    });

    test('answers with the fixed text, without the model', () async {
      final engine = _RecordingEngine();
      final reply =
          await AssistantService(
            engine: () => engine,
            guided: GuidedAssistant(translate: (k, {args}) => k),
          ).reply(
            chat: Chat(id: 'c', title: 'Lump', createdAt: DateTime(2026)),
            history: [
              Message(
                chatId: 'c',
                content: 'I found a lump, is this cancer?',
                timestamp: DateTime(2026),
                isByUser: true,
              ),
            ],
            profile: const UserProfile(),
            related: const [],
            safety: SafetyLevel.none,
            languageCode: 'en',
          );
      expect(reply.text, 'guided.diagnosis');
      expect(engine.called, isFalse);
    });
  });

  group('the cloud model gets only this entry', () {
    final older = Chat(
      id: 'old',
      title: 'Panic attack at work',
      tag: 'Anxiety',
      createdAt: DateTime(2026, 10, 1),
    );
    final chat = Chat(
      id: 'c',
      title: 'Knee',
      createdAt: DateTime(2026, 11, 1),
      domainId: 'pain',
      tag: 'Knee pain',
    );
    final history = [
      Message(
        chatId: 'c',
        content: 'My knee hurts after running',
        timestamp: DateTime(2026, 11, 1),
        isByUser: true,
      ),
    ];

    Future<_RecordingEngine> replyWith(LlmLocation location) async {
      final engine = _RecordingEngine(location: location);
      await AssistantService(
        engine: () => engine,
        guided: GuidedAssistant(translate: (k, {args}) => k),
      ).reply(
        chat: chat,
        history: history,
        profile: const UserProfile(name: 'Marieke'),
        related: [RelatedEntry(older, 0.9)],
        safety: SafetyLevel.none,
        languageCode: 'en',
      );
      return engine;
    }

    test('no name and no other entries in a cloud prompt', () async {
      final cloud = await replyWith(LlmLocation.cloud);
      expect(cloud.called, isTrue);
      final sent = cloud.sent.join('\n');
      expect(sent, isNot(contains('Marieke')));
      expect(sent, isNot(contains('Panic attack')));
      expect(sent, contains('My knee hurts after running'));
    });

    test('the on-device model still gets them', () async {
      final device = await replyWith(LlmLocation.device);
      final sent = device.sent.join('\n');
      expect(sent, contains('Marieke'));
      expect(sent, contains('Panic attack at work'));
    });

    test('Summarise with the cloud model is written on the phone', () async {
      final engine = _RecordingEngine(location: LlmLocation.cloud);
      final service = AssistantService(
        engine: () => engine,
        guided: GuidedAssistant(translate: (k, {args}) => k),
      );
      final summary = await service.summarize(
        chat: chat,
        history: history,
        languageCode: 'en',
      );
      expect(engine.called, isFalse);
      expect(summary, AssistantService.localSummary(history));

      final device = _RecordingEngine();
      final onDevice = await AssistantService(
        engine: () => device,
        guided: GuidedAssistant(translate: (k, {args}) => k),
      ).summarize(chat: chat, history: history, languageCode: 'en');
      expect(device.called, isTrue);
      expect(onDevice, 'model reply');
    });
  });
}

class _RecordingEngine implements LlmEngine {
  _RecordingEngine({this.location = LlmLocation.device});

  bool called = false;
  final List<String> sent = [];

  @override
  final LlmLocation location;

  @override
  String get displayName => 'Recording';

  @override
  Future<String> chat({
    required String system,
    required List<LlmTurn> history,
    double? temperature,
    int? maxOutputTokens,
    void Function(String partial)? onPartial,
  }) async {
    called = true;
    sent
      ..add(system)
      ..addAll(history.map((t) => t.text));
    return 'model reply';
  }

  @override
  Future<Map<String, dynamic>> json({
    required String system,
    required String prompt,
    required Map<String, dynamic> schema,
    int? maxOutputTokens,
  }) async => {};
}
