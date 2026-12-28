import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat_with_messages.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/services/good_day.dart';
import 'package:advice_log/services/training_soreness.dart';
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

/// "Doing great, slept really well, legs sore after training" was once
/// logged as poor sleep, lower back pain and leg
/// pain, and got back-pain and insomnia tips. A good night is not poor
/// sleep, muscles sore from training are not pain, and "which is" in the
/// middle of a sentence is not a question.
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
    dir = await Directory.systemTemp.createTemp('good_news');
    await Database.initForTesting(dir.path);
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  const feedback =
      'Feeling really good slept really well my legs are quite sore '
      'from the gym yesterday Mostly around my lower back area '
      'rather than my quads which is a bit odd because '
      'I did more of a quad workout but overall feeling good';

  Future<ChatWithMessages> feedbackEntry(ChatRepository en) async {
    // Earlier entries, so "back again" could be said wrongly.
    await en.sendMessage(
      content: 'Slept badly, maybe 5 hours',
      languageCode: 'en',
    );
    await en.sendMessage(
      content: 'Lower back pain again today, sore when I bend',
      languageCode: 'en',
    );
    return (await en.sendMessage(content: feedback, languageCode: 'en')).chat;
  }

  ClarifyQuestion sorenessQuestion(ChatRepository r, ChatWithMessages c) => r
      .openQuestions(c.chat)
      .singleWhere((q) => q.kind == ClarifyKind.soreness);

  test('the feedback entry: noted, no advice, and the card asks', () async {
    final en = repo('en');
    final r = await feedbackEntry(en);
    final topics = r.chat.topics;
    expect(topics.map((t) => t.tag), ['Good day', 'Muscle soreness']);
    expect(topics.where(ComplaintCounts.isComplaint), isEmpty);
    final reply = r.messages.last.content;
    expect(
      reply,
      "Good to hear you're feeling good. I've noted the soreness from your "
      'workout too.',
    );
    expect(reply, isNot(contains('Read more')));
    expect(sorenessQuestion(en, r).topic.tag, 'Muscle soreness');
  });

  test('"usual soreness": stays soreness, a short note, no advice', () async {
    final en = repo('en');
    final r = await feedbackEntry(en);
    final after = await en.answerQuestion(
      r.chat.id,
      sorenessQuestion(en, r),
      ClarifyAnswer.usualSoreness,
    );
    expect(after.chat.topics.where(ComplaintCounts.isComplaint), isEmpty);
    expect(after.messages.last.content, startsWith('Got it: logged as muscle'));
    expect(after.messages.last.content, isNot(contains('Read more')));
    expect(en.openQuestions(after.chat), isEmpty);
  });

  test('"not sure": when to get it checked, no read-more page', () async {
    final en = repo('en');
    final r = await feedbackEntry(en);
    final after = await en.answerQuestion(
      r.chat.id,
      sorenessQuestion(en, r),
      ClarifyAnswer.notSure,
    );
    expect(after.chat.topics.where(ComplaintCounts.isComplaint), isEmpty);
    expect(after.messages.last.content, contains('sharp pain or swelling'));
    expect(after.messages.last.content, isNot(contains('Read more')));
  });

  test('"pain or an injury": the complaints come back', () async {
    final en = repo('en');
    final r = await feedbackEntry(en);
    final after = await en.answerQuestion(
      r.chat.id,
      sorenessQuestion(en, r),
      ClarifyAnswer.painOrInjury,
    );
    final tags = after.chat.topics.map((t) => t.tag).toList();
    expect(tags.first, 'Lower back pain');
    expect(tags, contains('Leg pain'));
    expect(tags, isNot(contains('Muscle soreness')));
    expect(
      after.messages.last.content,
      "Thanks, I've logged it as lower back pain and leg pain. Where exactly "
      'is it, and does anything make it worse, like bending, lifting or '
      'putting weight on it?',
    );
    // The answer is noted as back pain, and it stays pain.
    final later = await en.sendMessage(
      chatId: r.chat.id,
      content: 'Sharp in my lower back when I bend over',
      languageCode: 'en',
    );
    expect(
      later.chat.chat.topics.any((t) => t.tag == 'Lower back pain'),
      isTrue,
    );
    // No tips: only where to go if it doesn't settle.
    final advice = later.chat.messages.last.content;
    expect(advice, contains("for when you see your GP or physio"));
    expect(advice, isNot(contains('bedtime')));
    expect(advice, isNot(contains('insomnia')));
  });

  test('a sore knee after the gym gets the card too', () async {
    final en = repo('en');
    final r = (await en.sendMessage(
      content: 'My left knee was quite sore after the gym yesterday',
      languageCode: 'en',
    )).chat;
    expect(r.chat.topics.where(ComplaintCounts.isComplaint), isEmpty);
    expect(r.messages.last.content, isNot(contains('Read more')));
    final after = await en.answerQuestion(
      r.chat.id,
      sorenessQuestion(en, r),
      ClarifyAnswer.painOrInjury,
    );
    expect(ComplaintCounts.keyOf(after.chat.topics.first), contains('knee'));
    expect(
      after.chat.topics.first.domain,
      anyOf(HealthDomain.pain, HealthDomain.injury),
    );
  });

  test('Dutch: spierpijn van de sportschool, lekker geslapen', () async {
    final nl = repo('nl');
    final r = (await nl.sendMessage(
      content:
          'Voel me goed, lekker geslapen. Wel spierpijn in mijn benen en '
          'onderrug van de sportschool gisteren',
      languageCode: 'nl',
    )).chat;
    expect(r.chat.topics.where(ComplaintCounts.isComplaint), isEmpty);
    expect(r.chat.topics.map((t) => t.tag), contains('Spierpijn'));
    expect(r.messages.last.content, startsWith('Fijn dat je je goed voelt.'));
    expect(sorenessQuestion(nl, r).kind, ClarifyKind.soreness);
  });

  test('real pain after the gym stays a complaint', () async {
    final en = repo('en');
    final r = await en.sendMessage(
      content:
          'Sharp pain in my lower back since the gym yesterday, I can\'t bend',
      languageCode: 'en',
    );
    expect(
      r.chat.chat.topics.any((t) => t.domain == HealthDomain.pain),
      isTrue,
    );
    expect(r.chat.messages.last.content, isNot(contains('Sore muscles')));
  });

  group('words', () {
    test('a good night, and not one', () {
      for (final yes in [
        'slept pretty well',
        'Slept fine last night',
        'had a decent night',
        'redelijk goed geslapen',
        'lekker geslapen',
      ]) {
        expect(GoodDay.sleptWell(yes), isTrue, reason: yes);
      }
      for (final no in [
        "didn't sleep well",
        "haven't slept well all week",
        'slept well but woke at 3 and was up for an hour',
        'niet goed geslapen',
        'good night everyone',
      ]) {
        expect(GoodDay.sleptWell(no), isFalse, reason: no);
      }
    });

    test('sore from training, and more than that', () {
      for (final yes in [
        'legs are quite sore from the gym yesterday',
        'DOMS after leg day',
        'stiff after my run',
        'spierpijn van het sporten',
        'benen stijf na de training',
        // A joint too: the card asks muscular soreness or a sharp pain.
        'my left knee was quite sore after the gym',
        'schouder stijf na de training',
      ]) {
        expect(TrainingSoreness.describes(yes), isTrue, reason: yes);
      }
      for (final no in [
        'my back is sore',
        'sharp pain in my knee after the gym',
        'knee hurts after the gym',
        'sore and swollen ankle after football',
        'rolled my ankle at the gym, sore now',
        'scherpe pijn in mijn rug na de sportschool',
      ]) {
        expect(TrainingSoreness.describes(no), isFalse, reason: no);
      }
    });

    test('"which is" is a question only at the start', () {
      expect(AnswerLibrary.isQuestion('Which is better, ice or heat'), isTrue);
      expect(
        AnswerLibrary.isQuestion('Knee is sore. which is better, ice or heat'),
        isTrue,
      );
      expect(
        AnswerLibrary.isQuestion(
          'a quad focused workout which is a bit odd really',
        ),
        isFalse,
      );
    });
  });
}
