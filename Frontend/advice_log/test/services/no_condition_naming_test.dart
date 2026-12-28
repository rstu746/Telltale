import 'dart:convert';
import 'dart:io';

import 'package:advice_log/services/care_country.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/message.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

typedef _Translate = String Function(String, {Map<String, String>? args});

_Translate _translator(String lang) {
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

/// Naming a likely condition ("sounds like a cold", "dat klinkt als een
/// verkoudheid") is an indicative diagnosis for lay users (MHRA
/// symptom-checker guidance), with or without a disclaimer. Replies
/// describe what was logged and where to go, never what it is.
final RegExp _naming = RegExp(
  r'sounds like|looks like|klinkt als|lijkt op|waarschijnlijk|probably|'
  r'likely|\bcold\b|colds|flu\b|verkoudheid|verkouden|griep|migraine',
  caseSensitive: false,
);

/// A model that guesses what it is, as small models like to.
class _GuessingEngine implements LlmEngine {
  _GuessingEngine(this.reply, {this.location = LlmLocation.device});

  final String reply;

  @override
  final LlmLocation location;

  @override
  String get displayName => 'Guessing';

  @override
  Future<String> chat({
    required String system,
    required List<LlmTurn> history,
    double? temperature,
    int? maxOutputTokens,
    void Function(String partial)? onPartial,
  }) async => reply;

  @override
  Future<Map<String, dynamic>> json({
    required String system,
    required String prompt,
    required Map<String, dynamic> schema,
    int? maxOutputTokens,
  }) async => {};
}

void main() {
  // The numbers of the UK unless a test picks another country.
  setUp(() => CareCountry.debugOverride = CareCountry.uk);
  tearDown(() => CareCountry.debugOverride = null);

  late Directory dir;
  final en = _translator('en');
  final nl = _translator('nl');

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_naming');
    await Database.initForTesting(dir.path);
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  ChatRepository repo(_Translate t) => ChatRepository(
    AssistantService(
      engine: () => null,
      guided: GuidedAssistant(translate: t),
      guide: JournalGuide(translate: t),
    ),
    SettingsRepository(),
  );

  group('a cold-like entry is noted, never what it is', () {
    test('English', () async {
      final turn = await repo(en).sendMessage(
        content: 'Blocked nose, sore throat and a cough since Tuesday',
        languageCode: 'en',
      );
      final reply = turn.chat.messages.last.content;
      expect(reply, contains(en('guide.settle')));
      expect(reply, isNot(matches(_naming)), reason: reply);
    });

    test('Dutch', () async {
      final turn = await repo(nl).sendMessage(
        content: 'Verstopte neus, keelpijn en hoesten sinds dinsdag',
        languageCode: 'nl',
      );
      final reply = turn.chat.messages.last.content;
      expect(reply, contains(nl('guide.settle')));
      expect(reply, isNot(matches(_naming)), reason: reply);
    });

    test('later today: noted with the earlier entry, no cause', () async {
      final r = repo(en);
      await r.sendMessage(
        content: 'Kept waking up, blocked nose and a sore throat',
        languageCode: 'en',
      );
      final turn = await r.sendMessage(
        content: 'Still tired and a bit dizzy this afternoon',
        languageCode: 'en',
      );
      final reply = turn.chat.messages.last.content;
      expect(reply, isNot(matches(_naming)), reason: reply);
      expect(reply, isNot(contains('still be')));
    });

    for (final (lang, said, guess) in [
      (
        'en',
        'Blocked nose and a sore throat since Tuesday',
        'Sounds like a cold. Noted since Tuesday.',
      ),
      (
        'nl',
        'Verstopte neus en keelpijn sinds dinsdag',
        'Dat klinkt als een verkoudheid. Genoteerd sinds dinsdag.',
      ),
    ]) {
      test('a model guess is left out ($lang)', () async {
        final t = lang == 'en' ? en : nl;
        // Cloud location: the on-device model's Dutch is replaced by the
        // curated text anyway.
        final reply =
            await AssistantService(
              engine: () => _GuessingEngine(guess, location: LlmLocation.cloud),
              guided: GuidedAssistant(translate: t),
              guide: JournalGuide(translate: t),
            ).reply(
              chat: Chat(id: 'c', title: 'Entry', createdAt: DateTime(2026)),
              history: [
                Message(
                  chatId: 'c',
                  content: said,
                  timestamp: DateTime(2026),
                  isByUser: true,
                ),
              ],
              profile: const UserProfile(),
              related: const [],
              safety: SafetyLevel.none,
              languageCode: lang,
            );
        expect(reply.text, isNot(matches(_naming)), reason: reply.text);
      });
    }
  });

  group('"is this a cold?" gets a kind "can\'t say"', () {
    test('English, with the offer to add it to the list', () async {
      final r = repo(en);
      final turn = await r.sendMessage(
        content:
            'Blocked nose and a sore throat since Tuesday. Is this a cold?',
        languageCode: 'en',
      );
      final reply = turn.chat.messages.last.content;
      expect(reply, startsWith(en('guided.cannot_say')));
      expect(reply, contains('pharmacist or your GP'));
      expect(reply, contains('an out-of-hours doctor'));
      expect(reply, endsWith(en('questions.add_offer')));
      final rest = reply.replaceFirst(en('guided.cannot_say'), '');
      expect(rest, isNot(matches(_naming)), reason: reply);
      // Logged as usual.
      final saved = await r.getChatWithMessages(turn.chat.chat.id);
      expect(
        saved.messages.where((m) => m.isByUser).single.content,
        contains('Blocked nose'),
      );
    });

    test('Dutch, with the offer to add it to the list', () async {
      final r = repo(nl);
      final turn = await r.sendMessage(
        content: 'Verstopte neus en keelpijn sinds dinsdag, is dit griep?',
        languageCode: 'nl',
      );
      final reply = turn.chat.messages.last.content;
      expect(reply, startsWith(nl('guided.cannot_say')));
      expect(reply, contains('apotheker of huisarts'));
      expect(reply, endsWith(nl('questions.add_offer')));
      final rest = reply.replaceFirst(nl('guided.cannot_say'), '');
      expect(rest, isNot(matches(_naming)), reason: reply);
      final saved = await r.getChatWithMessages(turn.chat.chat.id);
      expect(saved.messages.where((m) => m.isByUser), hasLength(1));
    });

    test('nothing described yet: asks what they feel', () async {
      final turn = await repo(
        nl,
      ).sendMessage(content: 'Is dit migraine?', languageCode: 'nl');
      expect(
        turn.chat.messages.last.content,
        '${nl('guided.cannot_say')}\n\n${nl('questions.add_offer')}',
      );
    });

    test('the questions it recognises, and what it leaves alone', () {
      final safety = SafetyService();
      for (final q in [
        'Is this a cold?',
        'is it just a cold or flu',
        'Could this be hay fever?',
        'Do I have flu?',
        'Have I got a UTI?',
        'Does it sound like a migraine?',
        'Is my headache from my cold?',
        'Is dit migraine?',
        'Kan het griep zijn?',
        'Zou dit een blaasontsteking kunnen zijn?',
        'Heb ik griep?',
        'Ben ik verkouden?',
        'Lijkt dit op hooikoorts?',
      ]) {
        expect(safety.diagnosisKind(q), DiagnosisKind.everyday, reason: q);
      }
      for (final q in [
        'I have a cold and slept badly',
        'I think it is a cold',
        'Is it cold outside?',
        'Is it the flu jab making me tired?',
        'Nu heb ik weer migraine',
        'Ik ben verkouden',
        'Blocked nose and a sore throat',
      ]) {
        expect(safety.diagnosisKind(q), isNull, reason: q);
      }
      // Serious ones keep their own reply.
      expect(safety.diagnosisKind('Is this cancer?'), DiagnosisKind.physical);
      expect(
        safety.withoutEverydayQuestion('Sore throat, is this a cold?'),
        'sore throat',
      );
    });
  });
}
