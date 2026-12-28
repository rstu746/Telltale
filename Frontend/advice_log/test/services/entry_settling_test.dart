import 'dart:io';

import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/message.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/entry_settling.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';

String _t(String key, {Map<String, String>? args}) => key;

final _start = DateTime(2026, 12, 5, 10, 42);

Message _m(String content, {bool user = true, int minute = 0}) => Message(
  chatId: 'c',
  content: content,
  isByUser: user,
  timestamp: _start.add(Duration(minutes: minute)),
);

void main() {
  setUpAll(() => initializeDateFormatting('en'));

  group('settledAt', () {
    test('a first reply that asks nothing settles the entry at once', () {
      final messages = [
        _m('Headache since this morning'),
        _m('Noted. Rest and drink water.', user: false),
      ];
      expect(EntrySettling.settledAt(messages), 1);
    });

    test('a question waits for the answer and the reply to it', () {
      final asked = [
        _m('Good breakfast, off to the gym'),
        _m('Any pain afterwards?', user: false),
      ];
      expect(EntrySettling.settledAt(asked), isNull);
      final answered = [...asked, _m('Knee was sore', minute: 30)];
      expect(EntrySettling.settledAt(answered), isNull);
      expect(EntrySettling.answering(answered), isTrue);
      final replied = [...answered, _m('Noted.', user: false, minute: 30)];
      expect(EntrySettling.settledAt(replied), 3);
      expect(EntrySettling.answering(replied), isFalse);
    });

    test('topics set by the user, or an hour without an answer, settle', () {
      final asked = [
        _m('Good breakfast, off to the gym'),
        _m('Any pain afterwards?', user: false),
      ];
      expect(EntrySettling.settledAt(asked, confirmed: true), 1);
      expect(
        EntrySettling.settledAt(
          asked,
          now: _start.add(const Duration(minutes: 30)),
        ),
        isNull,
      );
      expect(
        EntrySettling.settledAt(
          asked,
          now: _start.add(const Duration(hours: 2)),
        ),
        1,
      );
    });

    test('only the answer to the first question classifies again', () {
      final third = [
        _m('Good breakfast'),
        _m('Any pain afterwards?', user: false),
        _m('Knee was sore'),
        _m('How sore, 1 to 10?', user: false),
        _m('About a 4'),
      ];
      expect(EntrySettling.answering(third), isFalse);
    });
  });

  group('classified after the answer', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('healthlog_settling');
      await Database.initForTesting(dir.path);
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    ChatRepository repo() => ChatRepository(
      AssistantService(
        engine: () => null,
        guided: GuidedAssistant(translate: _t),
      ),
      SettingsRepository(),
    );

    Future<void> askInFirstReply(String chatId, String question) async {
      final reply = Database.getMessagesForChat(
        chatId,
      ).firstWhere((m) => !m.isByUser);
      reply.content = question;
      await reply.save();
    }

    test('the answer decides what the entry is about', () async {
      final r = repo();
      final first = await r.sendMessage(
        content:
            'A bit more alert this morning, had a good breakfast of '
            'porridge. Will go to the gym after this',
        languageCode: 'en',
      );
      final id = first.chat.chat.id;
      expect(
        ComplaintCounts.isComplaint(first.chat.chat.topics.first),
        isFalse,
      );
      await askInFirstReply(
        id,
        'That sounds like a good start! Any pain or tiredness afterwards?',
      );

      final second = await r.sendMessage(
        chatId: id,
        content: 'My left knee was quite sore after the gym',
        languageCode: 'en',
      );
      final chat = second.chat.chat;
      // Sore after the gym: noted as soreness until the card is answered
      // ("muscular soreness, or more of a sharp pain?").
      expect(chat.topics.map((t) => t.tag), contains('Muscle soreness'));
      expect(chat.topics.where(ComplaintCounts.isComplaint), isEmpty);
      expect(
        r.openQuestions(chat).any((q) => q.kind == ClarifyKind.soreness),
        isTrue,
      );
      expect(chat.title, first.chat.chat.title);
      expect(
        EntrySettling.settledAt(second.chat.messages),
        3,
        reason: 'topics and cards show under the reply to the answer',
      );
    });

    test('nothing new in the answer: the entry stays what it was', () async {
      final r = repo();
      final first = await r.sendMessage(
        content: 'Bad headache since this morning',
        languageCode: 'en',
      );
      final id = first.chat.chat.id;
      await askInFirstReply(id, 'Where does it hurt most?');
      final second = await r.sendMessage(
        chatId: id,
        content: 'Behind my eyes mostly',
        languageCode: 'en',
      );
      expect(second.chat.chat.domain, HealthDomain.headache);
    });

    test('the complaint the user led with stays the main one', () async {
      final r = repo();
      final first = await r.sendMessage(
        content: 'Tummy feels swollen and tight',
        languageCode: 'en',
      );
      final id = first.chat.chat.id;
      expect(first.chat.chat.domain, HealthDomain.digestive);
      await askInFirstReply(id, 'Anything else going on?');
      final second = await r.sendMessage(
        chatId: id,
        content: 'My ankles are puffy too by the evening',
        languageCode: 'en',
      );
      final chat = second.chat.chat;
      expect(chat.domain, HealthDomain.digestive);
      // Puffy ankles without pain are swelling, not ankle pain.
      expect(
        chat.topics.skip(1).map(ComplaintCounts.keyOf),
        contains('swelling'),
      );
    });

    test('without a complaint first, the answer names the main one', () async {
      final r = repo();
      final first = await r.sendMessage(
        content: 'Had a protein shake and a big breakfast after the gym',
        languageCode: 'en',
      );
      final id = first.chat.chat.id;
      await askInFirstReply(id, 'How are you feeling after it?');
      final second = await r.sendMessage(
        chatId: id,
        content: "Legs are aching after yesterday's session and I'm a bit tired",
        languageCode: 'en',
      );
      final chat = second.chat.chat;
      // Legs aching the day after a session is muscle soreness, not leg
      // pain; the tiredness is the complaint.
      expect(ComplaintCounts.keyOf(chat.topics.first), contains('fatigue'));
      expect(chat.topics.map((t) => t.tag), contains('Muscle soreness'));
      expect(chat.topics.any((t) => t.domain == HealthDomain.pain), isFalse);
    });

    test('topics the user set are kept', () async {
      final r = repo();
      final first = await r.sendMessage(
        content: 'Good breakfast, off to the gym',
        languageCode: 'en',
      );
      final id = first.chat.chat.id;
      await r.confirmClassification(id);
      await askInFirstReply(id, 'Any pain afterwards?');
      final second = await r.sendMessage(
        chatId: id,
        content: 'My left knee was quite sore after the gym',
        languageCode: 'en',
      );
      expect(second.chat.chat.domain, first.chat.chat.domain);
    });
  });
}
