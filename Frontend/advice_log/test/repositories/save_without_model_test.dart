import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/pages/chat/bloc/chat_bloc.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_finder.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/llm/ai_engine_router.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/symptom_details.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

String _t(String key, {Map<String, String>? args}) => key;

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

/// A model as slow as the real one at its worst: every call waits five
/// seconds (or until [release]), and the calls are counted.
class _SlowEngine implements LlmEngine {
  final Completer<void> _released = Completer();
  int calls = 0;

  void release() {
    if (!_released.isCompleted) _released.complete();
  }

  Future<void> _wait() async {
    calls++;
    await Future.any([
      Future<void>.delayed(const Duration(seconds: 5)),
      _released.future,
    ]);
  }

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
  }) async {
    await _wait();
    return 'How long have you been feeling this way? Please let your GP or '
        'a pharmacist know.';
  }

  @override
  Future<Map<String, dynamic>> json({
    required String system,
    required String prompt,
    required Map<String, dynamic> schema,
    int? maxOutputTokens,
  }) async {
    await _wait();
    return {
      'title': 'Model title',
      'tag': 'Model tag',
      'symptoms': <String>[],
      'domain': 'general',
      'other_topics': <Object>[],
    };
  }
}

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_save_fast');
    await Database.initForTesting(dir.path);
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  group('saving never waits for the model', () {
    test('with a slow model, an entry is saved at once with the built-in '
        'reply', () async {
      final engine = _SlowEngine();
      var understood = 0;
      final slow = ChatRepository(
        AssistantService(
          engine: () => engine,
          guided: GuidedAssistant(translate: _t),
          understand: (text) async {
            understood++;
            await engine._wait();
            return 'fatigue';
          },
        ),
        SettingsRepository(),
      );
      final builtIn = ChatRepository(
        AssistantService(
          engine: () => null,
          guided: GuidedAssistant(translate: _t),
        ),
        SettingsRepository(),
      );
      final times = <int>[];
      for (final text in [
        'Head is killing me tbh',
        'My knee hurts after running, about 6/10',
        'met mn zus gebeld, voel me als een leeggelopen ballon',
        'Slept badly and my stomach is upset',
      ]) {
        // The receipt without a model installed, for the same entry.
        final without = await builtIn.sendMessage(
          content: text,
          languageCode: 'en',
        );
        await builtIn.deleteChat(without.chat.chat.id);
        final watch = Stopwatch()..start();
        final result = await slow.sendMessage(
          content: text,
          languageCode: 'en',
        );
        watch.stop();
        times.add(watch.elapsedMilliseconds);
        expect(result.mode, AiMode.guided);
        final reply = result.chat.messages.last.content;
        expect(reply, isNot(contains('How long have you been')));
        expect(reply, isNot(contains('Please let your GP')));
        expect(reply, without.chat.messages.last.content);
        expect(result.chat.chat.tag, without.chat.chat.tag);
      }
      // A model call alone takes five seconds: none was waited for.
      // (Typically a few milliseconds each; the bound leaves room for a
      // slow test machine.)
      // ignore: avoid_print
      print('Save times with a 5 s model: $times ms');
      for (final ms in times) {
        expect(ms, lessThan(1500));
      }
      // The model's work went on in the background.
      engine.release();
      await slow.refinementIdle;
      expect(engine.calls + understood, greaterThan(0));
    });

    test('a later message and a retry do not wait either', () async {
      final engine = _SlowEngine();
      final repo = ChatRepository(
        AssistantService(
          engine: () => engine,
          guided: GuidedAssistant(translate: _t),
        ),
        SettingsRepository(),
      );
      final first = await repo.sendMessage(
        content: 'Pounding head since this morning',
        languageCode: 'en',
      );
      final watch = Stopwatch()..start();
      final second = await repo.sendMessage(
        chatId: first.chat.chat.id,
        content: 'and my lower back aches too',
        languageCode: 'en',
      );
      final again = await repo.retryReply(
        chatId: second.chat.chat.id,
        languageCode: 'en',
      );
      watch.stop();
      expect(watch.elapsedMilliseconds, lessThan(1500));
      expect(again.chat.messages.where((m) => !m.isByUser), hasLength(2));
      engine.release();
      await repo.refinementIdle;
    });
  });

  group('background refinement', () {
    ChatRepository understanding(
      Future<String?> Function(String text) understand,
    ) => ChatRepository(
      AssistantService(
        engine: () => null,
        guided: GuidedAssistant(translate: _t),
        understand: understand,
      ),
      SettingsRepository(),
    );

    test('adds a complaint the built-in lists missed, and the chat screen '
        'shows it', () async {
      final asked = <String>[];
      final repo = understanding((text) async {
        asked.add(text);
        return 'fatigue';
      });
      final bloc = ChatBloc(repo, canLog: () => true);
      bloc.add(InitialChatEvent());
      await Future<void>.delayed(Duration.zero);
      bloc.add(SendMessageEvent(message: 'Voel me als een leeggelopen ballon'));
      await Future<void>.delayed(Duration.zero);
      while (bloc.state.isLoading || bloc.state.chat == null) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      final id = bloc.state.chat!.id;
      // Saved with what the built-in lists read: no complaint.
      expect(
        bloc.state.chat!.chat.topics.any(ComplaintCounts.isComplaint),
        isFalse,
      );
      final refined = repo.refined.first;
      await repo.refinementIdle;
      expect(await refined, id);
      expect(asked, isNotEmpty);
      expect(asked, everyElement('Voel me als een leeggelopen ballon'));
      bool hasFatigue(Chat c) => [
        ...c.topics,
        ...c.guessTopics,
      ].any((t) => ComplaintCounts.keyOf(t) == 'fatigue');
      expect(hasFatigue(Database.getChatById(id)!), isTrue);
      // The screen reads the entry again.
      while (!hasFatigue(bloc.state.chat!.chat)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(bloc.state.receipt, isNotNull);
      await bloc.close();
    });

    test('never runs on what the built-in lists read', () async {
      var asked = 0;
      final repo = understanding((text) async {
        asked++;
        return 'stress';
      });
      await repo.sendMessage(
        content: 'My knee hurts after running',
        languageCode: 'en',
      );
      await repo.refinementIdle;
      expect(asked, 0);
    });

    test('never touches an entry whose topics the user set', () async {
      final gate = Completer<void>();
      final repo = understanding((text) async {
        await gate.future;
        return 'fatigue';
      });
      final r = await repo.sendMessage(
        content: 'Voel me als een leeggelopen ballon',
        languageCode: 'nl',
      );
      await repo.confirmClassification(
        r.chat.chat.id,
        domain: HealthDomain.mental,
        tag: 'Stress',
      );
      gate.complete();
      await repo.refinementIdle;
      final chat = Database.getChatById(r.chat.chat.id)!;
      expect(chat.topics, [const Topic(HealthDomain.mental, 'Stress')]);
    });

    test('a second message while the model reads: nothing stale is '
        'written', () async {
      final gate = Completer<void>();
      var asked = 0;
      final repo = understanding((text) async {
        asked++;
        if (asked == 1) await gate.future;
        return null;
      });
      final r = await repo.sendMessage(
        content: 'Voel me als een leeggelopen ballon',
        languageCode: 'nl',
      );
      final id = r.chat.chat.id;
      // While the first refinement waits, the user adds a complaint.
      await repo.sendMessage(
        chatId: id,
        content: 'en mn knie doet zeer',
        languageCode: 'nl',
      );
      final before = Database.getChatById(id)!.topics;
      gate.complete();
      await repo.refinementIdle;
      expect(Database.getChatById(id)!.topics, before);
    });

    test('one at a time, and errors are swallowed', () async {
      var running = 0;
      var most = 0;
      var calls = 0;
      final repo = understanding((text) async {
        calls++;
        running++;
        if (running > most) most = running;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        running--;
        if (text.contains('boem')) throw StateError('boom');
        return null;
      });
      for (final text in [
        'Voel me als een leeggelopen ballon',
        'Alles voelt zwaar, boem',
        'Rare dag, voel me raar',
      ]) {
        await repo.sendMessage(content: text, languageCode: 'nl');
      }
      await repo.refinementIdle;
      expect(most, 1);
      expect(calls, greaterThanOrEqualTo(2));
    });

    test('merging never takes a complaint out', () {
      const knee = Topic(HealthDomain.pain, 'Knee pain');
      const pain = Topic(HealthDomain.pain, 'Pain');
      const headache = Topic(HealthDomain.headache, 'Headache');
      const fatigue = Topic(HealthDomain.sleep, 'Fatigue');
      const none = Topic(HealthDomain.general, '');
      // Nothing new: nothing changes.
      expect(ChatRepository.mergeRefined([knee], [knee]), isNull);
      expect(ChatRepository.mergeRefined([knee], [pain]), isNull);
      // A missed complaint is added after the ones read.
      expect(ChatRepository.mergeRefined([knee], [knee, fatigue]), [
        knee,
        fatigue,
      ]);
      // On an entry without one, it leads.
      expect(ChatRepository.mergeRefined([none], [fatigue]), [fatigue]);
      // A bare "Pain" makes way for what hurts.
      expect(ChatRepository.mergeRefined([pain, fatigue], [headache]), [
        headache,
        fatigue,
      ]);
      // Not a complaint already dotted as a guess.
      expect(
        ChatRepository.mergeRefined([knee], [fatigue], guesses: [fatigue]),
        isNull,
      );
    });
  });

  group('at most two questions under an entry', () {
    ClarifyQuestion detail(String what, {Topic? topic}) => ClarifyQuestion(
      ClarifyKind.detail,
      topic ?? const Topic(HealthDomain.headache, 'Headache'),
      const [],
      what: what,
    );
    const pain = Topic(HealthDomain.pain, 'Pain');

    test('safety first, then where on the body map, then "what were you '
        'doing?", then what it is like, then when it started', () {
      final cause = ClarifyQuestion(ClarifyKind.cause, pain, const []);
      final alarm = ClarifyQuestion(
        ClarifyKind.alarmNow,
        pain,
        const [],
        what: 'chest',
      );
      final started = detail(SymptomDetails.started.id);
      final lasts = detail(SymptomDetails.lasts.id);
      final where = detail(SymptomDetails.headacheWhere.id);
      final context = detail(DetailQuestion.context);
      expect(Clarifier.capped('x', [started, lasts, cause]), [cause, started]);
      expect(Clarifier.capped('x', [started, where, context]), [
        where,
        context,
      ]);
      expect(Clarifier.capped('x', [started, cause, alarm]), [alarm, cause]);
      expect(
        Clarifier.capped('x', [started, lasts, where], done: {'detail:a:b'}),
        [where],
      );
      expect(
        Clarifier.capped('x', [started], done: {'detail:a:b', 'cause:c'}),
        isEmpty,
      );
    });

    test('an entry about pain gets two, not three', () async {
      final repo = ChatRepository(
        AssistantService(
          engine: () => null,
          guided: GuidedAssistant(translate: _t),
        ),
        SettingsRepository(),
      );
      final r = await repo.sendMessage(
        content: 'Pain is bad today',
        languageCode: 'en',
      );
      final open = repo.openQuestions(r.chat.chat);
      expect(open.length, lessThanOrEqualTo(Clarifier.maxQuestions));
      expect(open, isNotEmpty);
      // Answering one leaves room for one more, never a third.
      await repo.answerQuestion(
        r.chat.chat.id,
        open.first,
        ClarifyAnswer.notSure,
      );
      final after = repo.openQuestions(Database.getChatById(r.chat.chat.id)!);
      expect(after.length, lessThanOrEqualTo(1));
    });
  });

  group('the built-in lists read what the trial missed', () {
    final service = AssistantService(engine: () => null);
    final finder = ComplaintFinder(guide: JournalGuide());

    for (final (text, lang) in [
      ('Head is killing me tbh', 'en'),
      ('hedache again behind my eyes', 'en'),
      ('pounding head', 'en'),
      ('headaches again', 'en'),
      ('kop doet zeer', 'nl'),
      ('mn kop doet zeer vandaag', 'nl'),
      ('bonkende kop', 'nl'),
    ]) {
      test('"$text" is a headache', () async {
        final c = await service.classify(
          text,
          languageCode: lang,
          useModel: false,
        );
        expect(c.domain, HealthDomain.headache);
        expect(c.others.where(ComplaintCounts.isComplaint), isEmpty);
        expect(
          (await finder.find(text)).map((f) => ComplaintCounts.keyOf(f.topic)),
          ['headache'],
        );
      });
    }

    for (final (text, lang, domain, key) in [
      ('Belly pain and gassy lol', 'en', HealthDomain.digestive, 'digestive'),
      (
        'Ice cream after dinner, toast with jam, stomach cramps this afternoon.',
        'en',
        HealthDomain.digestive,
        'digestive',
      ),
      ('Belly ache since lunch', 'en', HealthDomain.digestive, 'digestive'),
      (
        'Pijn in mn buik en winderig',
        'nl',
        HealthDomain.digestive,
        'digestive',
      ),
      (
        'zwart voor mn ogen bij opstaan',
        'nl',
        HealthDomain.headache,
        'dizziness',
      ),
      (
        'Even draaierig, thuisgewerkt',
        'nl',
        HealthDomain.headache,
        'dizziness',
      ),
      ('Duizelig op mijn werk', 'nl', HealthDomain.headache, 'dizziness'),
      ('Head rush when I stood up', 'en', HealthDomain.headache, 'dizziness'),
      ('Headache behind my eyes', 'en', HealthDomain.headache, 'headache'),
      ('Hoofdpijn achter mn ogen', 'nl', HealthDomain.headache, 'headache'),
    ]) {
      test('"$text" is $key', () async {
        final c = await service.classify(
          text,
          languageCode: lang,
          useModel: false,
        );
        expect(c.domain, domain);
        expect(
          (await finder.find(text)).map((f) => ComplaintCounts.keyOf(f.topic)),
          [key],
        );
      });
    }

    test('poor sleep and a belly ache in one entry are both kept', () async {
      final found = await finder.find(
        'Slept badly. Belly pain and gassy lol. Mac n cheese for tea',
      );
      expect(found.map((f) => ComplaintCounts.keyOf(f.topic)), [
        'sleep',
        'digestive',
      ]);
    });

    test('a cup of coffee ("kop koffie") is not a headache', () async {
      final found = await finder.find('Kop koffie gedronken, prima dag');
      expect(found.where((c) => c.domain == HealthDomain.headache), isEmpty);
    });

    test('"still going" names the complaint, not the body part', () {
      final en = _translator('en');
      const eye = Topic(HealthDomain.pain, 'Eye pain');
      final q = ClarifyQuestion(
        ClarifyKind.detail,
        eye,
        const [],
        what: DetailQuestion.context,
        variant: 'ongoing',
      );
      final text = en(
        SymptomDetails.contextQuestion.textKey(variant: 'ongoing'),
        args: {'name': Clarifier.nameIn(q, 'en', (k) => en(k))},
      );
      expect(text, startsWith('Your eye pain is still going.'));
      // "Your knee: which side?" still says where.
      final side = ClarifyQuestion(
        ClarifyKind.detail,
        const Topic(HealthDomain.pain, 'Knee pain'),
        const [],
        what: SymptomDetails.jointSide.id,
      );
      expect(Clarifier.nameIn(side, 'en', (k) => en(k)), 'knee');
      expect(
        Clarifier.complaintName(
          const Topic(HealthDomain.digestive, 'IBS'),
          (k) => k,
        ),
        'IBS',
      );
    });
  });
}
