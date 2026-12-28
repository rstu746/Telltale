import 'dart:convert';
import 'dart:io';

import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/alarm_review.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/care_country.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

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

/// Roadmap item 7 through the whole turn: Jordan's racing heart, the
/// back-pain red flags by name, "do you have it now?" with its Yes and No,
/// and "This wasn't an emergency" with its dated note.
void main() {
  late Directory dir;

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

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('alarm_review');
    await Database.initForTesting(dir.path);
  });
  tearDown(() async {
    CareCountry.debugOverride = null;
    await Hive.close();
    await dir.delete(recursive: true);
  });

  group("Jordan: heart racing, can't catch their breath", () {
    for (final (lang, country, text, number) in [
      (
        'en',
        CareCountry.uk,
        "My heart is racing and I can't catch my breath",
        'your local emergency number',
      ),
      (
        'nl',
        CareCountry.nl,
        'Mijn hart gaat tekeer en ik kan niet op adem komen',
        'het alarmnummer',
      ),
    ]) {
      test('$lang: the urgent text, the same words in $country', () async {
        CareCountry.debugOverride = country;
        final t = _translator(lang);
        final r = repo(lang);
        final result = await r.sendMessage(content: text, languageCode: lang);
        expect(result.safety, SafetyLevel.emergency);
        final reply = result.chat.messages.last.content;
        expect(reply, startsWith(t('guided.emergency')));
        expect(reply, contains(number));
        expect(r.alarmQuestions(result.chat.chat), isEmpty);
        expect(r.isAlarm(result.chat.chat), isTrue);
      });
    }
  });

  group('back pain: the red flags by name', () {
    for (final (lang, text, key, level) in [
      (
        'en',
        'Lower back pain and my groin feels numb',
        'back_cauda',
        SafetyLevel.emergency,
      ),
      (
        'nl',
        'Rugpijn en mijn kruis voelt doof',
        'back_cauda',
        SafetyLevel.emergency,
      ),
      (
        'en',
        "My back is killing me and since this morning I can't pee",
        'back_cauda',
        SafetyLevel.emergency,
      ),
      (
        'nl',
        'Rugpijn en ik kan niet meer plassen',
        'back_cauda',
        SafetyLevel.emergency,
      ),
      (
        'en',
        'Sciatica and my left leg is getting weaker every day',
        'back_weakness',
        SafetyLevel.none,
      ),
      (
        'nl',
        'Rugpijn en mijn been wordt steeds krachtelozer',
        'back_weakness',
        SafetyLevel.none,
      ),
      (
        'en',
        'My back pain wakes me at night and I have lost weight without '
            'trying',
        'back_night',
        SafetyLevel.none,
      ),
      (
        'nl',
        "Rugpijn die me 's nachts wakker houdt, en ik ben 5 kilo afgevallen",
        'back_night',
        SafetyLevel.none,
      ),
    ]) {
      test('$lang $key: "$text"', () async {
        CareCountry.debugOverride = lang == 'nl'
            ? CareCountry.nl
            : CareCountry.uk;
        final t = _translator(lang);
        final result = await repo(
          lang,
        ).sendMessage(content: text, languageCode: lang);
        expect(result.safety, level);
        expect(
          result.chat.messages.last.content,
          startsWith(t('safety2.$key')),
        );
      });
    }

    test('said again in the entry: shorter', () async {
      CareCountry.debugOverride = CareCountry.uk;
      final t = _translator('en');
      final r = repo('en');
      final first = await r.sendMessage(
        content: 'Sciatica and my left leg is getting weaker every day',
        languageCode: 'en',
      );
      final second = await r.sendMessage(
        chatId: first.chat.chat.id,
        content: 'And the leg is still getting worse',
        languageCode: 'en',
      );
      expect(
        second.chat.messages.last.content,
        startsWith(t('safety2.back_again')),
      );
    });
  });

  group('ask when unsure: "do you have it now?"', () {
    for (final (lang, text) in [
      ('en', 'I had chest pain yesterday'),
      ('nl', 'Gisteren had ik pijn op de borst'),
    ]) {
      test('$lang: asked, with the banner until answered', () async {
        CareCountry.debugOverride = CareCountry.uk;
        final t = _translator(lang);
        final r = repo(lang);
        final result = await r.sendMessage(content: text, languageCode: lang);
        // The banner stays until they answer: the safe default.
        expect(result.safety, SafetyLevel.emergency);
        final reply = result.chat.messages.last.content;
        expect(
          reply,
          startsWith(
            t('safety2.unsure_reply', args: {'what': t('safety2.what_chest')}),
          ),
        );
        expect(reply, isNot(contains(t('guided.emergency'))));
        final questions = r.alarmQuestions(result.chat.chat);
        expect(questions, hasLength(1));
        expect(questions.single.kind, ClarifyKind.alarmNow);
        expect(questions.single.what, 'chest');
        expect(AlarmReview.pending(result.chat.chat.id), isTrue);
      });

      test('$lang: yes, I have it now: the emergency text', () async {
        CareCountry.debugOverride = CareCountry.uk;
        final t = _translator(lang);
        final r = repo(lang);
        final result = await r.sendMessage(content: text, languageCode: lang);
        final id = result.chat.chat.id;
        final q = r.alarmQuestions(result.chat.chat).single;
        final after = await r.answerQuestion(
          id,
          q,
          ClarifyAnswer.alarmYes,
          languageCode: lang,
        );
        expect(after.messages.last.content, t('guided.emergency'));
        expect(
          after.messages.last.content,
          contains(lang == 'nl' ? 'alarmnummer' : 'emergency number'),
        );
        expect(r.safetyFor(after), SafetyLevel.emergency);
        expect(r.isAlarm(after.chat), isTrue);
        expect(r.alarmQuestions(after.chat), isEmpty);
        expect(r.alarmNote(id), isNull);
      });

      test('$lang: no, it has gone: nothing alarming is logged', () async {
        CareCountry.debugOverride = CareCountry.uk;
        final t = _translator(lang);
        final r = repo(lang);
        final at = DateTime(2026, 12, 3, 9);
        final result = await withClock(
          Clock.fixed(at),
          () => r.sendMessage(content: text, languageCode: lang),
        );
        final id = result.chat.chat.id;
        final q = r.alarmQuestions(result.chat.chat).single;
        final after = await withClock(
          Clock.fixed(at),
          () => r.answerQuestion(
            id,
            q,
            ClarifyAnswer.alarmNo,
            languageCode: lang,
          ),
        );
        expect(after.messages.last.content, t('safety2.answer_no'));
        expect(r.safetyFor(after), SafetyLevel.none);
        expect(r.isAlarm(after.chat), isFalse);
        expect(r.alarmsIn([after.chat]), isEmpty);
        expect(r.alarmQuestions(after.chat), isEmpty);
        expect(
          r.alarmNote(id),
          t('safety2.said_no_note', args: {'date': '3 Dec 2026'}),
        );
        // Chest pain written after it counts again.
        final again = await r.sendMessage(
          chatId: id,
          content: lang == 'nl'
              ? 'Ik heb nu pijn op de borst'
              : 'I have chest pain now',
          languageCode: lang,
        );
        expect(again.safety, SafetyLevel.emergency);
        expect(r.isAlarm(again.chat.chat), isTrue);
      });
    }

    test('not asked when the alarm is clearly now', () async {
      final r = repo('en');
      final result = await r.sendMessage(
        content: 'I have chest pain and it spreads to my left arm',
        languageCode: 'en',
      );
      expect(r.alarmQuestions(result.chat.chat), isEmpty);
      expect(AlarmReview.pending(result.chat.chat.id), isFalse);
    });
  });

  group("This wasn't an emergency", () {
    for (final (lang, text) in [
      ('en', 'Crushing chest pain after lifting the sofa, gone after a rest'),
      ('nl', 'Drukkend gevoel op mijn borst na het tillen, na rust weer weg'),
    ]) {
      test('$lang: off the report, the list and the counts; a dated note '
          'stays on the entry', () async {
        CareCountry.debugOverride = CareCountry.uk;
        final t = _translator(lang);
        final r = repo(lang);
        final at = DateTime(2026, 12, 4, 20);
        final result = await withClock(
          Clock.fixed(at),
          () => r.sendMessage(content: text, languageCode: lang),
        );
        final id = result.chat.chat.id;
        expect(r.safetyFor(result.chat), SafetyLevel.emergency);
        expect(r.isAlarm(result.chat.chat), isTrue);
        final after = await withClock(
          Clock.fixed(at.add(const Duration(minutes: 5))),
          () => r.dismissAlarm(id),
        );
        expect(r.safetyFor(after), SafetyLevel.none);
        expect(r.isAlarm(after.chat), isFalse);
        expect(r.alarmsIn([after.chat]), isEmpty);
        expect(r.alarmOf(after.chat), isNull);
        // The audit note, with the date, on the entry.
        expect(
          r.alarmNote(id),
          t('safety2.dismissed_note', args: {'date': '4 Dec 2026'}),
        );
        final review = AlarmReview.of(id)!;
        expect(review.status, AlarmStatus.dismissed);
        expect(review.at, at.add(const Duration(minutes: 5)));
        // The messages themselves are kept as they were.
        expect(after.messages.first.content, text);
      });
    }

    test('a remark about suicide or self-harm is never cleared', () async {
      final r = repo('en');
      final result = await r.sendMessage(
        content: 'I want to end my life',
        languageCode: 'en',
      );
      final after = await r.dismissAlarm(result.chat.chat.id);
      expect(r.safetyFor(after), SafetyLevel.crisis);
      expect(r.isAlarm(after.chat), isTrue);
    });
  });
}
