// Compares ways of classifying an entry: one shot, one shot plus later
// additions, a clarifying question (open or targeted, always or only when
// unsure), and the app as shipped with the on-device model asking its own
// question. Runs every scenario in integration_test/data/
// classify_scenarios.json through the real ChatRepository, answers the
// app's questions and cards like a user would (from the scenario), and
// writes what came out to OUT (scored by tool/score_classify_eval.py).
//
//   xvfb-run -a flutter test integration_test/classify_strategies_eval_test.dart \
//     -d linux --dart-define=MODE=local --dart-define=OUT=/tmp/local.json
//   ... --dart-define=MODE=model --dart-define=STRATEGIES=one-shot,as-shipped
import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/conditions.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/entry_settling.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/llm/ai_engine_router.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'candidate_models.dart';

const _mode = String.fromEnvironment('MODE', defaultValue: 'local');
const _out = String.fromEnvironment('OUT', defaultValue: '/tmp/eval.json');
const _only = String.fromEnvironment('STRATEGIES');
const _ids = String.fromEnvironment('IDS');

const _localStrategies = [
  'one-shot',
  'one-shot+add',
  'open-reclassify',
  'selective-open',
  'selective-targeted',
  'always-targeted',
  'as-shipped',
];
const _modelStrategies = ['one-shot', 'as-shipped', 'selective-targeted'];

const _questions = {
  'en': {
    'open':
        "Thanks for noting that. Can you tell me a bit more about how "
        "you're feeling?",
    'what': "What's bothering you most?",
    'where': 'Where exactly do you feel it?',
    'cause': 'Did something happen, or did it come on by itself?',
    'other': 'Is anything else bothering you with it?',
  },
  'nl': {
    'open': 'Dank je. Kun je iets meer vertellen over hoe je je voelt?',
    'what': 'Wat zit je het meest dwars?',
    'where': 'Waar voel je het precies?',
    'cause': 'Is er iets gebeurd, of kwam het vanzelf?',
    'other': 'Speelt er nog iets anders mee?',
  },
};

/// Which of the scenario's prepared answers fits the question a reply
/// asked (its last one).
String _slotOf(String reply) {
  final asked = RegExp(r'[^.!?\n]*\?').allMatches(reply).toList();
  final q = (asked.isEmpty ? reply : asked.last.group(0)!).toLowerCase();
  if (RegExp(r'\bwhere\b|which part|waar ').hasMatch(q)) return 'where';
  if (RegExp(
    r'happen|caus|trigger|injur|fall|twist|land|what were you doing|gebeurd|'
    r'hoe kwam',
  ).hasMatch(q)) {
    return 'cause';
  }
  if (RegExp(
    r'\bwhen\b|how long|since|start|wanneer|sinds|hoe lang',
  ).hasMatch(q)) {
    return 'onset';
  }
  if (RegExp(r'bother|dwars').hasMatch(q)) return 'what';
  if (RegExp(r'anything else|other|also|nog iets|verder').hasMatch(q)) {
    return 'other';
  }
  return 'open';
}

bool _unsure(Chat c) {
  if (!c.isClassified) return true;
  final t = c.topics.first;
  if (!ComplaintCounts.isComplaint(t)) return true;
  final k = ComplaintCounts.keyOf(t);
  return k == 'body:pain' || k == 'body:injury';
}

String _targetedSlot(Chat c) {
  if (!c.isClassified || !ComplaintCounts.isComplaint(c.topics.first)) {
    return 'what';
  }
  final k = ComplaintCounts.keyOf(c.topics.first);
  if (k == 'body:pain' || k == 'body:injury') return 'where';
  if (k.startsWith('body:')) return 'cause';
  return 'other';
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('healthlog_classeval');
    await Database.initForTesting(dir.path);
    registerServices();
    final texts = {
      for (final l in ['en', 'nl'])
        l: jsonDecode(File('assets/translations/$l.json').readAsStringSync()),
    };
    String t(String key, {Map<String, String>? args}) {
      Object? node = texts['en'];
      for (final part in key.split('.')) {
        node = (node as Map?)?[part];
      }
      var text = node is String ? node : key;
      args?.forEach((k, v) => text = text.replaceAll('{$k}', v));
      return text;
    }

    getIt.unregister<AssistantService>();
    getIt.registerLazySingleton<AssistantService>(
      () => AssistantService(
        engine: _mode == 'model'
            ? () => getIt<AiEngineRouter>().engine
            : () => null,
        guided: GuidedAssistant(translate: t),
        guide: JournalGuide(translate: t),
      ),
    );
    await getIt<OnDeviceModelService>().initialize();
    if (_mode == 'model') {
      await getIt<OnDeviceModelService>().install(testModel);
    }
  });

  testWidgets('classification strategies', (tester) async {
    final scenarios = [
      for (final s
          in jsonDecode(
                File(
                  'integration_test/data/classify_scenarios.json',
                ).readAsStringSync(),
              )
              as List)
        if (_ids.isEmpty || _ids.split(',').contains(s['id']))
          s as Map<String, dynamic>,
    ];
    final strategies = _only.isNotEmpty
        ? _only.split(',')
        : (_mode == 'model' ? _modelStrategies : _localStrategies);
    final repo = getIt<ChatRepository>();
    final results = <Map<String, dynamic>>[];

    Future<void> reset(Map<String, dynamic> s) async {
      await Database.clearAllData(includeSettings: true);
      await getIt<SettingsRepository>().saveProfile(
        const UserProfile(name: 'Sam', onboardingComplete: true),
      );
      for (final c in (s['conditions'] as List)) {
        await Conditions.add('$c');
      }
    }

    Future<void> setFirstReply(String chatId, String text) async {
      final reply = Database.getMessagesForChat(
        chatId,
      ).firstWhere((m) => !m.isByUser);
      reply.content = text;
      await reply.save();
    }

    for (final strategy in strategies) {
      for (final s in scenarios) {
        await reset(s);
        final lang = s['lang'] as String;
        final slots = (s['slots'] as Map).cast<String, String>();
        String answerFor(String slot) => slots[slot] ?? (s['open'] as String);
        final asked = <Map<String, String>>[];
        final watch = Stopwatch()..start();

        final first = await repo.sendMessage(
          content: s['first'] as String,
          languageCode: lang,
        );
        final id = first.chat.chat.id;
        final afterFirst = first.chat.chat;
        String? question;
        String? answer;

        switch (strategy) {
          case 'one-shot':
            break;
          case 'one-shot+add':
            // The user keeps writing; the reply asked nothing.
            await setFirstReply(id, 'Noted.');
            answer = s['open'] as String;
          case 'open-reclassify':
            question = _questions[lang]!['open'];
            answer = s['open'] as String;
          case 'selective-open':
            if (_unsure(afterFirst)) {
              question = _questions[lang]!['open'];
              answer = s['open'] as String;
            }
          case 'selective-targeted':
          case 'always-targeted':
            if (strategy == 'always-targeted' || _unsure(afterFirst)) {
              final slot = _targetedSlot(afterFirst);
              question = _questions[lang]![slot];
              answer = answerFor(slot);
            }
          case 'as-shipped':
            final reply = first.chat.messages
                .firstWhere((m) => !m.isByUser)
                .content;
            if (EntrySettling.asks(reply)) {
              answer = answerFor(_slotOf(reply));
              asked.add({'by': 'reply', 'text': reply});
            }
        }
        if (question != null) {
          await setFirstReply(id, question);
          asked.add({'by': 'question', 'text': question});
        }
        if (answer != null) {
          await repo.sendMessage(
            chatId: id,
            content: answer,
            languageCode: lang,
          );
        }

        // The cards under the reply: answered as the user would.
        final link = s['expect']['link'] as String?;
        final kind = s['expect']['kind'] as String?;
        for (var i = 0; i < 3; i++) {
          final chat = Database.getChatById(id)!;
          final open = repo.openQuestions(chat);
          if (open.isEmpty) break;
          final q = open.first;
          final ClarifyAnswer a;
          if (q.kind == ClarifyKind.condition) {
            a = link != null && q.conditions.contains(link)
                ? ClarifyAnswer.partOf(link)
                : ClarifyAnswer.notPartOf;
          } else {
            a = kind == 'injury'
                ? ClarifyAnswer.happened
                : ClarifyAnswer.byItself;
          }
          asked.add({
            'by': 'card',
            'kind': q.kind.name,
            'about': q.key,
            'text': q.kind == ClarifyKind.condition
                ? 'Is this part of your ${q.conditions.join(' or ')}?'
                : 'Did something happen, or did it come on by itself?',
            'answer': a.id,
          });
          await repo.answerQuestion(id, q, a, languageCode: lang);
        }

        final chat = Database.getChatById(id)!;
        final text = [
          for (final m in Database.getMessagesForChat(id))
            if (m.isByUser) m.content,
        ].join('\n');
        results.add({
          'id': s['id'],
          'strategy': strategy,
          'mode': _mode,
          'ms': watch.elapsedMilliseconds,
          'title': chat.title,
          'firstTopics': [
            for (final t in afterFirst.topics)
              {
                'domain': t.domain.id,
                'tag': t.tag,
                'key': ComplaintCounts.keyOf(t),
              },
          ],
          'topics': [
            for (final t in chat.topics)
              {
                'domain': t.domain.id,
                'tag': t.tag,
                'key': ComplaintCounts.keyOf(t),
                'complaint': ComplaintCounts.countsIn(t, text),
              },
          ],
          'links': chat.conditionLinks,
          'asked': asked,
          'replies': [
            for (final m in Database.getMessagesForChat(id))
              if (!m.isByUser) m.content,
          ],
        });
        // ignore: avoid_print
        print('done ${s['id']} $strategy ${watch.elapsedMilliseconds}ms');
      }
      File(
        _out,
      ).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(results));
    }
  }, timeout: const Timeout(Duration(hours: 8)));
}
