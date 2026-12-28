import 'dart:async';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/chat_with_messages.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/pages/chat/bloc/chat_bloc.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/entry_change.dart';
import 'package:advice_log/services/entry_corrections.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/piece_edits.dart';
import 'package:advice_log/services/symptom_details.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

String _t(String key, {Map<String, String>? args}) =>
    [key, ...?args?.values].join(' ');

/// Fails while an entry is being changed, once [broken].
class _Assistant extends AssistantService {
  _Assistant()
    : super(
        engine: () => null,
        guided: GuidedAssistant(translate: _t),
      );

  int failAfter = -1;
  bool failReply = false;
  bool hangReply = false;

  @override
  Future<bool> isDataQuestion(String text, {bool useModel = true}) async {
    if (failReply) throw StateError('broken');
    if (hangReply) await Completer<void>().future;
    return super.isDataQuestion(text, useModel: useModel);
  }

  @override
  String? courseNote(Iterable<TimelineItem> items, String languageCode) {
    if (failAfter == 0) throw StateError('broken');
    if (failAfter > 0) failAfter--;
    return super.courseNote(items, languageCode);
  }
}

/// Everything stored, to compare: no change may be left behind.
Map<String, Object?> _everything() => {
  for (final c in Database.getAllChats())
    c.id: [
      c.toJson(),
      for (final m in Database.getMessagesForChat(c.id)) m.toJson(),
      SymptomDetails.rawOf(c.id),
      EntryCorrections.rawOf(c.id),
    ],
  'checkIns': [
    for (final c in Database.getAllCheckIns())
      [c.day, c.mood, c.energy, c.sleep, c.timestamp, c.note],
  ],
  'doses': [for (final d in getIt<MedicineRepository>().doses()) d.toJson()],
};

void main() {
  late Directory dir;
  final now = DateTime(2026, 12, 26, 14);
  late _Assistant assistant;
  late List<String> logged;
  late List<String> cancelled;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_change');
    await Database.initForTesting(dir.path);
    await getIt.reset();
    getIt.registerSingleton(MedicineRepository());
    assistant = _Assistant();
    logged = [];
    cancelled = [];
  });

  tearDown(() async {
    await getIt.reset();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  ChatRepository repo() => ChatRepository(
    assistant,
    SettingsRepository(),
    onEntryLogged: (c) => logged.add(c.id),
    onEntryDeleted: (id) async => cancelled.add(id),
  );

  Future<Chat> write(String text, {DateTime? at}) => withClock(
    Clock.fixed(at ?? now),
    () async =>
        (await repo().sendMessage(content: text, languageCode: 'en')).chat.chat,
  );

  Future<Chat> move(String id, DateTime to) => withClock(
    Clock.fixed(now),
    () async => (await repo().changeEntry(id, at: to)).chat,
  );

  /// The app is closed and opened again.
  Future<void> restart({bool failReply = false}) async {
    await Hive.close();
    await Database.initForTesting(dir.path);
    assistant = _Assistant()..failReply = failReply;
    await withClock(Clock.fixed(now), () => repo().finishChanges());
  }

  group('date', () {
    test('moves the entry with all that was stored for its day', () async {
      final meds = getIt<MedicineRepository>();
      await meds.save(
        Medicine(id: 'm', name: 'Ibuprofen', added: DateTime(2026)),
      );
      final chat = await write('Headache 6/10, energy 3/10');
      await withClock(Clock.fixed(now), () async {
        await repo().editPiece(
          chat.id,
          const AddMedicine('Ibuprofen', medicineId: 'm'),
        );
        await repo().editPiece(
          chat.id,
          SetDetail(chat.topics.first, 'where', 'forehead'),
        );
      });
      expect(Database.getCheckInForDay(now)?.energy, 3);

      final to = DateTime(2026, 12, 20, 9, 30);
      final moved = await move(chat.id, to);

      expect(moved.createdAt, to);
      final messages = Database.getMessagesForChat(chat.id);
      expect(messages.first.content, 'Headache 6/10, energy 3/10');
      expect(messages.map((m) => Days.start(m.timestamp)).toSet(), {
        DateTime(2026, 12, 20),
      });
      expect(messages.first.timestamp, to);
      expect(messages.first.isByUser, isTrue);
      expect(messages[1].isByUser, isFalse);
      // The level it gave the day, the dose and the answers go along.
      expect(Database.getCheckInForDay(now), isNull);
      expect(Database.getCheckInForDay(to)?.energy, 3);
      expect(meds.doses().single.at, to);
      expect(SymptomDetails.forDay(now), isEmpty);
      expect(SymptomDetails.forDay(to).single.chatId, chat.id);
      // What was read and rated stays.
      expect(moved.topics.first, chat.topics.first);
      expect(repo().givenSeverity(moved), 6);
      expect(EntryCorrections.pending(), isEmpty);
      // The next morning's nudge is not about an entry of last week.
      expect(cancelled, [chat.id]);
    });

    test('not in the future, not further back than Write allows', () async {
      final chat = await write('Headache');
      for (final bad in [
        now.add(const Duration(minutes: 1)),
        DateTime(2026, 12, 27),
        Days.add(now, -EntryMove.daysBack - 1),
      ]) {
        await expectLater(move(chat.id, bad), throwsArgumentError);
      }
      expect(Database.getChatById(chat.id)!.createdAt, now);
      await move(chat.id, Days.add(Days.start(now), -EntryMove.daysBack));
      await move(chat.id, now);
      expect(Database.getChatById(chat.id)!.createdAt, now);
      // Back to today: the next morning's nudge again.
      expect(logged.where((id) => id == chat.id).length, 2);
    });

    test('a check-in made by hand is kept', () async {
      final chat = await write('Tired, energy 3/10');
      final to = DateTime(2026, 12, 25, 10);
      await Database.saveCheckIn(
        CheckIn(day: CheckIn.dayKey(now), mood: 8, energy: 7, timestamp: now),
      );
      await Database.saveCheckIn(
        CheckIn(day: CheckIn.dayKey(to), mood: 4, energy: 5, timestamp: to),
      );
      await move(chat.id, to);
      expect(Database.getCheckInForDay(now)?.energy, 7);
      expect(Database.getCheckInForDay(now)?.mood, 8);
      expect(Database.getCheckInForDay(to)?.energy, 5);
      expect(Database.getCheckInForDay(to)?.mood, 4);
    });

    test('a note of a later day keeps its day; the order never changes, '
        'nothing lands in the future', () async {
      final chat = await write('Headache', at: DateTime(2026, 12, 22, 9));
      await withClock(
        Clock.fixed(DateTime(2026, 12, 23, 9)),
        () => repo().addFollowUp(chat.id, 'Update: better today'),
      );
      List<String> order() => [
        for (final m in Database.getMessagesForChat(chat.id)) m.content,
      ];
      final before = order();
      await move(chat.id, DateTime(2026, 12, 21, 9));
      expect(
        Database.getMessagesForChat(chat.id).last.timestamp,
        DateTime(2026, 12, 23, 9),
      );
      await move(chat.id, now);
      expect(order(), before);
      expect(
        Database.getMessagesForChat(
          chat.id,
        ).last.timestamp.difference(now).inSeconds,
        0,
      );
    });

    test('moved before the entry it went on with: no longer an update of '
        'it', () async {
      final first = await write(
        'Went over on my ankle at football, its swollen',
        at: DateTime(2026, 12, 23, 9),
      );
      final later = await write(
        'ankle is way better today tbh, still a bit puffy',
      );
      expect(later.continuesId, first.id);
      expect(
        Database.getMessagesForChat(first.id).last.content,
        contains('Update'),
      );
      await move(later.id, DateTime(2026, 12, 24, 9));
      expect(
        Database.getMessagesForChat(first.id).last.timestamp,
        DateTime(2026, 12, 24, 9),
      );
      await move(later.id, DateTime(2026, 12, 20, 9));
      expect(Database.getChatById(later.id)!.continuesId, isNull);
      expect(
        Database.getMessagesForChat(first.id).map((m) => m.content),
        everyElement(isNot(contains('Update'))),
      );
      expect(
        Database.getMessagesForChat(later.id).first.content,
        'ankle is way better today tbh, still a bit puffy',
      );
    });

    test('when it fails, everything is as it was', () async {
      await write('Headache 4/10', at: DateTime(2026, 12, 24, 9));
      final chat = await write('Headache again 6/10, energy 3/10');
      final before = _everything();
      assistant.failAfter = 1;
      await expectLater(
        move(chat.id, DateTime(2026, 12, 25, 9)),
        throwsStateError,
      );
      expect(_everything(), before);
    });

    test(
      'the page: stored and shown, or an error and nothing changed',
      () async {
        final chat = await write('Headache 6/10');
        final bloc = ChatBloc(repo());
        Future<ChatState> settled() =>
            bloc.stream.firstWhere((s) => s.chat != null && !s.isLoading);
        var next = settled();
        bloc.add(InitialChatEvent(chatId: chat.id));
        await next;
        next = settled();
        var done = 0;
        final to = DateTime.now().subtract(const Duration(days: 400));
        bloc.add(ChangeEntryEvent(at: to, onDone: () => done++));
        expect((await next).errorKey, 'entry_view.change_failed');
        expect(done, 0);
        expect(bloc.state.chat!.chat.createdAt, chat.createdAt);
        next = settled();
        final ok = Days.start(DateTime.now());
        bloc.add(ChangeEntryEvent(at: ok, onDone: () => done++));
        expect((await next).chat!.chat.createdAt, ok);
        expect(done, 1);
        await bloc.close();
      },
    );

    test('closed halfway: finished at the next start, nothing lost', () async {
      final chat = await write('Headache 6/10, energy 3/10');
      final to = DateTime(2026, 12, 20, 9);
      await EntryCorrections.setPending(chat.id, {
        'at': to.toIso8601String(),
        'was': EntryRecord.of(chat.id, days: [now, to]),
      });
      // As far as it came.
      final first = Database.getMessagesForChat(chat.id).first;
      first.timestamp = to;
      await first.save();
      await Database.getCheckInForDay(now)!.delete();

      await restart();

      final moved = Database.getChatById(chat.id)!;
      expect(moved.createdAt, to);
      expect(
        Database.getMessagesForChat(chat.id).first.content,
        'Headache 6/10, energy 3/10',
      );
      expect(Database.getCheckInForDay(now), isNull);
      expect(Database.getCheckInForDay(to)?.energy, 3);
      expect(EntryCorrections.pending(), isEmpty);
    });
  });

  group('words', () {
    Future<ChatWithMessages> reword(String id, String words) => withClock(
      Clock.fixed(now),
      () => repo().changeEntry(id, words: words, languageCode: 'en'),
    );
    Set<String> keys(Chat c) => {
      for (final t in c.topics) ComplaintCounts.keyOf(t),
    };

    test('are read as a new entry is', () async {
      final chat = await write(
        'Headache 6/10, blood pressure 148/92, energy 3/10, took ibuprofen',
      );
      const words =
          'Sore knee 4/10, blood pressure 138/92, energy 5/10, took '
          'paracetamol';
      final changed = await reword(chat.id, words);
      final fresh = await write(words);
      expect(changed.messages.first.content, words);
      expect(changed.messages.length, 2);
      expect(keys(changed.chat), keys(fresh));
      expect(changed.chat.severity, fresh.severity);
      expect(changed.chat.title, fresh.title);
      expect(changed.chat.createdAt, chat.createdAt);
      final receipt = repo().receiptFor(changed.chat);
      expect(
        [for (final i in receipt.items) ?i.name],
        [for (final i in repo().receiptFor(fresh).items) ?i.name],
      );
      expect(repo().readingsIn([changed.chat]).map((r) => r.value), [138]);
      expect(Database.getCheckInForDay(now)?.energy, 5);
      expect(EntryCorrections.pending(), isEmpty);
      // The next morning's nudge is planned again, for what it is now.
      expect(cancelled, [chat.id]);
      expect(logged.where((id) => id == chat.id).length, 2);
      // Search no longer finds the old words.
      expect((await repo().searchChats('ibuprofen')).map((c) => c.id), isEmpty);
    });

    test('that need help at once bring the urgent reply', () async {
      final chat = await write('Tired today');
      final changed = await reword(
        chat.id,
        'Crushing chest pain and I cannot breathe',
      );
      expect(repo().safetyFor(changed), SafetyLevel.emergency);
      final fresh = await write('Crushing chest pain and I cannot breathe');
      expect(
        changed.messages.firstWhere((m) => !m.isByUser).content,
        Database.getMessagesForChat(
          fresh.id,
        ).firstWhere((m) => !m.isByUser).content,
      );
      // Put aside, and written about something else that is one: again.
      await repo().dismissAlarm(chat.id);
      final again = await reword(
        chat.id,
        'Sudden worst headache of my life and my face is drooping',
      );
      expect(repo().safetyFor(again), SafetyLevel.emergency);
      // And gone with the words.
      final calm = await reword(chat.id, 'Tired today');
      expect(repo().safetyFor(calm), SafetyLevel.none);
    });

    test('keep what the user rated, answered, added and took off', () async {
      final meds = getIt<MedicineRepository>();
      await meds.save(
        Medicine(id: 'm', name: 'Naproxen', added: DateTime(2026)),
      );
      final chat = await write('Headache and nausea since this morning');
      final headache = chat.topics.firstWhere(
        (t) => ComplaintCounts.keyOf(t) == 'headache',
      );
      final nausea = chat.topics.firstWhere(
        (t) => ComplaintCounts.keyOf(t) != 'headache',
      );
      await withClock(Clock.fixed(now), () async {
        for (final e in [
          SetSeverity(headache, 7),
          SetDetail(headache, 'where', 'forehead'),
          RemoveComplaint(nausea),
          const AddComplaint(Topic(HealthDomain.sleep, 'Poor sleep')),
          const AddMedicine('Naproxen', medicineId: 'm'),
        ]) {
          await repo().editPiece(chat.id, e);
        }
        await repo().updateDetails(chat.id, title: 'My bad day');
      });
      final changed = await reword(
        chat.id,
        'Headache and nausea and a sore knee since this morning',
      );
      final c = changed.chat;
      expect(c.ratings['headache'], 7);
      expect(repo().givenSeverity(c), 7);
      expect(SymptomDetails.forChat(c.id).single.answer, 'forehead');
      expect(keys(c), containsAll(['headache', 'sleep', 'body:knee']));
      expect(keys(c), isNot(contains(ComplaintCounts.keyOf(nausea))));
      expect(EntryCorrections.addedMedicines(c.id), ['Naproxen']);
      expect(meds.doses().single.medicineId, 'm');
      expect(c.classificationConfirmed, isTrue);
      expect(c.title, 'My bad day');
      // Even when the new words no longer say it.
      final other = await reword(c.id, 'Sore knee since this morning');
      expect(other.chat.ratings['headache'], 7);
      expect(keys(other.chat), containsAll(['headache', 'body:knee']));
    });

    test('later messages stay, with what they said', () async {
      final chat = await write('Headache since this morning');
      await withClock(
        Clock.fixed(now),
        () => repo().sendMessage(
          chatId: chat.id,
          content: 'My knee hurts too',
          languageCode: 'en',
        ),
      );
      final before = Database.getMessagesForChat(chat.id);
      final changed = await reword(chat.id, 'Stomach ache since this morning');
      expect(
        changed.messages.skip(2).map((m) => m.content),
        before.skip(2).map((m) => m.content),
      );
      expect(keys(changed.chat), contains('body:knee'));
      expect(keys(changed.chat), isNot(contains('headache')));
    });

    test('the copy in the entry it goes on with follows', () async {
      final first = await write(
        'Went over on my ankle at football, its swollen',
        at: DateTime(2026, 12, 23, 9),
      );
      final later = await write(
        'ankle is way better today tbh, still a bit puffy',
      );
      const worse = 'ankle is way worse today tbh, still a bit puffy';
      await reword(later.id, worse);
      expect(
        Database.getMessagesForChat(first.id).last.content,
        EntryLinks.noteOf(worse),
      );
      final changed = await reword(later.id, 'Headache since this morning');
      expect(changed.chat.continuesId, isNull);
      expect(
        Database.getMessagesForChat(first.id).map((m) => m.content),
        everyElement(isNot(contains('Update'))),
      );
    });

    test('empty words are refused', () async {
      final chat = await write('Headache');
      await expectLater(reword(chat.id, '  '), throwsArgumentError);
      expect(Database.getMessagesForChat(chat.id).first.content, 'Headache');
    });

    test('when it fails, everything is as it was', () async {
      final chat = await write('Headache 6/10, energy 3/10');
      final before = _everything();
      assistant.failReply = true;
      await expectLater(reword(chat.id, 'Sore knee'), throwsStateError);
      expect(_everything(), before);
    });

    test('closed halfway: the old words are still there, then the new '
        'ones are read', () async {
      final chat = await write('Headache 6/10, energy 3/10');
      final before = _everything();
      assistant.hangReply = true;
      unawaited(reword(chat.id, 'Sore knee, energy 5/10'));
      await Future<void>.delayed(const Duration(milliseconds: 500));
      // Half done, with the old words kept.
      expect(
        Database.getMessagesForChat(chat.id).first.content,
        'Sore knee, energy 5/10',
      );
      expect(
        '${EntryCorrections.pending()[chat.id]}',
        contains('Headache 6/10'),
      );
      // Reading the new words fails after the restart: the old ones.
      await restart(failReply: true);
      expect(_everything(), before);
    });

    test('closed halfway: done at the next start', () async {
      final chat = await write('Headache 6/10, energy 3/10');
      assistant.hangReply = true;
      unawaited(reword(chat.id, 'Sore knee, energy 5/10'));
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await restart();
      final c = Database.getChatById(chat.id)!;
      final messages = Database.getMessagesForChat(chat.id);
      expect(messages.map((m) => m.isByUser), [true, false]);
      expect(messages.first.content, 'Sore knee, energy 5/10');
      expect(keys(c), {'body:knee'});
      expect(Database.getCheckInForDay(now)?.energy, 5);
      expect(EntryCorrections.pending(), isEmpty);
    });
  });
}
