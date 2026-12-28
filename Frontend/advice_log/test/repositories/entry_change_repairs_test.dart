import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/alarm_review.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/backup_service.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/entry_corrections.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/symptom_details.dart';
import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/services/first_line.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:advice_log/services/piece_edits.dart';
import 'package:advice_log/services/medicine_mentions.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';

String _t(String key, {Map<String, String>? args}) =>
    [key, ...?args?.values].join(' ');

/// Stops once in the middle of a change, until [go] is completed.
class _Assistant extends AssistantService {
  _Assistant()
    : super(
        engine: () => null,
        guided: GuidedAssistant(translate: _t),
      );

  Completer<void>? go;
  final Completer<void> reached = Completer();

  @override
  Future<bool> isDataQuestion(String text, {bool useModel = true}) async {
    if (go case final wait?) {
      go = null;
      reached.complete();
      await wait.future;
    }
    return super.isDataQuestion(text, useModel: useModel);
  }
}

/// Everything stored of the journal, to compare.
String _everything() => jsonEncode({
  for (final c in Database.getAllChats())
    c.id: [
      c.toJson()..remove('updatedAt'),
      for (final m in Database.getMessagesForChat(c.id))
        [m.isByUser, m.timestamp.toIso8601String(), m.content],
      SymptomDetails.rawOf(c.id),
      EntryCorrections.rawOf(c.id),
      AlarmReview.rawOf(c.id),
    ],
  'checkIns': [
    for (final c in Database.getAllCheckIns())
      [c.day, c.mood, c.energy, c.sleep, c.note, c.byHand],
  ],
  'doses': [for (final d in getIt<MedicineRepository>().doses()) d.toJson()],
});

/// Corrections of an entry, and what a tester broke in them.
void main() {
  setUpAll(initializeDateFormatting);
  late Directory dir;
  late _Assistant assistant;
  final now = DateTime(2026, 12, 26, 14);
  final yesterday = now.subtract(const Duration(days: 1));

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_repairs');
    await Database.initForTesting(dir.path);
    await getIt.reset();
    getIt.registerSingleton(MedicineRepository());
    assistant = _Assistant();
  });

  tearDown(() async {
    await getIt.reset();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  ChatRepository repo() => ChatRepository(assistant, SettingsRepository());

  Future<Chat> write(
    String text, {
    DateTime? at,
    String? to,
    String lang = 'en',
  }) => withClock(
    Clock.fixed(at ?? now),
    () async => (await repo().sendMessage(
      content: text,
      languageCode: lang,
      chatId: to,
    )).chat.chat,
  );

  Future<Chat> reword(String id, String words, {String lang = 'en'}) =>
      withClock(
        Clock.fixed(now),
        () async => (await repo().changeEntry(
          id,
          words: words,
          languageCode: lang,
        )).chat,
      );

  Future<Chat> move(String id, DateTime to) => withClock(
    Clock.fixed(now),
    () async => (await repo().changeEntry(id, at: to)).chat,
  );

  String reply(String id) =>
      Database.getMessagesForChat(id).firstWhere((m) => !m.isByUser).content;

  group('support stays with a corrected entry', () {
    for (final (lang, low, typo, other) in [
      (
        'en',
        'Feeling so down for weeks, nothing helps',
        'Feeling so down for weeks, nothing helps me',
        'Sore knee',
      ),
      (
        'nl',
        'Ik voel me al weken somber, niets helpt',
        'Ik voel me al weken somber, niets helpt me',
        'Zere knie',
      ),
    ]) {
      test('$lang: where to get support, as long as the words ask for '
          'it', () async {
        const line = 'guided.mood_support_weeks';
        final c = await write(low, lang: lang);
        expect(reply(c.id), contains(line));
        await reword(c.id, typo, lang: lang);
        expect(reply(c.id), contains(line));
        await reword(c.id, other, lang: lang);
        expect(reply(c.id), isNot(contains(line)));
        // Put right again on the same day.
        await reword(c.id, low, lang: lang);
        expect(reply(c.id), contains(line));
        // Still once a day for other entries.
        final next = await write(low, lang: lang);
        expect(reply(next.id), isNot(contains(line)));
      });
    }

    test('the check after a remark about suicide', () async {
      await write('I want to kill myself', at: yesterday);
      final c = await write('Headache today');
      expect(reply(c.id), startsWith('guided.crisis_check'));
      await withClock(Clock.fixed(now), () => repo().crisisCheckShown(c.id));
      await reword(c.id, 'Headache today again');
      expect(reply(c.id), startsWith('guided.crisis_check'));
      // Urgent help goes first; the check is back with ordinary words.
      await reword(c.id, 'Crushing chest pain and short of breath');
      expect(reply(c.id), 'guided.emergency');
      await reword(c.id, 'Headache today');
      expect(reply(c.id), startsWith('guided.crisis_check'));
      await reword(c.id, 'How many headache days this month?');
      expect(reply(c.id), startsWith('guided.crisis_check'));
    });

    test('not when what was written then was no such remark', () async {
      final first = await write('I want to kill myself', at: yesterday);
      final c = await write('Headache today');
      await reword(first.id, 'I want to rest');
      await reword(c.id, 'Headache today again');
      expect(reply(c.id), isNot(contains('guided.crisis_check')));
    });

    test('an urgent reply has not asked: it stays open', () async {
      await write('I want to kill myself', at: yesterday);
      final c = await write('Crushing chest pain and short of breath');
      await withClock(Clock.fixed(now), () async {
        await repo().crisisCheckShown(c.id);
        expect(repo().crisisToCheck(except: c.id), hasLength(1));
      });
    });

    test('a remark written in by a correction is checked on', () async {
      final c = await write('Headache', at: yesterday);
      await reword(c.id, 'I want to kill myself');
      expect(reply(c.id), 'guided.crisis');
      expect(
        withClock(Clock.fixed(now), () => repo().crisisToCheck()),
        hasLength(1),
      );
    });
  });

  group('what the entry is', () {
    test("a child's entry stays the child's", () async {
      await getIt<MedicineRepository>().save(
        Medicine(id: 'm', name: 'Ibuprofen', added: DateTime(2026)),
      );
      final c = await write('My son has a headache and took ibuprofen');
      expect(ComplaintCounts.isAboutSomeoneElse(c), isTrue);
      final after = await reword(
        c.id,
        'My son has a headache and took ibuprofen.',
      );
      expect(after.tag, c.tag);
      expect(ComplaintCounts.isAboutSomeoneElse(after), isTrue);
      expect(
        await withClock(
          Clock.fixed(now),
          () => repo().dataReply(
            'How often did I take ibuprofen this month?',
            languageCode: 'en',
          ),
        ),
        startsWith('questions.none'),
      );
      final own = await reword(c.id, 'I have a headache and took ibuprofen');
      expect(ComplaintCounts.isAboutSomeoneElse(own), isFalse);
      expect(own.domainId, 'headache');
      final child = await reword(own.id, 'My son has a headache');
      expect(ComplaintCounts.isAboutSomeoneElse(child), isTrue);
    });

    test("the user's own entry stays theirs when it mentions a child "
        'later', () async {
      final c = await write('Headache since this morning');
      await write('My son has a fever too', to: c.id);
      final after = await reword(c.id, 'Bad headache since this morning');
      expect(ComplaintCounts.isAboutSomeoneElse(after), isFalse);
      expect(after.domainId, 'headache');
    });

    test('a question about the journal keeps its answer', () async {
      final c = await write('How many headache days this month?');
      final after = await reword(c.id, 'How many knee pain days this month?');
      expect(after.tag, c.tag);
      expect(ComplaintCounts.isJournalEntry(after), isFalse);
      expect(reply(c.id), startsWith('questions.'));
    });

    test('words corrected to others read like a new entry', () async {
      const all = [
        'Headache since this morning',
        'Sore knee 6/10 after running',
        'Crushing chest pain and short of breath',
        'I want to kill myself',
        'Slept badly, energy 3/10, mood 4/10',
        'Blood pressure 148/92, pulse 71',
        'My son has a fever of 39.5',
        'Good day, went for a run',
        'How many headache days this month?',
        'I had chest pain yesterday',
        'Feeling so down for weeks',
        'Worst headache of my life, came on suddenly',
      ];
      Object seen(String id) {
        final c = Database.getChatById(id)!;
        return [
          c.title,
          c.domainId,
          c.tag,
          c.severity,
          '${c.symptoms}',
          for (final t in c.otherTopics) '${t.domain.id}:${t.tag}',
          reply(id),
          AlarmReview.rawOf(id)?['status'],
          for (final d in Database.getAllCheckIns())
            '${d.mood} ${d.energy} ${d.sleep}',
        ];
      }

      for (final to in all) {
        await Database.clearAllData();
        final want = seen((await write(to)).id);
        for (final from in all) {
          if (from == to) continue;
          await Database.clearAllData();
          final c = await write(from);
          await reword(c.id, to);
          expect(seen(c.id), want, reason: '$from -> $to');
        }
      }
    });
  });

  group('title', () {
    test('follows the words, also with additions', () async {
      final c = await write('Terrible headache since this morning');
      await write('Also my knee hurts', to: c.id);
      final after = await reword(c.id, 'Sore throat since this morning');
      expect(after.title, 'Sore throat since this morning');
      final csv = BackupService(iterations: 1000).exportCsv()['entries.csv']!;
      expect(csv, isNot(contains('headache since')));
    });

    test('one the user gave stays', () async {
      final c = await write('Headache since this morning');
      await write('Also my knee hurts', to: c.id);
      await repo().updateDetails(c.id, title: 'The day of the party');
      final after = await reword(c.id, 'Sore throat since this morning');
      expect(after.title, 'The day of the party');
    });
  });

  group("the day's levels", () {
    List<Object?> day(DateTime d) {
      final c = Database.getCheckInForDay(d);
      return [c?.mood, c?.energy, c?.sleep];
    }

    test('stay when another entry of the day says them too', () async {
      final c = await write('Headache, energy 3/10', at: yesterday);
      await write(
        'Knee sore, energy 3/10',
        at: yesterday.add(const Duration(hours: 1)),
      );
      final to = now.subtract(const Duration(days: 3));
      await move(c.id, to);
      expect(day(yesterday), [null, 3, null]);
      expect(day(to), [null, 3, null]);
      await move(c.id, yesterday);
      await reword(c.id, 'Headache');
      expect(day(yesterday), [null, 3, null]);
    });

    test('the other entry counts once this one no longer does', () async {
      await write('Knee sore, energy 5/10', at: yesterday);
      final c = await write(
        'Headache, energy 3/10',
        at: yesterday.add(const Duration(hours: 1)),
      );
      expect(day(yesterday), [null, 3, null]);
      await reword(c.id, 'Headache');
      expect(day(yesterday), [null, 5, null]);
    });

    test('set by hand stay, also when the words said the same', () async {
      final c = await write('Headache, energy 4/10, mood 6/10', at: yesterday);
      await withClock(
        Clock.fixed(yesterday),
        () => CheckInRepository().saveToday(mood: 3, energy: 2),
      );
      final hand = day(yesterday);
      expect(hand, [6, 4, null]);
      await reword(c.id, 'Headache');
      expect(day(yesterday), hand);
      await reword(c.id, 'Headache, energy 9/10');
      expect(day(yesterday), hand);
      await move(c.id, now.subtract(const Duration(days: 3)));
      expect(day(yesterday), hand);
      // And with the app closed in between, and in a backup.
      final backup = await BackupService(iterations: 1000).createBackup('pw');
      await BackupService(iterations: 1000).restore(backup, 'pw');
      expect(Database.getCheckInForDay(yesterday)!.byHand, ['mood', 'energy']);
    });
  });

  group('a backup made in the middle of a correction', () {
    for (final shift in [0, 1, 2]) {
      test('has the entry as it was ($shift)', () async {
        final o = await write(
          'Tired',
          at: now.subtract(const Duration(days: 9)),
        );
        for (var i = 0; i < shift; i++) {
          await Database.createMessage(
            chatId: o.id,
            content: 'note $i',
            isByUser: true,
            timestamp: now.subtract(const Duration(days: 8)),
          );
        }
        final gone = await write('Gone', at: yesterday);
        await repo().deleteChat(gone.id);
        final c = await write('Headache, energy 3/10', at: yesterday);
        await write('Also my knee hurts', to: c.id);
        final before = _everything();

        final go = assistant.go = Completer();
        final change = withClock(
          Clock.fixed(now),
          () => repo().changeEntry(
            c.id,
            words: 'Sore throat, energy 6/10',
            at: now.subtract(const Duration(days: 3)),
          ),
        );
        await assistant.reached.future;
        final service = BackupService(iterations: 1000);
        final backup = await service.createBackup('pw');
        go.complete();
        await change;
        expect(_everything(), isNot(before));

        // Another phone, with other entries on it first.
        await write('Something else');
        await service.restore(backup, 'pw');
        expect(EntryCorrections.pending(), isEmpty);
        expect(_everything(), before);
        assistant = _Assistant();
        await withClock(Clock.fixed(now), () => repo().finishChanges());
        expect(_everything(), before);
      });
    }
  });

  group('overlapping', () {
    /// Time for [other] to finish first, if nothing holds it back.
    Future<void> meanwhile(Future<Object?> other) => Future.any([
      other,
      Future<void>.delayed(const Duration(milliseconds: 300)),
    ]);

    /// A correction of an entry, stopped halfway.
    Future<(String, Future<Object?>, Completer<void>)> halfway() async {
      final c = await write('Headache, energy 3/10', at: yesterday);
      final go = assistant.go = Completer();
      final change = reword(
        c.id,
        'Sore throat, energy 6/10',
      ).then<Object?>((_) => null, onError: (Object e) => e);
      await assistant.reached.future;
      return (c.id, change, go);
    }

    test('a second correction comes after the first: an urgent reply '
        'stays', () async {
      final (id, change, go) = await halfway();
      final second = reword(id, 'Crushing chest pain and short of breath');
      await meanwhile(second);
      go.complete();
      expect(await change, isNull);
      await second;
      final own = Database.getMessagesForChat(id).first;
      expect(own.content, 'Crushing chest pain and short of breath');
      expect(reply(id), 'guided.emergency');
      expect(Database.getMessagesForChat(id), hasLength(2));
      expect(Database.getCheckInForDay(yesterday), isNull);
      expect(EntryCorrections.pending(), isEmpty);
    });

    test('deleted meanwhile: nothing of it comes back', () async {
      final (id, change, go) = await halfway();
      final deleted = repo().deleteChat(id);
      final late = reword(
        id,
        'Sore knee',
      ).then<Object?>((_) => null, onError: (Object e) => e);
      await meanwhile(Future.wait([deleted, late]));
      go.complete();
      await change;
      await deleted;
      expect(await late, isA<Exception>());
      expect(Database.getChatById(id), isNull);
      expect(Database.getMessagesForChat(id), isEmpty);
      expect(Database.getSetting<String>('entryCorrections'), '{}');
      await withClock(Clock.fixed(now), () => repo().finishChanges());
      expect(Database.getAllChats(), isEmpty);
    });

    test('deleted while a change that fails is busy', () async {
      final (id, change, go) = await halfway();
      final deleted = repo().deleteChat(id);
      await meanwhile(deleted);
      go.completeError(Exception('full'));
      expect(await change, isA<Exception>());
      await deleted;
      expect(Database.getChatById(id), isNull);
      expect(Database.getMessagesForChat(id), isEmpty);
      expect(EntryCorrections.rawOf(id), isNull);
      expect(SymptomDetails.rawOf(id), isNull);
      // What the day says stays, as whenever an entry is deleted.
      expect(Database.getCheckInForDay(yesterday)!.energy, 3);
      expect(EntryCorrections.pending(), isEmpty);
    });

    test('everything deleted meanwhile', () async {
      final (_, change, go) = await halfway();
      final wiped = Database.clearAllData();
      await meanwhile(wiped);
      go.complete();
      await change;
      await wiped;
      expect(Database.getAllChats(), isEmpty);
      expect(Database.getAllCheckIns(), isEmpty);
      expect(EntryCorrections.pending(), isEmpty);
    });

    test('an addition comes after it', () async {
      final (id, change, go) = await halfway();
      final added = write('Also my knee hurts', to: id);
      await meanwhile(added);
      go.complete();
      await change;
      await added;
      expect(
        [
          for (final m in Database.getMessagesForChat(id))
            if (m.isByUser) m.content,
        ],
        ['Sore throat, energy 6/10', 'Also my knee hurts'],
      );
    });
  });

  group('old words', () {
    /// The files that still have [word] in them.
    Future<List<String>> filesWith(String word) async {
      await Hive.close();
      final found = [
        for (final f in dir.listSync().whereType<File>())
          if (latin1.decode(f.readAsBytesSync()).contains(word))
            f.path.split('/').last,
      ];
      await Database.initForTesting(dir.path);
      return found;
    }

    test('are gone from the files once replaced', () async {
      final c = await write('Zebrawords headache');
      await reword(c.id, 'Sore knee');
      expect(await filesWith('Zebrawords'), isEmpty);
    });

    test('are gone once the entry is deleted', () async {
      final c = await write('Zebrawords headache');
      await reword(c.id, 'Zebrawords knee');
      expect(await filesWith('Zebrawords'), isNotEmpty);
      await repo().deleteChat(c.id);
      expect(await filesWith('Zebrawords'), isEmpty);
    });
  });

  group('an update of an earlier entry', () {
    const first = 'Went over on my ankle at football, its swollen';
    const better = 'ankle is way better today tbh, still a bit puffy';

    Future<(String, String)> two() async {
      final a = await write(first, at: DateTime(2026, 12, 20, 9));
      final b = await write(better, at: DateTime(2026, 12, 23, 9));
      expect(b.continuesId, a.id);
      expect(reply(b.id), contains('guided.update_better'));
      return (a.id, b.id);
    }

    bool hasCopy(String id) => Database.getMessagesForChat(
      id,
    ).any((m) => m.content.contains('Update: '));

    test('its words are about something else now', () async {
      final (a, b) = await two();
      await reword(b, 'Headache');
      expect(hasCopy(a), isFalse);
      expect(Database.getChatById(b)!.continuesId, isNull);
      expect(reply(b), isNot(contains('guided.update')));
    });

    test('the earlier one is about something else now', () async {
      final (a, b) = await two();
      await reword(a, 'Headache');
      expect(hasCopy(a), isFalse);
      expect(Database.getChatById(b)!.continuesId, isNull);
      expect(reply(b), isNot(contains('guided.update')));
    });

    test('a typo in the earlier one: linked, by its new name', () async {
      final (a, b) = await two();
      await reword(a, 'Went over on my ankle at tennis, its swollen');
      expect(hasCopy(a), isTrue);
      expect(Database.getChatById(b)!.continuesId, a);
      expect(reply(b), contains(Database.getChatById(a)!.title));
      expect(reply(b), isNot(contains('football')));
    });

    test('moved before it: its reply no longer says it is one', () async {
      final (a, b) = await two();
      await move(b, DateTime(2026, 12, 10, 9));
      expect(hasCopy(a), isFalse);
      expect(reply(b), isNot(contains('guided.update')));
    });
  });

  group('what goes with the entry', () {
    test('the line from onboarding, corrected right away', () async {
      await FirstLine.keep('Zebrawords headache since this morning');
      final c = await write('Zebrawords headache since this morning');
      final after = await reword(c.id, 'Sore knee since this morning');
      expect(FirstLine.waiting, isNull);
      expect(Database.getAllChats(), hasLength(1));
      expect(after.title, 'Sore knee since this morning');
      expect(after.topics.map((t) => t.tag), ['Knee pain']);
    });

    test("the doctor's report has the new words and day only", () async {
      final c = await write(
        'Headache 8/10, energy 3/10',
        at: DateTime(2026, 12, 20, 9),
      );
      await withClock(
        Clock.fixed(now),
        () => repo().changeEntry(
          c.id,
          words: 'Sore throat 4/10, energy 6/10',
          at: DateTime(2026, 12, 23, 9),
        ),
      );
      final chats = Database.getAllChats();
      final text = ReportBuilder(translate: _t, locale: 'en').build(
        chats: chats,
        checkIns: Database.getAllCheckIns(),
        options: ReportOptions(from: DateTime(2026, 12), to: now),
        fallbackSummaries: repo().fallbackSummaries(),
        generatedAt: now,
        name: 'Sam',
        words: {for (final c in chats) c.id: repo().userWords(c)},
        readings: repo().readingsIn(chats),
      );
      expect(text, contains('Sore throat'));
      expect(text, contains('gp.week 21 Dec Sore throat'));
      expect(text, isNot(contains('eadache')));
      expect(text, contains('gp.week 14 Dec gp.week_none'));
    });

    test('doses, trackers and the offer to list a medicine', () async {
      final meds = getIt<MedicineRepository>();
      final trackers = TrackerRepository();
      await meds.save(
        Medicine(id: 'm', name: 'Ibuprofen', added: DateTime(2026)),
      );
      await trackers.save(
        Tracker(
          id: 't',
          name: 'Coffee',
          kind: TrackerKind.count,
          icon: 'pill',
          added: DateTime(2026),
        ),
      );
      await trackers.setValue('t', 2, day: yesterday);
      final c = await write(
        'Took ibuprofen and naproxen for my headache',
        at: yesterday,
      );
      await withClock(
        Clock.fixed(now),
        () => repo().editPiece(
          c.id,
          const AddMedicine('Ibuprofen', medicineId: 'm'),
        ),
      );
      String? offer() =>
          withClock(Clock.fixed(now), () => MedicineMentions.next(meds.all()));
      expect(offer(), 'Naproxen');
      final dose = meds.doses().single;

      await reword(c.id, 'Took ibuprofen and diclofenac for my sore knee');
      expect(offer(), 'Diclofenac');
      // Marked by the user: their own, and it stays with the entry.
      expect(meds.doses().single.toJson(), dose.toJson());
      expect(EntryCorrections.doses(c.id), [dose.id]);

      final to = now.subtract(const Duration(days: 4));
      await move(c.id, to);
      expect(meds.doses().single.at, to);
      // What was tapped for a day is that day's, not the entry's.
      expect(trackers.valueOn('t', day: yesterday), 2);
      expect(trackers.values(), hasLength(1));

      await reword(c.id, 'Sore knee');
      expect(offer(), isNull);
      expect(meds.doses(), hasLength(1));
    });
  });
}
