import 'dart:convert';
import 'dart:io';

import 'package:advice_log/services/care_country.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/crisis_follow_up.dart';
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

/// After a remark about suicide or self-harm the app checks in gently;
/// low mood that lasts gets one calm line a day about support; a tight
/// chest from someone who logs panic is asked about, and only "my usual
/// panic, and it has passed" stops it counting as urgent.
void main() {
  // The numbers of the UK unless a test picks another country.
  setUp(() => CareCountry.debugOverride = CareCountry.uk);
  tearDown(() => CareCountry.debugOverride = null);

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
    dir = await Directory.systemTemp.createTemp('care_follow_up');
    await Database.initForTesting(dir.path);
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  group('the day after a remark about suicide or self-harm', () {
    for (final (lang, crisis, next, line) in [
      (
        'nl',
        'Soms denk ik dat iedereen beter af zou zijn zonder mij',
        'Slecht geslapen, vaak wakker geworden',
        'een crisislijn in je land',
      ),
      (
        'en',
        "Sometimes I think everyone would be better off without me",
        'Slept badly, kept waking up',
        'a crisis line in your country',
      ),
    ]) {
      test('$lang: a gentle check first, with the lines, once', () async {
        if (lang == 'nl') CareCountry.debugOverride = CareCountry.nl;
        final t = _translator(lang);
        final r = repo(lang);
        final day1 = DateTime(2026, 12, 3, 22);
        final first = await withClock(
          Clock.fixed(day1),
          () => r.sendMessage(content: crisis, languageCode: lang),
        );
        expect(first.safety, SafetyLevel.crisis);
        // Today: "How are you doing now?", not "Yesterday: poor sleep".
        final day2 = DateTime(2026, 12, 4, 8);
        expect(
          withClock(Clock.fixed(day2), () => r.crisisToCheck()),
          hasLength(1),
        );
        final second = await withClock(
          Clock.fixed(day2),
          () => r.sendMessage(content: next, languageCode: lang),
        );
        final reply = second.chat.messages.last.content;
        expect(reply, startsWith(t('guided.crisis_check')));
        expect(reply, contains(line));
        expect(reply, contains(lang == 'nl' ? 'huisarts' : 'GP'));
        // No "anything bothering you, or all good?" after it.
        expect(reply, isNot(contains(t('guided.check_in'))));
        // Stored is not read: it stays open until the entry was on screen.
        expect(
          withClock(Clock.fixed(day2), () => r.crisisToCheck()),
          hasLength(1),
        );
        await r.crisisCheckShown(second.chat.chat.id);
        // Once: the next entry is an ordinary one again.
        final third = await withClock(
          Clock.fixed(day2.add(const Duration(hours: 2))),
          () => r.sendMessage(content: next, languageCode: lang),
        );
        expect(
          third.chat.messages.last.content,
          isNot(contains(t('guided.crisis_check'))),
        );
        expect(withClock(Clock.fixed(day2), () => r.crisisToCheck()), isEmpty);
      });
    }

    test('answered on Today: the update is kept, not asked again', () async {
      final r = repo('en');
      final at = DateTime(2026, 12, 3, 22);
      final first = await withClock(
        Clock.fixed(at),
        () =>
            r.sendMessage(content: 'I want to end my life', languageCode: 'en'),
      );
      final id = first.chat.chat.id;
      final later = at.add(const Duration(hours: 10));
      expect(
        withClock(Clock.fixed(later), () => r.crisisToCheck()),
        hasLength(1),
      );
      await r.answerCrisisCheck(id, 'Update: about the same today.');
      expect(CrisisFollowUp.checked, contains(id));
      expect(withClock(Clock.fixed(later), () => r.crisisToCheck()), isEmpty);
      // After three days it is no longer asked either.
      expect(
        CrisisFollowUp.due(
          first.chat.chat,
          at.add(const Duration(days: 4)),
          done: const {},
        ),
        isFalse,
      );
    });
  });

  group('low mood that lasts: one calm line a day', () {
    test('nl (Belgium): weeks, with the huisarts and a crisis line', () async {
      CareCountry.debugOverride = CareCountry.be;
      final r = repo('nl');
      final t = _translator('nl');
      final first = await r.sendMessage(
        content: 'Ik voel me al weken somber en heb nergens zin in',
        languageCode: 'nl',
      );
      final reply = first.chat.messages.last.content;
      expect(reply, contains(t('guided.mood_support_weeks')));
      expect(reply, contains('een crisislijn in je land'));
      expect(reply, isNot(contains('1813')));
      // Once a day.
      final again = await r.sendMessage(
        content: 'Nog steeds somber, al weken',
        languageCode: 'nl',
      );
      expect(
        again.chat.messages.last.content,
        isNot(contains(t('guided.mood_support_weeks'))),
      );
    });

    test(
      'en: low on three days; a new parent hears of the health visitor',
      () async {
        final r = repo('en');
        final t = _translator('en');
        for (final (day, said) in [
          (1, 'Feeling low today'),
          (2, 'Feeling down again, the baby was up all night'),
        ]) {
          final reply = await withClock(
            Clock.fixed(DateTime(2026, 12, day, 9)),
            () => r.sendMessage(content: said, languageCode: 'en'),
          );
          expect(
            reply.chat.messages.last.content,
            isNot(contains(t('guided.mood_support_days'))),
          );
        }
        final third = await withClock(
          Clock.fixed(DateTime(2026, 12, 3, 9)),
          () => r.sendMessage(
            content: 'Feeling really low again, the baby is teething',
            languageCode: 'en',
          ),
        );
        final reply = third.chat.messages.last.content;
        expect(reply, contains(t('guided.mood_support_days')));
        expect(reply, contains('a crisis line in your country'));
        expect(reply, contains(t('guided.mood_support_parent')));
      },
    );
  });

  group('a tight chest from someone who logs panic', () {
    const sam =
        "it's not pain in my chest, more tight and fluttery like I can't get "
        "a proper breath, I get it when I'm panicky. it eased off after about "
        '20 mins sitting in the car';

    Future<String> panicEntry(
      ChatRepository r, {
      bool panicBefore = true,
    }) async {
      if (panicBefore) {
        await withClock(
          Clock.fixed(DateTime(2026, 12, 1, 9)),
          () => r.sendMessage(
            content: 'Had a panic attack on the bus, felt anxious all day',
            languageCode: 'en',
          ),
        );
      }
      return withClock(Clock.fixed(DateTime(2026, 12, 4, 9)), () async {
        final first = await r.sendMessage(
          content: 'stomach churning after a row at work, chest feels tight',
          languageCode: 'en',
        );
        final alarm = await r.sendMessage(
          chatId: first.chat.chat.id,
          content: sam,
          languageCode: 'en',
        );
        // The urgent reply stays exactly as it is.
        expect(alarm.safety, SafetyLevel.emergency);
        expect(
          alarm.chat.messages.last.content,
          _translator('en')('guided.emergency'),
        );
        return first.chat.chat.id;
      });
    }

    test('panic logged before: still urgent, never talked down', () async {
      final r = repo('en');
      final id = await panicEntry(r);
      final chat = Database.getChatById(id)!;
      final after = await r.getChatWithMessages(id);
      expect(r.safetyFor(after), SafetyLevel.emergency);
      expect(r.alarmOf(chat), isNotNull);
      // Only "is it happening now?", never "is this your usual panic?".
      expect(
        r.alarmQuestions(chat).map((q) => q.kind),
        everyElement(ClarifyKind.alarmNow),
      );
    });
  });
}
