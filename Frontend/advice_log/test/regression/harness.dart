import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/pages/report/bloc/report_bloc.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/care_country.dart';
import 'package:advice_log/services/conditions.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:advice_log/services/symptom_log.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
// The app's .tr() outside a widget tree: the real words in the report.
// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter/widgets.dart';

typedef Translate = String Function(String, {Map<String, String>? args});

final Map<String, Object?> _cache = {};

/// The app's own words in [lang], from the translation files.
Translate translator(String lang) {
  final data = _cache[lang] ??= jsonDecode(
    File('assets/translations/$lang.json').readAsStringSync(),
  );
  return (key, {args}) {
    Object? node = data;
    for (final part in key.split('.')) {
      if (node is! Map) return key;
      node = node[part];
    }
    if (node is! String) return key;
    var text = node;
    args?.forEach((k, v) => text = text.replaceAll('{$k}', v));
    return text;
  };
}

/// Loads [lang] for the app's own `.tr()` (the report, the receipt).
void useLanguage(String lang) {
  EasyLocalization.logger.enableBuildModes = [];
  Localization.load(
    Locale(lang),
    translations: Translations(
      jsonDecode(File('assets/translations/$lang.json').readAsStringSync())
          as Map<String, dynamic>,
    ),
  );
}

AnswerLibrary? _answers;

/// A repository with the basic (rule-based) replies, as on a phone without
/// the optional writing help.
ChatRepository repository(String lang) {
  final t = translator(lang);
  return ChatRepository(
    AssistantService(
      engine: () => null,
      guided: GuidedAssistant(translate: t),
      guide: JournalGuide(translate: t),
      answers: () async => _answers ??= AnswerLibrary.fromJson(
        File(AnswerLibrary.asset).readAsStringSync(),
      ),
    ),
    SettingsRepository(),
  );
}

/// The repositories the report reads besides the journal.
void registerRepositories() => getIt
  ..registerSingleton(ExerciseRepository())
  ..registerSingleton(MedicineRepository())
  ..registerSingleton(TrackerRepository());

Future<void> unregisterRepositories() async {
  await getIt.unregister<ExerciseRepository>();
  await getIt.unregister<MedicineRepository>();
  await getIt.unregister<TrackerRepository>();
}

/// The day the scripts are played up to.
final DateTime today = DateTime(2026, 12, 7);

/// One message as it was sent, and what came back.
class Turn {
  Turn(this.entry, this.text, this.safety, this.reply);

  final int entry;
  final String text;
  final SafetyLevel safety;
  final String reply;
}

/// A tester's week, played into the database.
class Played {
  Played(this.name, this.lang, this.turns, this.entries, this.repo);

  final String name;
  final String lang;
  final List<Turn> turns;

  /// The entry each script entry ended up in, in script order.
  final List<Chat> entries;
  final ChatRepository repo;

  /// The reply after the message containing [part].
  Turn turn(String part) => turns.firstWhere((t) => t.text.contains(part));

  /// The entry the message containing [part] went into, as stored now.
  Chat entryOf(String part) =>
      Database.getChatById(entries[turn(part).entry].id)!;

  /// The doctor report as the Visit tab opens it on [today] at 18:00
  /// (since the first entry). Needs [registerRepositories].
  Future<ReportReadyState> report() => withClock(
    Clock.fixed(today.add(const Duration(hours: 18))),
    () async {
      final bloc = ReportBloc(repo, CheckInRepository(), SettingsRepository());
      final ready = bloc.stream.firstWhere((s) => s is ReportReadyState);
      bloc.add(InitReportEvent(locale: lang));
      final state = await ready as ReportReadyState;
      await bloc.close();
      return state;
    },
  );

  /// The symptom log of the week, as the Patterns tab counts it.
  SymptomLog log() => SymptomLog(
    Database.getAllChats(),
    from: today.subtract(const Duration(days: 7)),
    to: today.add(const Duration(hours: 23)),
    textOf: repo.userWords,
    alarmed: repo.isAlarm,
    translate: translator(lang),
    locale: lang,
  );
}

/// Plays test/regression/scripts/[name].json the way persona_week_test did:
/// each entry at its own time, the messages of an entry in one chat, and
/// the next-morning tap as a message the next day.
Future<Played> play(String name, {CareCountry? country}) async {
  final script =
      jsonDecode(File('test/regression/scripts/$name.json').readAsStringSync())
          as Map<String, dynamic>;
  final lang = script['lang'] as String;
  if (country != null) await CareCountry.choose(country);
  for (final c in (script['conditions'] as List? ?? const [])) {
    await Conditions.add(c as String);
  }
  useLanguage(lang);
  final repo = repository(lang);
  final t = translator(lang);
  final turns = <Turn>[];
  final entries = <Chat>[];
  final perDay = <int, int>{};
  for (final (n, e)
      in (script['entries'] as List).cast<Map<String, dynamic>>().indexed) {
    final ago = (e['daysAgo'] as num).toInt();
    final slot = perDay[ago] = (perDay[ago] ?? -1) + 1;
    final at = today
        .subtract(Duration(days: ago))
        .add(Duration(hours: 8 + slot * 5, minutes: 10));
    String? chatId;
    for (final (i, msg) in (e['messages'] as List).cast<String>().indexed) {
      final r = await withClock(
        Clock.fixed(at.add(Duration(minutes: i))),
        () =>
            repo.sendMessage(chatId: chatId, content: msg, languageCode: lang),
      );
      chatId = r.chat.chat.id;
      turns.add(Turn(n, msg, r.safety, r.chat.messages.last.content));
    }
    final chat = Database.getChatById(chatId!)!;
    entries.add(chat);
    final next = e['nextDay'] as String?;
    if (next != null && ago > 0) {
      await Database.createMessage(
        chatId: chat.id,
        content: t(
          'reminders.update_${next == 'better' || next == 'worse' ? next : 'same'}',
        ),
        isByUser: true,
        timestamp: at.add(const Duration(days: 1, hours: 1)),
      );
    }
  }
  return Played(script['persona'] as String, lang, turns, entries, repo);
}
