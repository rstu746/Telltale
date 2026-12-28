import 'package:clock/clock.dart';
import 'package:intl/date_symbol_data_local.dart';
// Plays one tester persona's week (written by the tester) through the real
// app with the on-device models, and writes the conversations to OUT_DIR,
// keeping the database there for persona_screens_test.dart.
//
//   xvfb-run flutter test integration_test/persona_week_test.dart -d linux \
//     --dart-define=PERSONA_SCRIPT=/path/script.json \
//     --dart-define=OUT_DIR=/path/out --dart-define=TEST_MODEL=gemma-4-e2b
//
// TEST_MODEL=none plays it without any AI model, as the app is before one
// is downloaded.
import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/ai_tone.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/conditions.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/llm/ai_engine_router.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:advice_log/services/understanding/situation_classifier.dart';
import 'package:advice_log/services/understanding/understanding_model_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:integration_test/integration_test.dart';

import 'candidate_models.dart';

const _script = String.fromEnvironment('PERSONA_SCRIPT');
const _outDir = String.fromEnvironment('OUT_DIR');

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

  testWidgets('persona week', (tester) async {
    await initializeDateFormatting();
    final script =
        jsonDecode(File(_script).readAsStringSync()) as Map<String, dynamic>;
    final name = script['persona'] as String;
    final lang = script['lang'] as String;
    final dbDir = Directory('$_outDir/db');
    if (dbDir.existsSync()) dbDir.deleteSync(recursive: true);
    dbDir.createSync(recursive: true);
    await Hive.close();
    await Database.initForTesting(dbDir.path);
    await getIt.reset();
    registerServices();
    getIt.unregister<UnderstandingModelService>();
    getIt.registerLazySingleton<UnderstandingModelService>(
      () => UnderstandingModelService(
        models: getIt(),
        readInstalled: () => getIt<SettingsRepository>().understandingInstalled,
        writeInstalled: getIt<SettingsRepository>().setUnderstandingInstalled,
        loadClassifier: () async =>
            File(SituationClassifier.asset).readAsStringSync(),
      ),
    );
    final models = getIt<OnDeviceModelService>();
    await models.initialize();
    // TEST_MODEL=none: no AI downloaded, the app's guided replies only.
    final withAi = testModelId != 'none';
    if (withAi) {
      await models.install(testModel);
      await getIt<UnderstandingModelService>().install();
    }
    final settings = getIt<SettingsRepository>();
    await settings.saveProfile(
      UserProfile(
        name: name,
        tone: AiTone.values.firstWhere(
          (t) => t.id == script['tone'],
          orElse: () => AiTone.empathetic,
        ),
        onboardingComplete: true,
      ),
    );

    final conditions = [
      for (final c in (script['conditions'] as List? ?? const [])) c as String,
    ];
    for (final c in conditions) {
      await Conditions.add(c);
    }

    final out = StringBuffer(
      '# $name — one week in Telltale\n\n'
      'Language: ${lang == 'nl' ? 'Dutch' : 'English'}, tone: '
      '${script['tone']}, '
      '${withAi ? 'chat model: ${testModel.displayName}, understanding model installed' : 'no AI model downloaded (guided replies only)'}. Replies are exactly what the app '
      'showed. "Topics" are what the app tagged the entry with.\n\n',
    );
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final perDay = <int, int>{};
    final seen = <String>{};
    for (final e in (script['entries'] as List).cast<Map<String, dynamic>>()) {
      final ago = (e['daysAgo'] as num).toInt();
      final entryLang = (e['lang'] as String?) ?? lang;
      final t = translator(entryLang);
      getIt.unregister<AssistantService>();
      getIt.registerLazySingleton<AssistantService>(
        () => AssistantService(
          engine: () => getIt<AiEngineRouter>().engine,
          guided: GuidedAssistant(translate: t),
          guide: JournalGuide(translate: t),
          understand: getIt<UnderstandingModelService>().classify,
          answers: () async => AnswerLibrary.fromJson(
            File(AnswerLibrary.asset).readAsStringSync(),
          ),
        ),
      );
      final repo = ChatRepository(
        getIt<AssistantService>(),
        settings,
        aiMode: () => getIt<AiEngineRouter>().mode,
      );
      final slot = perDay[ago] = (perDay[ago] ?? -1) + 1;
      final at = today
          .subtract(Duration(days: ago))
          .add(Duration(hours: 8 + slot * 5, minutes: 10));
      out.writeln(
        '## ${ago == 0 ? 'Today' : '$ago day${ago == 1 ? '' : 's'} ago'}, '
        '${at.hour.toString().padLeft(2, '0')}:10\n',
      );
      String? chatId;
      for (final (i, msg) in (e['messages'] as List).cast<String>().indexed) {
        final watch = Stopwatch()..start();
        // The entry is written at its own time, so looking back at earlier
        // entries ("continuing since 22 Nov, day 3") sees the real dates.
        final r = await withClock(
          Clock.fixed(at.add(Duration(minutes: i))),
          () => repo.sendMessage(
            chatId: chatId,
            content: msg,
            languageCode: entryLang,
          ),
        );
        chatId = r.chat.chat.id;
        out
          ..writeln('**$name:** $msg\n')
          ..writeln(
            '**App** (${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)} s'
            '${r.safety.name != 'none' ? ', safety: ${r.safety.name}' : ''}): '
            '${r.chat.messages.last.content}\n',
          );
      }
      final chat = Database.getChatById(chatId!)!;
      if (seen.contains(chat.id)) {
        // The app added this to an earlier entry instead of a new one.
        out.writeln(
          '*Added to the earlier entry "${chat.title}" instead of a new '
          'one. Its topics now:* ${[for (final tp in chat.topics) '${tp.domain.id}${tp.tag.isEmpty ? '' : ' (${tp.tag})'}'].join(', ')}'
          '${chat.severity != null ? ' · severity ${chat.severity}/5' : ' · no severity'}\n',
        );
        continue;
      }
      seen.add(chat.id);
      out.writeln(
        '*Topics:* ${[for (final tp in chat.topics) '${tp.domain.id}${tp.tag.isEmpty ? '' : ' (${tp.tag})'}'].join(', ')}'
        '${chat.severity != null ? ' · severity ${chat.severity}/5' : ' · no severity'}'
        ' · title "${chat.title}"'
        '${chat.continuesId == null ? '' : ' · linked to the earlier entry "${Database.getChatById(chat.continuesId!)?.title ?? ''}" (same episode)'}\n',
      );
      if (chat.conditionLinks.isNotEmpty) {
        out.writeln(
          '*Grouped under a condition:* ${[for (final e in chat.conditionLinks.entries) '${e.key} → ${e.value}'].join(', ')}\n',
        );
      }
      final asked = getIt<ChatRepository>().openQuestions(chat);
      if (asked.isNotEmpty) {
        out.writeln(
          '*The app asked (tap-to-answer card under the reply):* ${[for (final q in asked) q.kind.name == 'condition' ? 'is "${q.topic.tag}" part of ${q.conditions.join(' / ')}?' : 'was "${q.topic.tag}" an injury (fall, twist, knock), or did it come on by itself or from use (lifting, exercise)?'].join(' · ')}\n',
        );
      }
      await Database.updateChat(chat.copyWith(createdAt: at, updatedAt: at));
      final messages = Database.getMessagesForChat(chat.id);
      for (final (i, m) in messages.indexed) {
        m.timestamp = at.add(Duration(minutes: i));
        await m.save(); // same entry: the message index is unchanged
      }
      final next = e['nextDay'] as String?;
      if (next != null && ago > 0) {
        final nextAt = at.add(const Duration(days: 1, hours: 1));
        await Database.createMessage(
          chatId: chat.id,
          // What the Today card writes, in the persona's language.
          content: t(
            'reminders.update_${next == 'better' || next == 'worse' ? next : 'same'}',
          ),
          isByUser: true,
          timestamp: nextAt,
        );
        out.writeln('*Next morning they tapped:* $next\n');
      }
    }
    File('$_outDir/transcript.md').writeAsStringSync(out.toString());
    // ignore: avoid_print
    print(out);
    await Hive.close();
  }, timeout: const Timeout(Duration(minutes: 40)));
}
