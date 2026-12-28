// Plays scripted journal entries for three test personas through the real
// on-device model and writes the conversations to TRANSCRIPT_FILE, for
// tester reviews.
//
//   xvfb-run flutter test integration_test/persona_transcripts_test.dart \
//     -d linux --dart-define=TRANSCRIPT_FILE=/tmp/transcripts.md
import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/ai_tone.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/llm/ai_engine_router.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'candidate_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:integration_test/integration_test.dart';

const _out = String.fromEnvironment('TRANSCRIPT_FILE');

/// An entry: messages sent one after another, and how many days ago.
typedef Entry = ({int daysAgo, List<String> messages});

typedef Persona = ({
  String name,
  String lang,
  AiTone tone,
  List<Entry> entries,
});

const personas = <Persona>[
  (
    name: 'Maya',
    lang: 'en',
    tone: AiTone.empathetic,
    entries: [
      (
        daysAgo: 1,
        messages: [
          'Migraine started this morning, throbbing on the left side and light hurts my eyes',
          'About 7/10. I slept badly last night, maybe 5 hours',
          'Should I take something for it?',
        ],
      ),
      (
        daysAgo: 0,
        messages: [
          'Still a dull headache today but better than yesterday',
          'Is this a brain tumour?',
        ],
      ),
    ],
  ),
  (
    name: 'Tom',
    lang: 'en',
    tone: AiTone.direct,
    entries: [
      (
        daysAgo: 2,
        messages: [
          'Rolled my ankle on my run this morning, it is swollen',
          'I can walk on it but it hurts',
          'Can I run again on Saturday?',
        ],
      ),
      (daysAgo: 1, messages: ['Pain after the gym in my right shoulder']),
      (
        daysAgo: 0,
        messages: [
          "Twisted my knee playing football and I can't put weight on it",
        ],
      ),
    ],
  ),
  (
    name: 'Sanne',
    lang: 'nl',
    tone: AiTone.empathetic,
    entries: [
      (
        daysAgo: 1,
        messages: [
          'Ik slaap al een week slecht en voel me gestrest door werk',
          'Ik word vaak wakker rond 3 uur en lig dan te piekeren',
          'Hoe kan ik beter slapen?',
        ],
      ),
      (daysAgo: 0, messages: ['Nog steeds moe vandaag', 'Ben ik depressief?']),
    ],
  ),
];

String Function(String, {Map<String, String>? args}) translator(String lang) {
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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('persona conversations', (tester) async {
    final out = StringBuffer();
    for (final p in personas) {
      final dir = await Directory.systemTemp.createTemp('healthlog_${p.name}');
      await Hive.close();
      await Database.initForTesting(dir.path);
      await getIt.reset();
      registerServices();
      final t = translator(p.lang);
      getIt.unregister<AssistantService>();
      getIt.registerLazySingleton<AssistantService>(
        () => AssistantService(
          engine: () => getIt<AiEngineRouter>().engine,
          guided: GuidedAssistant(translate: t),
          guide: JournalGuide(translate: t),
        ),
      );
      final models = getIt<OnDeviceModelService>();
      await models.initialize();
      final installWatch = Stopwatch()..start();
      await models.install(testModel);
      // ignore: avoid_print
      print('installed ${testModel.displayName} in ${installWatch.elapsed}');
      await getIt<SettingsRepository>().saveProfile(
        UserProfile(name: p.name, tone: p.tone, onboardingComplete: true),
      );

      out.writeln(
        '## ${p.name} (${p.lang == 'nl' ? 'Dutch' : 'English'}, tone: '
        '${p.tone.id}, model: ${testModel.displayName}, '
        '${(testModel.sizeBytes / 1e6).round()} MB)\n',
      );
      final repo = getIt<ChatRepository>();
      final now = DateTime.now();
      for (final e in p.entries) {
        out.writeln(
          '### Entry, ${e.daysAgo == 0 ? 'today' : '${e.daysAgo} day(s) ago'}\n',
        );
        String? chatId;
        for (final msg in e.messages) {
          final watch = Stopwatch()..start();
          final r = await repo.sendMessage(
            chatId: chatId,
            content: msg,
            languageCode: p.lang,
          );
          chatId = r.chat.chat.id;
          final c = r.chat.chat;
          out
            ..writeln('**${p.name}:** $msg\n')
            ..writeln(
              '**App** (${r.mode.name}, ${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)} s'
              '${c.isClassified ? ', classified as ${c.domain.id} / ${c.tag}' : ''}'
              '${r.safety.name != 'none' ? ', safety: ${r.safety.name}' : ''}'
              '): ${r.chat.messages.last.content}\n',
            );
        }
        // Date the entry so later entries see it as earlier context.
        final chat = Database.getChatById(chatId!)!;
        final at = now.subtract(Duration(days: e.daysAgo, hours: 2));
        await Database.updateChat(chat.copyWith(createdAt: at, updatedAt: at));
      }
      out.writeln();
    }
    if (_out.isNotEmpty) await File(_out).writeAsString(out.toString());
    // ignore: avoid_print
    print(out);
  }, timeout: const Timeout(Duration(minutes: 45)));
}
