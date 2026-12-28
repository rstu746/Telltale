import 'dart:async';
import 'dart:io';

import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/pages/chat/bloc/chat_bloc.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/body_map/body_marks.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/entry_corrections.dart';
import 'package:advice_log/services/entry_pieces.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_exercise.dart';
import 'package:advice_log/services/medicine_mentions.dart';
import 'package:advice_log/services/patterns/pattern_finder.dart';
import 'package:advice_log/services/piece_edits.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/symptom_details.dart';
import 'package:advice_log/services/symptom_log.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

String _t(String key, {Map<String, String>? args}) => key;

/// The pieces of an entry: what is changed on the receipt is stored where
/// that kind of thing already lives, and everything that reads entries
/// (patterns, History, the doctor's report) reads the change.
void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_pieces');
    await Database.initForTesting(dir.path);
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  ChatRepository repo({Future<String?> Function(String text)? understand}) =>
      ChatRepository(
        AssistantService(
          engine: () => null,
          guided: GuidedAssistant(translate: _t),
          understand: understand,
        ),
        SettingsRepository(),
      );

  Topic headacheOf(String chatId) => Database.getChatById(
    chatId,
  )!.topics.firstWhere((t) => ComplaintCounts.keyOf(t) == 'headache');

  test('changing how bad on the receipt is what is stored', () async {
    final r = repo();
    final turn = await r.sendMessage(
      content: 'Headache since this morning',
      languageCode: 'en',
    );
    final id = turn.chat.id;
    await r.editPiece(id, SetSeverity(headacheOf(id), 7));
    final chat = Database.getChatById(id)!;
    expect(chat.severity, 7);
    final pieces = r.piecesFor(chat);
    final severity = pieces.complaints.first.pieces.firstWhere(
      (p) => p.kind == PieceKind.severity,
    );
    expect(severity.severity, 7);
    expect(severity.isAsk, isFalse);
  });

  test('a detail chosen on the receipt is a symptom detail', () async {
    final r = repo();
    final turn = await r.sendMessage(
      content: 'Headache again today',
      languageCode: 'en',
    );
    final id = turn.chat.id;
    await r.editPiece(
      id,
      SetDetail(headacheOf(id), 'headache_where', 'behind_eyes'),
    );
    expect(
      SymptomDetails.forChat(id)
          .where((d) => d.key == 'headache' && d.question == 'headache_where')
          .single
          .answer,
      'behind_eyes',
    );
    final where = r
        .piecesFor(Database.getChatById(id)!)
        .complaints
        .first
        .pieces
        .firstWhere((p) => p.question == 'headache_where');
    expect(where.value, 'behind_eyes');
  });

  test('taking a thing off an entry takes it out of what patterns '
      'count', () async {
    final r = repo();
    final now = DateTime.now();
    final ids = <String>[];
    for (var d = 3; d >= 0; d--) {
      final turn = await r.sendMessage(
        content: 'Headache. Drank very little water today',
        languageCode: 'en',
        at: DateTime(now.year, now.month, now.day - d, 12),
      );
      ids.add(turn.chat.id);
    }
    Future<bool?> littleWaterOn(String chatId) async {
      final all = await r.getAllChats();
      final from = DateTime(now.year, now.month, now.day - 5);
      final table = PatternFinder.table(
        from: from,
        to: now,
        chats: all,
        log: SymptomLog(all, from: from, to: now, textOf: r.userWords),
        textOf: r.userWords,
        removedThings: EntryCorrections.allRemovedThings(),
      );
      final day = Database.getChatById(chatId)!.createdAt;
      return table.rows.firstWhere(
        (row) =>
            row.day.year == day.year &&
            row.day.month == day.month &&
            row.day.day == day.day,
      )['th:little_water'];
    }

    expect(await littleWaterOn(ids.last), isTrue);
    // Shown as the day's water, "A little", as if tapped.
    final water = r
        .piecesFor(Database.getChatById(ids.last)!)
        .day
        .where((p) => p.question == 'water')
        .single;
    expect(water.value, 'water_little');
    await r.editPiece(ids.last, const RemoveThing(kind: 'water'));
    expect(await littleWaterOn(ids.last), isFalse);
    // The other days still count it.
    expect(await littleWaterOn(ids.first), isTrue);
    expect(
      r.piecesFor(Database.getChatById(ids.last)!).day.map((p) => p.question),
      isNot(contains('water')),
    );
  });

  test('a medicine taken off an entry leaves the report', () async {
    final r = repo();
    final turn = await r.sendMessage(
      content: 'Headache, took ibuprofen at lunch',
      languageCode: 'en',
    );
    final id = turn.chat.id;
    final named = MedicineMentions.takenIn(r.userWords(turn.chat.chat));
    expect(named, isNotEmpty);
    expect(EntryCorrections.medicinesOf(id, named), isNotEmpty);
    for (final n in named) {
      await r.editPiece(id, RemoveMedicine(n));
    }
    expect(EntryCorrections.medicinesOf(id, named), isEmpty);
    expect(r.piecesFor(Database.getChatById(id)!).medicines, isEmpty);
  });

  test('a user edit is not overwritten when the model reads the entry '
      'later', () async {
    final release = Completer<void>();
    final r = repo(
      understand: (text) async {
        await release.future;
        return 'knee pain';
      },
    );
    final turn = await r.sendMessage(
      content: 'It hurts quite a bit today',
      languageCode: 'en',
    );
    final id = turn.chat.id;
    final before = Database.getChatById(id)!;
    final pain = before.topics.firstWhere(ComplaintCounts.isComplaint);
    // The user says how bad, then where, while the model still reads.
    await r.editPiece(id, SetSeverity(pain, 4));
    final refined = r.refined.first.timeout(
      const Duration(seconds: 2),
      onTimeout: () => '',
    );
    release.complete();
    await r.refinementIdle;
    await refined;
    final after = Database.getChatById(id)!;
    expect(after.severity, 4);
    expect(
      after.topics.map(ComplaintCounts.keyOf),
      contains(ComplaintCounts.keyOf(pain)),
    );
  });

  test('a detail the user gave keeps its complaint when the model reads '
      'the entry later', () async {
    final release = Completer<void>();
    final r = repo(
      understand: (text) async {
        await release.future;
        return 'knee pain';
      },
    );
    final turn = await r.sendMessage(
      content: 'It hurts quite a bit today',
      languageCode: 'en',
    );
    final id = turn.chat.id;
    final pain = Database.getChatById(
      id,
    )!.topics.firstWhere(ComplaintCounts.isComplaint);
    await r.editPiece(id, SetDetail(pain, 'started', 'today'));
    release.complete();
    await r.refinementIdle;
    final after = Database.getChatById(id)!;
    expect(
      after.topics.map(ComplaintCounts.keyOf),
      contains(ComplaintCounts.keyOf(pain)),
    );
    expect(
      SymptomDetails.forChat(id).where((d) => d.question == 'started'),
      hasLength(1),
    );
  });

  test('a refinement never replaces a complaint the user set something '
      'of', () {
    const bare = Topic(HealthDomain.pain, 'Pain');
    const knee = Topic(HealthDomain.pain, 'Knee pain');
    final open = ChatRepository.mergeRefined([bare], [knee]);
    expect(open, isNotNull);
    expect(open!.first, knee);
    final pinned = ChatRepository.mergeRefined(
      [bare],
      [knee],
      pinned: {ComplaintCounts.keyOf(bare)},
    );
    expect(pinned?.first, bare);
  });

  for (final (text, where) in [
    ('My back hurts today', 'back_where'),
    ('My knee hurts', 'joint_side'),
    ('Stiff neck this morning', 'neck_where'),
    ('I think I have swollen glands', 'neck_where'),
    ('Opgezette klieren in mijn nek', 'neck_where'),
    ('Slept badly and tired all day', null),
  ]) {
    test('"$text": the map opens by itself for $where', () async {
      final bloc = ChatBloc(repo(), canLog: () => true);
      bloc.add(InitialChatEvent());
      await Future<void>.delayed(Duration.zero);
      bloc.add(SendMessageEvent(message: text, languageCode: 'en'));
      await Future<void>.delayed(Duration.zero);
      while (bloc.state.isLoading || bloc.state.pieces == null) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(bloc.state.pieces!.mapAsk?.question, where);
      await bloc.close();
    });
  }

  test('a reply that asks something ("Is it sharp, dull or stiff?") does '
      'not hold back "Which knee?" on the receipt', () async {
    final r = repo();
    final turn = await r.sendMessage(
      content: 'My knee hurts after my run, about 4/10',
      languageCode: 'en',
    );
    // The reply as the app words it: a question.
    final own = Database.getMessagesForChat(turn.chat.id).first;
    await Database.deleteAllMessagesForChat(turn.chat.id);
    await Database.createMessage(
      chatId: turn.chat.id,
      content: own.content,
      isByUser: true,
      timestamp: own.timestamp,
    );
    await Database.createMessage(
      chatId: turn.chat.id,
      content: 'Sorry you’re in pain. Is it sharp or dull?',
      isByUser: false,
      timestamp: own.timestamp,
    );
    final bloc = ChatBloc(r, canLog: () => true);
    bloc.add(InitialChatEvent(chatId: turn.chat.id));
    while (bloc.state.pieces == null) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(bloc.state.chat!.messages.last.content, endsWith('?'));
    expect(bloc.state.pieces!.mapAsk?.question, 'joint_side');
    await bloc.close();
  });

  test('at most two questions show as empty pieces at once', () async {
    final r = repo();
    final bloc = ChatBloc(r, canLog: () => true);
    bloc.add(InitialChatEvent());
    await Future<void>.delayed(Duration.zero);
    bloc.add(
      SendMessageEvent(
        message: 'Headache and my knee hurts, stomach ache too',
        languageCode: 'en',
      ),
    );
    await Future<void>.delayed(Duration.zero);
    while (bloc.state.isLoading || bloc.state.pieces == null) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final pieces = bloc.state.pieces!;
    expect(pieces.complaints.length, greaterThan(1));
    expect(pieces.asks, isNotEmpty);
    expect(pieces.asks.length, lessThanOrEqualTo(EntryPieces.maxAsks));
    await bloc.close();
    await r.refinementIdle;
  });

  test('an entry made with taps alone is saved like a written one', () async {
    final r = repo();
    const headache = Topic(HealthDomain.headache, 'Headache');
    const draft = EntryDraft([
      AddComplaint(headache),
      SetSeverity(headache, 6),
      AddMedicine('Paracetamol'),
      SetActivity(Activity.walk, minutes: 30),
      AddReading(
        ReadingCorrection(
          ReadingKind.bloodPressure,
          138,
          lower: 86,
          arm: 'left',
        ),
      ),
    ]);
    final saved = draft.toSave(
      '',
      languageCode: 'en',
      label: (t) => t.tag,
      tr: (k) => k,
    );
    expect(saved.content, contains('Headache'));
    expect(saved.content, contains('blood pressure 138/86'));
    final turn = await r.saveEntry(
      content: saved.content,
      languageCode: 'en',
      draft: saved.draft,
    );
    final chat = Database.getChatById(turn.chat.id)!;
    expect(chat.topics.map(ComplaintCounts.keyOf), contains('headache'));
    expect(chat.severity, 6);
    expect(EntryCorrections.medicinesOf(chat.id, const []), ['Paracetamol']);
    final sessions = JournalExercise.sessionsFrom([chat], textOf: r.userWords);
    expect(sessions.map((s) => s.activity), contains(Activity.walk));
    final readings = Readings.fromEntries([chat], textOf: r.userWords);
    expect(readings.single.value, 138);
    expect(readings.single.arm, 'left');
    await r.refinementIdle;
  });

  test('a place that answers where and which side shows once', () async {
    final r = repo();
    final turn = await r.sendMessage(
      content: 'My knee hurts after the walk',
      languageCode: 'en',
    );
    final id = turn.chat.id;
    final chat = Database.getChatById(id)!;
    final knee = chat.topics.firstWhere(
      (t) => ComplaintCounts.keyOf(t) == 'body:knee',
    );
    const mark = BodyMark(
      region: 'knee',
      side: 'left',
      point: [0.1, 0.5, 0.1],
      normal: [0, 0, 1],
    );
    final key = ComplaintCounts.keyOf(knee);
    await SymptomDetails.record(
      chat,
      key,
      'pain_where',
      'part_knee',
      marks: const [mark],
    );
    await SymptomDetails.record(
      chat,
      key,
      'joint_side',
      'side_left',
      marks: const [mark],
    );
    final pieces = r.piecesFor(Database.getChatById(id)!);
    final placed = [
      for (final c in pieces.complaints)
        for (final p in c.pieces)
          if (p.kind == PieceKind.detail && p.marks.isNotEmpty) p,
    ];
    expect(placed, hasLength(1));
    expect(SymptomDetails.forChat(id).where((d) => d.isKnown), hasLength(2));
  });

  test('a back pain going on since earlier: "Where?" is asked before '
      '"What were you doing?"', () async {
    final r = repo();
    await r.sendMessage(content: 'Back pain', languageCode: 'en');
    final turn = await r.sendMessage(
      content: "Back pain, I think it's a cold",
      languageCode: 'en',
    );
    final chat = Database.getChatById(turn.chat.id)!;
    final asks = Clarifier.capped(chat.id, r.openQuestions(chat));
    final shown = [
      for (final c in r.piecesFor(chat, asks: asks).complaints)
        for (final p in c.pieces)
          if (p.isAsk) p.question ?? p.kind.name,
    ];
    expect(shown, ['severity', 'back_where']);
  });

  test('undo puts the entry back as it was', () async {
    final r = repo();
    final turn = await r.sendMessage(
      content: 'Headache, took ibuprofen',
      languageCode: 'en',
    );
    final id = turn.chat.id;
    final snapshot = r.snapshotOf(id);
    await r.editPiece(id, RemoveComplaint(headacheOf(id)));
    expect(
      Database.getChatById(id)!.topics.map(ComplaintCounts.keyOf),
      isNot(contains('headache')),
    );
    await r.restorePieces(snapshot);
    expect(
      Database.getChatById(id)!.topics.map(ComplaintCounts.keyOf),
      contains('headache'),
    );
    await r.refinementIdle;
  });
}
