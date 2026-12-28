import 'package:advice_log/services/question_router.dart';
import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/insights_calculator.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/llm/ai_engine_router.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';

/// A chat model that always says the same.
class _Model implements LlmEngine {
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
  }) async => 'Thanks for writing that down.';
  @override
  Future<Map<String, dynamic>> json({
    required String system,
    required String prompt,
    required Map<String, dynamic> schema,
    int? maxOutputTokens,
  }) async => {};
}

String Function(String, {Map<String, String>? args}) _translator(String lang) {
  final data = jsonDecode(
    File('assets/translations/$lang.json').readAsStringSync(),
  );
  return (key, {args}) {
    Object? node = data;
    for (final part in key.split('.')) {
      node = (node as Map)[part];
    }
    var text = node as String;
    args?.forEach((k, v) => text = text.replaceAll('{$k}', v));
    return text;
  };
}

/// Readings typed into journal entries: confirmed in the reply, counted
/// once, in Insights and in the doctor report.
void main() {
  late Directory dir;
  late ChatRepository en;
  late ChatRepository nl;

  ChatRepository repo(String lang) => ChatRepository(
    AssistantService(
      engine: () => null,
      guided: GuidedAssistant(translate: _translator(lang)),
      guide: JournalGuide(translate: _translator(lang)),
      answers: () async =>
          AnswerLibrary.fromJson(File(AnswerLibrary.asset).readAsStringSync()),
    ),
    SettingsRepository(),
  );

  setUpAll(() => initializeDateFormatting());
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_readings');
    await Database.initForTesting(dir.path);
    en = repo('en');
    nl = repo('nl');
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<String> reply(ChatRepository r, String text, String lang) async =>
      (await r.sendMessage(
        content: text,
        languageCode: lang,
      )).chat.messages.last.content;

  test('the reply puts every reading on its own line, with context', () async {
    expect(
      await reply(
        nl,
        'Nuchter glucose vanochtend 7,8 mmol/l. Bloeddruk 148/92, pols 71.',
        'nl',
      ),
      endsWith(
        '\n\nGenoteerd:\n'
        '• glucose 7,8 mmol/l (ochtend, nuchter)\n'
        '• bloeddruk 148/92\n'
        '• pols 71',
      ),
    );
    expect(
      await reply(
        en,
        'Fasting glucose this morning 7.8 mmol/L. Blood pressure 148/92, '
            'pulse 71.',
        'en',
      ),
      // The same numbers as the Dutch entry before it: compared.
      endsWith(
        '\n\nNoted:\n'
        '• glucose 7.8 mmol/L (morning, fasting). The same as your last.\n'
        '• blood pressure 148/92. The same as your last.\n'
        '• pulse 71. The same as your last.',
      ),
    );
    expect(
      await reply(en, 'temp 37.8 on the thermometer, feeling rough', 'en'),
      endsWith('Noted: temperature 37.8 °C'),
    );
    expect(
      await reply(en, 'resting HR 48', 'en'),
      endsWith('Noted: pulse 48. Lower than your last.'),
    );
  });

  test('a vetted answer gets the line too, and so does an entry saved with '
      'a model installed', () async {
    final vetted = await reply(
      nl,
      'Bloeddruk 152/94, pols 68. Kan ik deze getallen later terugzien in '
          'een grafiek?',
      'nl',
    );
    expect(vetted, contains('Inzichten toont ze in een kaart Metingen'));
    expect(vetted, endsWith('Genoteerd:\n• bloeddruk 152/94\n• pols 68'));

    final model = ChatRepository(
      AssistantService(
        engine: () => _Model(),
        guided: GuidedAssistant(translate: _translator('en')),
        guide: JournalGuide(translate: _translator('en')),
      ),
      SettingsRepository(),
    );
    final result = await model.sendMessage(
      content: 'Feeling fine today. BG 5.4 before breakfast.',
      languageCode: 'en',
    );
    // Saving never waits for the model: the reply is the built-in one.
    expect(result.mode, AiMode.guided);
    expect(
      result.chat.messages.last.content,
      isNot(contains('Thanks for writing that down.')),
    );
    expect(
      result.chat.messages.last.content,
      endsWith('Noted: glucose 5.4 mmol/L (morning, fasting)'),
    );
  });

  test('no readings line without readings or after an alarm', () async {
    expect(
      await reply(en, 'Tempo run, avg HR 158, felt strong.', 'en'),
      isNot(contains('Noted:')),
    );
    expect(
      await reply(nl, 'Moet ik mijn bloeddruk vaker meten?', 'nl'),
      isNot(contains('Genoteerd:')),
    );
    final alarm = await reply(
      nl,
      'Drukkende pijn op mijn borst die uitstraalt naar mijn arm, '
          'bloeddruk 190/110.',
      'nl',
    );
    expect(alarm, contains('alarmnummer'));
    expect(alarm, isNot(contains('Genoteerd:')));
  });

  test('a later message in the entry gets its own line', () async {
    final first = await nl.sendMessage(
      content: 'Beetje hoofdpijn vandaag.',
      languageCode: 'nl',
    );
    final second = await nl.sendMessage(
      chatId: first.chat.chat.id,
      content: 'Bloeddruk net gemeten: 152/94, pols 68.',
      languageCode: 'nl',
    );
    expect(
      second.chat.messages.last.content,
      endsWith('Genoteerd:\n• bloeddruk 152/94\n• pols 68'),
    );
  });

  test(
    'blood pressure counts as a complaint only with a reading or a symptom',
    () async {
      for (final text in [
        'Nuchter glucose vanochtend 7,8 mmol/l. Bloeddruk 148/92, pols 71.',
        'Bloeddruk vanochtend 152/94, pols 68. Glucose nuchter 6,9.',
        // Only about blood pressure: context.
        'Mag ik ibuprofen nemen voor mijn knie? Ik heb licht verhoogde '
            'bloeddruk, geen bloeddrukpillen.',
        'Moet ik mijn bloeddruk vaker meten?',
      ]) {
        await nl.sendMessage(content: text, languageCode: 'nl');
      }
      final chats = await nl.getAllChats();
      // Each entry carries the blood pressure topic; the last is only a
      // question, which is no entry at all (QuestionRouter).
      expect(
        chats.where((c) => c.topics.any((t) => t.tag == 'Bloeddruk')),
        hasLength(3),
      );
      expect(chats.where(QuestionRouter.isPureQuestion), hasLength(1));
      final insights = InsightsCalculator.calculate(
        chats: chats,
        checkIns: const <CheckIn>[],
        periodDays: 7,
        textOf: nl.userWords,
      );
      expect(
        {for (final e in insights.topTags) e.key: e.value}['Bloeddruk'],
        2,
      );
      expect(
        {
          for (final e in insights.domainCounts) e.key: e.value,
        }[HealthDomain.heart],
        2,
      );
      // The knee still counts.
      expect({for (final e in insights.topTags) e.key: e.value}['Kniepijn'], 1);

      final report = ReportBuilder(translate: _translator('nl'), locale: 'nl')
          .build(
            chats: chats,
            checkIns: const [],
            options: ReportOptions(
              from: DateTime.now().subtract(const Duration(days: 7)),
              to: DateTime.now(),
            ),
            fallbackSummaries: const {},
            words: {for (final c in chats) c.id: nl.userWords(c)},
            readings: nl.readingsIn(chats),
            conditions: const ['Diabetes type 2'],
          );
      // Blood pressure with a reading, the knee as a complaint: both on
      // one day, in KERNCIJFERS.
      expect(report, matches(RegExp(r'\nBloeddruk +1 +1 ')));
      expect(report, matches(RegExp(r'\nKniepijn +1 +1 ')));
      expect(report, contains('METINGEN (UIT HET DAGBOEK)'));
      expect(
        report,
        matches(
          RegExp(
            r'Datum, tijd\s+Bloeddruk \(mmHg\)\s+Pols \(slagen/min\)\s+'
            r'Glucose \(mmol/l\)',
          ),
        ),
      );
      expect(report, matches(RegExp(r'148/92\s+71\s+7,8')));
      expect(report, matches(RegExp(r'152/94\s+68\s+6,9')));
      expect(report, matches(RegExp(r'Gemiddeld\s+150/93\s+70\s+7,4')));
      expect(
        report,
        contains(
          '- Glucose · Diabetes type 2 (mmol/l): 2 metingen, '
          'gemiddeld 7,4',
        ),
      );
      // The numbers only: no reference values or their sources.
      expect(report, isNot(contains('thuisarts.nl')));
    },
  );

  test('readings come from every entry, with its time', () async {
    await nl.sendMessage(
      content: 'Nuchter glucose vanochtend 7,8 mmol/l. Bloeddruk 148/92.',
      languageCode: 'nl',
    );
    final second = await nl.sendMessage(
      content: 'Rugpijn na het tuinieren.',
      languageCode: 'nl',
    );
    await nl.sendMessage(
      chatId: second.chat.chat.id,
      content: 'O ja, pols 71.',
      languageCode: 'nl',
    );
    // A child's temperature is not the user's.
    await nl.sendMessage(
      content: 'Mijn dochter van 4 heeft koorts, 38,5 graden.',
      languageCode: 'nl',
    );
    final chats = await nl.getAllChats();
    final readings = nl.readingsIn(chats);
    expect(readings.map((r) => '$r'), [
      'glucose 7.8',
      'blood pressure 148/92',
      'pulse 71',
    ]);
    expect(readings.last.entryId, second.chat.chat.id);
    expect(readings.last.at, second.chat.chat.createdAt);
  });

  test('a symptom with the blood pressure makes it a complaint', () {
    const bp = Topic(HealthDomain.heart, 'Bloeddruk');
    expect(ComplaintCounts.countsIn(bp, 'Bloeddruk 148/92, pols 71.'), isTrue);
    expect(
      ComplaintCounts.countsIn(bp, 'Bloeddruk voelt hoog, ik ben duizelig.'),
      isTrue,
    );
    expect(
      ComplaintCounts.countsIn(bp, 'Licht verhoogde bloeddruk, geen pillen.'),
      isFalse,
    );
    expect(
      ComplaintCounts.countsIn(bp, 'Should I check my blood pressure?'),
      isFalse,
    );
    // Without the text it counts, as before.
    expect(ComplaintCounts.countsIn(bp, null), isTrue);
    // Other complaints are not affected.
    expect(
      ComplaintCounts.countsIn(
        const Topic(HealthDomain.heart, 'Palpitations'),
        'Heart racing tonight.',
      ),
      isTrue,
    );
    expect(Readings.find('Bloeddruk voelt hoog, ik ben duizelig.'), isEmpty);
  });
}
