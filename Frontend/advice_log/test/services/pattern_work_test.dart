import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/patterns/pattern_reader.dart';
import 'package:advice_log/services/patterns/pattern_work.dart';
import 'package:advice_log/services/patterns/thing_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

String Function(String, {Map<String, String>? args}) _en() {
  final data = jsonDecode(
    File('assets/translations/en.json').readAsStringSync(),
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

/// A model that takes 30 seconds to answer (or until [gate] opens).
class _SlowEngine implements LlmEngine {
  final gate = Completer<void>();
  int started = 0;
  int finished = 0;

  @override
  LlmLocation get location => LlmLocation.device;

  @override
  String get displayName => 'Slow';

  @override
  Future<String> chat({
    required String system,
    required List<LlmTurn> history,
    double? temperature,
    int? maxOutputTokens,
    void Function(String partial)? onPartial,
  }) async => '';

  @override
  Future<Map<String, dynamic>> json({
    required String system,
    required String prompt,
    required Map<String, dynamic> schema,
    int? maxOutputTokens,
  }) async {
    started++;
    await Future.any([
      gate.future,
      Future<void>.delayed(const Duration(seconds: 30)),
    ]);
    finished++;
    return {
      'things': [
        {'name': 'pad thai', 'category': 'food', 'negated': false},
      ],
    };
  }
}

void main() {
  late Directory dir;
  late _SlowEngine engine;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pattern_work');
    await Database.initForTesting(dir.path);
    engine = _SlowEngine();
    getIt.registerSingleton<ThingReader>(ThingReader(() => engine));
    getIt.registerSingleton<PatternReader>(PatternReader(() => engine));
  });

  tearDown(() async {
    if (!engine.gate.isCompleted) engine.gate.complete();
    await PatternWork.idle;
    PatternWork.reset();
    await getIt.unregister<ThingReader>();
    await getIt.unregister<PatternReader>();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  ChatRepository repo() {
    late final ChatRepository r;
    r = ChatRepository(
      AssistantService(
        engine: () => null,
        guided: GuidedAssistant(translate: _en()),
        guide: JournalGuide(translate: _en()),
        answers: () async => AnswerLibrary.fromJson(
          File(AnswerLibrary.asset).readAsStringSync(),
        ),
      ),
      SettingsRepository(),
      onEntryLogged: (chat) => PatternWork.entryLogged(chat, r.userWords(chat)),
    );
    return r;
  }

  test('saving an entry never waits for a slow model', () async {
    final r = repo();
    final watch = Stopwatch()..start();
    final turn = await r.sendMessage(
      content:
          'Headache 6/10 tonight, after a long walk along the harbour and '
          'pad thai with the neighbours',
      languageCode: 'en',
    );
    watch.stop();
    // The receipt is there at once, read with the built-in list.
    final receipt = r.receiptFor(turn.chat.chat);
    expect(receipt.question, isFalse);
    expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
    // The model was asked in the background and hasn't answered yet.
    await pumpEventQueue();
    expect(engine.started, 1);
    expect(engine.finished, 0);
    expect(EntryThings.all(), isEmpty);
    // When it answers, what it read is kept.
    engine.gate.complete();
    await PatternWork.idle;
    expect(engine.finished, 1);
    expect(
      EntryThings.all()[turn.chat.chat.id]?.things.map((t) => t.key),
      contains('pad thai'),
    );
  });

  test('the model is only asked when it can add something', () async {
    final r = repo();
    await r.sendMessage(
      content: 'Headache 6/10 after two coffees',
      languageCode: 'en',
    );
    await PatternWork.idle;
    expect(engine.started, 0);
  });

  group('when the model has something to add', () {
    test('not for words the built-in list knows', () {
      expect(
        ThingReader.needsModel('Headache 6/10 after two coffees'),
        isFalse,
      );
      expect(
        ThingReader.needsModel('Hoofdpijn 6/10 na twee koffie vandaag'),
        isFalse,
      );
      expect(ThingReader.needsModel('Knee sore after a run'), isFalse);
    });

    test('for words it cannot place', () {
      expect(
        ThingReader.needsModel(
          'Headache after a long walk along the harbour and pad thai',
        ),
        isTrue,
      );
      expect(
        ThingReader.needsModel(
          'Buikpijn na zuurkool met rookworst bij de buren',
        ),
        isTrue,
      );
    });
  });
}
