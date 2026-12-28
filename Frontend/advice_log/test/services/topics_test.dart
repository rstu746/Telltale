import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/insights_calculator.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';

String _t(String key, {Map<String, String>? args}) {
  var text = key;
  args?.forEach((k, v) => text = '$text $v');
  return text;
}

class _JsonEngine implements LlmEngine {
  _JsonEngine(this.result);

  final Map<String, dynamic> result;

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
  }) async => 'ok';

  @override
  Future<Map<String, dynamic>> json({
    required String system,
    required String prompt,
    required Map<String, dynamic> schema,
    int? maxOutputTokens,
  }) async => result;
}

void main() {
  setUpAll(() => initializeDateFormatting('en'));

  test(
    'every topic named in the entry is tagged, the main one first',
    () async {
      final c = await AssistantService(
        engine: () => null,
      ).classify("Got a cold and I couldn't sleep at all, kept waking up");
      expect(
        {c.domain, for (final t in c.others) t.domain},
        {HealthDomain.respiratory, HealthDomain.sleep},
      );
    },
  );

  test('an activity is not an extra topic next to an injury', () async {
    final c = await AssistantService(
      engine: () => null,
    ).classify('Rolled my ankle while running, it is swollen');
    expect(c.domain, HealthDomain.injury);
    expect(
      c.others.map((t) => t.domain),
      isNot(contains(HealthDomain.fitness)),
    );
  });

  test(
    'a medicine taken is a topic; pain is not extra next to an injury',
    () async {
      final c = await AssistantService(engine: () => null).classify(
        'Pols verstuikt bij het klimmen, dik en blauw. Ibuprofen genomen.',
      );
      expect(c.domain, HealthDomain.injury);
      expect(c.others.map((t) => t.domain), [HealthDomain.medication]);
      final tired = await AssistantService(
        engine: () => null,
      ).classify('Sore throat and sniffles, and I am absolutely shattered');
      expect(
        {tired.domain, for (final t in tired.others) t.domain},
        {HealthDomain.respiratory, HealthDomain.sleep},
      );
    },
  );

  test("the model's other topics are kept, without duplicates", () async {
    final c = await AssistantService(
      engine: () => _JsonEngine({
        'title': 'Migraine and nausea',
        'tag': 'Migraine',
        'symptoms': ['throbbing'],
        'domain': 'headache',
        'other_topics': [
          {'tag': 'Nausea', 'domain': 'digestive'},
          {'tag': 'Headache', 'domain': 'headache'},
          {'tag': ':', 'domain': 'sleep'},
        ],
      }),
    ).classify('Migraine again and I feel sick');
    expect(c.domain, HealthDomain.headache);
    expect(c.others, [const Topic(HealthDomain.digestive, 'Nausea')]);
  });

  group('stored entries', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('healthlog_topics');
      await Database.initForTesting(dir.path);
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    test(
      'a logged entry keeps its topics, and later messages add new ones',
      () async {
        final repo = ChatRepository(
          AssistantService(
            engine: () => null,
            guided: GuidedAssistant(translate: _t),
          ),
          SettingsRepository(),
        );
        final first = await repo.sendMessage(
          content: 'Bad headache since this morning',
          languageCode: 'en',
        );
        var chat = first.chat.chat;
        expect(chat.domain, HealthDomain.headache);
        expect(chat.otherTopics, isEmpty);
        final second = await repo.sendMessage(
          chatId: chat.id,
          content: 'And my stomach is upset now too',
          languageCode: 'en',
        );
        chat = second.chat.chat;
        expect(chat.domains, [HealthDomain.headache, HealthDomain.digestive]);

        // What the user sets stays as it is.
        final edited = await repo.confirmClassification(
          chat.id,
          domain: HealthDomain.headache,
          tag: 'Migraine',
          others: const [
            Topic(HealthDomain.digestive, 'Nausea'),
            Topic(HealthDomain.sleep, ''),
          ],
        );
        expect(edited.chat.otherTopics, const [
          Topic(HealthDomain.digestive, 'Nausea'),
          Topic(HealthDomain.sleep, ''),
        ]);
        final later = await repo.sendMessage(
          chatId: chat.id,
          content: 'Feeling stressed about it too',
          languageCode: 'en',
        );
        expect(later.chat.chat.domains, edited.chat.domains);
      },
    );
  });

  test('insights and the report count an entry under each topic', () {
    final now = DateTime(2026, 11, 26, 12);
    final chats = [
      Chat(
        id: 'a',
        title: 'Cold and bad night',
        createdAt: now,
        domainId: 'respiratory',
        tag: 'Common cold',
        otherDomainIds: const ['sleep'],
        otherTags: const ['Poor sleep'],
      ),
      Chat(
        id: 'b',
        title: 'Slept badly',
        createdAt: now,
        domainId: 'sleep',
        tag: 'Poor sleep',
      ),
    ];
    final data = InsightsCalculator.calculate(
      chats: chats,
      checkIns: const [],
      periodDays: 7,
      now: now,
    );
    expect(
      {for (final e in data.domainCounts) e.key: e.value},
      // Logs per category: both entries are about sleep.
      {HealthDomain.sleep: 2, HealthDomain.respiratory: 1},
    );

    final report = ReportBuilder(translate: _t, locale: 'en').build(
      chats: chats,
      checkIns: const [],
      options: ReportOptions(
        from: DateTime(2026, 11, 20),
        to: now,
        domains: const {HealthDomain.sleep},
      ),
      fallbackSummaries: const {},
      generatedAt: now,
    );
    // Filtering on sleep includes the cold entry that also spoiled sleep.
    expect(report, matches(RegExp(r'\nCommon cold +1 ')));
    // Under the one name every screen uses for sleep complaints.
    expect(report, matches(RegExp(r'\ncomplaints.names.sleep +1 ')));
  });
}
