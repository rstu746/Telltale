import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_severity.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/entry_receipt.dart';
import 'package:advice_log/services/gp_report.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:advice_log/services/user_words.dart';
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

String _label(Topic t) => t.label((k) => k);

Set<String> _counted(Chat c) => {
  for (final k in ComplaintCounts.entryKeys(c, label: _label)) k.key,
};

void main() {
  late Directory dir;

  ChatRepository repo() => ChatRepository(
    AssistantService(
      engine: () => null,
      guided: GuidedAssistant(translate: _translator('en')),
      guide: JournalGuide(translate: _translator('en')),
      answers: () async =>
          AnswerLibrary.fromJson(File(AnswerLibrary.asset).readAsStringSync()),
    ),
    SettingsRepository(),
  );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('receipt');
    await Database.initForTesting(dir.path);
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  group('the receipt', () {
    test("Chloe's 4 Dec line: migraine 8/10, vomiting, period day", () async {
      final r = repo();
      final turn = await r.sendMessage(
        content:
            'here we go. menstrual migraine, throbbing both sides 8/10, '
            'vomited once',
        languageCode: 'en',
      );
      final receipt = r.receiptFor(turn.chat.chat);
      expect(receipt.question, isFalse);
      final complaints = receipt.complaints;
      expect(complaints.first.topic!.tag, 'Migraine');
      expect(complaints.first.severity, 8);
      expect(complaints.first.status, EpisodeStatus.fresh);
      expect(complaints.map((c) => c.topic!.domain), [
        HealthDomain.headache,
        HealthDomain.digestive,
      ]);
      expect(receipt.items.any((i) => i.kind == ReceiptKind.period), isTrue);
      // Severity was given: nothing to ask.
      expect(receipt.followUp, isNull);
      expect(receipt.text, contains('menstrual migraine'));
      final confirmed = await r.confirmClassification(turn.chat.id);
      expect(r.receiptFor(confirmed.chat).complaints, hasLength(2));
    });

    test('negations are shown and not stored', () async {
      final r = repo();
      final turn = await r.sendMessage(
        content: 'Bad headache today, no chest pain or dizziness',
        languageCode: 'en',
      );
      final chat = turn.chat.chat;
      expect(chat.topics.map((t) => t.tag), ['Headache']);
      final receipt = r.receiptFor(chat);
      expect(receipt.notLogged, ['chest pain', 'dizziness']);
      // The one follow-up: the missing severity.
      expect(receipt.followUp, ReceiptFollowUp.severity);
    });

    test('no follow-up after a reading', () async {
      final r = repo();
      final turn = await r.sendMessage(
        content: 'bp 138/86 this morning',
        languageCode: 'en',
      );
      final receipt = r.receiptFor(turn.chat.chat);
      expect(receipt.readings, hasLength(1));
      expect(receipt.followUp, isNull);
    });

    test('negatedSymptoms reads lists after a no', () {
      expect(TextUtils.negatedSymptoms("I don't have a fever or a cough"), [
        'fever',
        'cough',
      ]);
      expect(TextUtils.negatedSymptoms('geen koorts, wel hoofdpijn'), [
        'koorts',
      ]);
      expect(TextUtils.negatedSymptoms('No idea why I am so tired'), isEmpty);
    });
  });

  test('a pure question gets no chips', () async {
    final r = repo();
    final turn = await r.sendMessage(
      content: 'How often did I have a headache this month?',
      languageCode: 'en',
    );
    final receipt = r.receiptFor(turn.chat.chat);
    expect(receipt.question, isTrue);
    expect(receipt.items, isEmpty);
  });

  test('an entry with a guess is one to check before sharing', () async {
    final r = repo();
    final turn = await r.sendMessage(
      content: 'Headache after a long day',
      languageCode: 'en',
    );
    final chat = turn.chat.chat.copyWith(
      classificationConfirmed: true,
      guessTopics: const [Topic(HealthDomain.headache, 'Dizziness')],
    );
    expect(ReportReview.isUnsure(chat, turn.chat.messages), isTrue);
    expect(
      ReportReview.isUnsure(
        chat.copyWith(guessTopics: const []),
        turn.chat.messages,
      ),
      isFalse,
    );
  });

  group('guesses', () {
    test('a complaint the words do not name is a guess', () {
      final split = TopicConfidence.split(const [
        Topic(HealthDomain.headache, 'Headache'),
        Topic(HealthDomain.headache, 'Dizziness'),
      ], 'Headache after a long day');
      expect(split.sure.map((t) => t.tag), ['Headache']);
      expect(split.guesses.map((t) => t.tag), ['Dizziness']);
      // Named later: sure.
      final later = TopicConfidence.split(
        split.sure,
        'Headache after a long day and now I feel dizzy',
        guesses: split.guesses,
      );
      expect(later.sure.map((t) => t.tag), ['Headache', 'Dizziness']);
      expect(later.guesses, isEmpty);
    });

    test('a dotted guess counts nowhere until it is kept', () async {
      final r = repo();
      final turn = await r.sendMessage(
        content: 'Headache after a long day',
        languageCode: 'en',
      );
      final guess = const Topic(HealthDomain.headache, 'Dizziness');
      final chat = turn.chat.chat.copyWith(guessTopics: [guess]);
      await Database.updateChat(chat);
      expect(_counted(chat), {'headache'});
      expect(r.receiptFor(chat).guesses.single.topic, guess);
      final kept = await r.settleGuess(chat.id, guess, keep: true);
      expect(_counted(kept.chat), {'headache', 'dizziness'});
      expect(r.receiptFor(kept.chat).guesses, isEmpty);
    });
  });

  group('corrections', () {
    test('rename, remember the words, severity: every count follows', () async {
      final r = repo();
      final turn = await r.sendMessage(
        content: 'Stomach cramps again, took ibuprofen',
        languageCode: 'en',
      );
      final chat = turn.chat.chat;
      final stomach = chat.topics.first;
      expect(ComplaintCounts.keyOf(stomach), 'digestive');
      const cramps = Topic(HealthDomain.pain, 'Period cramps');
      final after = await r.correctItem(
        chat.id,
        ReceiptCorrection(
          stomach,
          renamed: cramps,
          severity: 6,
          phrase: 'stomach cramps',
        ),
      );
      expect(after.chat.topics.first, cramps);
      expect(_counted(after.chat), isNot(contains('digestive')));
      expect(
        ComplaintSeverity.of(
          after.chat,
          r.userWords(after.chat),
          label: _label,
        ).values,
        [6],
      );
      // The next entry in the same words is read the user's way.
      expect(UserWords.all, contains('stomach cramps'));
      final next = await r.sendMessage(
        content: 'Stomach cramps this morning',
        languageCode: 'en',
      );
      expect(next.chat.chat.topics.first, cramps);
    });

    test('remove and part of a condition', () async {
      final r = repo();
      final turn = await r.sendMessage(
        content: 'Migraine and a stiff neck',
        languageCode: 'en',
      );
      final chat = turn.chat.chat;
      final migraine = chat.topics.first;
      final linked = await r.correctItem(
        chat.id,
        ReceiptCorrection(migraine, condition: 'Migraine'),
      );
      expect(
        r.receiptFor(linked.chat).complaints.first.status,
        EpisodeStatus.condition,
      );
      final neck = linked.chat.topics.firstWhere((t) => t != migraine);
      final removed = await r.correctItem(
        chat.id,
        ReceiptCorrection(neck, remove: true),
      );
      expect(removed.chat.topics, [migraine]);
    });
  });
}
