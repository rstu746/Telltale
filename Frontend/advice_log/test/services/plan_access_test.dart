import 'package:advice_log/services/question_router.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'dart:io';

import 'package:advice_log/pages/chat/bloc/chat_bloc.dart';
import 'package:advice_log/pages/report/bloc/report_bloc.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/access.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/backup_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/plan_moments.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:advice_log/services/report_pdf.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:intl/date_symbol_data_local.dart';

String _t(String key, {Map<String, String>? args}) => key;

class _NoStore implements StoreGateway {
  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<List<PlusOffer>> offers() async => const [];

  @override
  Future<void> buy(PlusOffer offer) async {}

  @override
  Future<void> restore() async {}

  @override
  Stream<List<StoreEvent>> get events => const Stream.empty();
}

/// What the plan moments, the composer and the report do with and
/// without access, on a fake clock.
void main() {
  late Directory dir;
  late PlusService plus;
  final start = DateTime(2026, 12, 1, 10);

  setUp(() async {
    await initializeDateFormatting('en');
    dir = await Directory.systemTemp.createTemp('plan_access');
    await Database.initForTesting(dir.path);
    plus = PlusService(_NoStore())..start();
  });

  tearDown(() async {
    if (getIt.isRegistered<PlusService>()) {
      await getIt.unregister<PlusService>();
    }
    plus.dispose();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<void> takeTrial(DateTime at) => plus.handleForTest([
    StoreEvent(PlusPlan.trial.productId, PurchaseStatus.purchased, at),
  ]);

  DateTime day(int n) => start.add(Duration(days: n - 1));

  group('plan moments', () {
    test('no trial yet: one quiet line offering it', () {
      withClock(Clock.fixed(start), () {
        expect(PlanMoments.due(plus), PlanMoment.startTrial);
      });
    });

    test('the trial offer: the first week only, once a day, and a × for '
        'good', () async {
      Future<PlanMoment?> run(int n) =>
          withClock(Clock.fixed(day(n)), () async {
            PlanMoments.resetRun();
            await PlanMoments.startRun();
            return PlanMoments.due(plus);
          });
      addTearDown(PlanMoments.resetRun);
      expect(await run(1), PlanMoment.startTrial);
      // It stays for the whole run of the app.
      withClock(Clock.fixed(day(1).add(const Duration(hours: 3))), () {
        expect(PlanMoments.due(plus), PlanMoment.startTrial);
      });
      // Opened again the same day: not again.
      expect(await run(1), isNull);
      // The next day: once more.
      expect(await run(2), PlanMoment.startTrial);
      expect(await run(7), PlanMoment.startTrial, reason: 'day 7');
      // After the first week: no more offers on Home.
      expect(await run(8), isNull, reason: 'day 8');
      expect(await run(9), isNull, reason: 'day 9');
    });

    test('the × on the trial offer is remembered', () async {
      await withClock(Clock.fixed(start), () async {
        await PlanMoments.startRun();
        expect(PlanMoments.due(plus), PlanMoment.startTrial);
        await PlanMoments.closeOffer();
        expect(PlanMoments.due(plus), isNull);
      });
      await withClock(Clock.fixed(day(3)), () async {
        PlanMoments.resetRun();
        await PlanMoments.startRun();
        expect(PlanMoments.due(plus), isNull);
      });
      PlanMoments.resetRun();
      // The plans themselves are still there.
      expect(plus.trialStarted, isNull);
    });

    test('the first week counts from the first entry, when that is '
        'earlier', () async {
      await Database.createChat(title: 'Headache', createdAt: day(-20));
      withClock(Clock.fixed(start), () {
        expect(PlanMoments.firstUse(), DateTime(2026, 11, 10));
        expect(PlanMoments.due(plus), isNull);
      });
    });

    test('nothing in the first 24 days of the trial', () async {
      await withClock(Clock.fixed(start), () => takeTrial(start));
      for (final n in [1, 10, 24]) {
        withClock(Clock.fixed(day(n)), () {
          expect(PlanMoments.due(plus), isNull, reason: 'day $n');
        });
      }
    });

    test('day 25: the summary, once', () async {
      await withClock(Clock.fixed(start), () => takeTrial(start));
      await withClock(Clock.fixed(day(25)), () async {
        expect(PlanMoments.due(plus), PlanMoment.trialSummary);
        await PlanMoments.dismiss(PlanMoment.trialSummary);
        expect(PlanMoments.due(plus), isNull);
      });
      withClock(Clock.fixed(day(28)), () {
        expect(PlanMoments.due(plus), isNull);
      });
    });

    test('day 31: the end of the trial once, then one quiet line', () async {
      await withClock(Clock.fixed(start), () => takeTrial(start));
      await withClock(Clock.fixed(day(31)), () async {
        expect(PlanMoments.due(plus), PlanMoment.trialEnded);
        await PlanMoments.dismiss(PlanMoment.trialEnded);
        expect(PlanMoments.due(plus), PlanMoment.quietLine);
        // The quiet line cannot be dismissed into silence by mistake,
        // but it is all there is.
        await PlanMoments.dismiss(PlanMoment.quietLine);
        expect(PlanMoments.due(plus), PlanMoment.quietLine);
      });
      withClock(Clock.fixed(day(90)), () {
        expect(PlanMoments.due(plus), PlanMoment.quietLine);
      });
    });

    test('three days before a set appointment, once per appointment', () async {
      await withClock(Clock.fixed(start), () => takeTrial(start));
      await PlanMoments.setNextAppointment(day(10));
      withClock(Clock.fixed(day(6)), () {
        expect(PlanMoments.due(plus), isNull, reason: '4 days before');
      });
      await withClock(Clock.fixed(day(7)), () async {
        expect(PlanMoments.due(plus), PlanMoment.appointment);
        await PlanMoments.dismiss(PlanMoment.appointment);
        expect(PlanMoments.due(plus), isNull);
      });
      withClock(Clock.fixed(day(11)), () {
        expect(PlanMoments.due(plus), isNull, reason: 'after it');
      });
      // A new appointment, after the trial: its own moment first.
      await PlanMoments.setNextAppointment(day(40));
      withClock(Clock.fixed(day(38)), () {
        expect(PlanMoments.due(plus), PlanMoment.appointment);
      });
    });

    test('with a plan, nothing at all', () async {
      await withClock(Clock.fixed(start), () async {
        await takeTrial(start);
        await plus.handleForTest([
          StoreEvent(
            PlusPlan.lifetime.productId,
            PurchaseStatus.purchased,
            start,
          ),
        ]);
      });
      await PlanMoments.setNextAppointment(day(32));
      for (final n in [25, 30, 31, 60]) {
        withClock(Clock.fixed(day(n)), () {
          expect(PlanMoments.due(plus), isNull, reason: 'day $n');
        });
      }
    });

    test('the summary counts entries since the trial, patterns and '
        'reports', () async {
      await withClock(Clock.fixed(start), () => takeTrial(start));
      await PlanMoments.countReport();
      await PlanMoments.countReport();
      final s = await PlanMoments.summary(plus, patterns: () async => 1);
      expect(s.reports, 2);
      expect(s.patterns, 1);
      expect(s.entries, 0);
    });
  });

  group('after the trial', () {
    late ChatRepository chats;

    setUp(() {
      chats = ChatRepository(
        AssistantService(
          engine: () => null,
          guided: GuidedAssistant(translate: _t),
        ),
        SettingsRepository(),
      );
    });

    Future<void> settle(ChatBloc bloc) async {
      await Future<void>.delayed(Duration.zero);
      for (var i = 0; i < 400; i++) {
        if (!bloc.state.isLoading && bloc.state is! InitialChatState) return;
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    test('a new entry waits for a plan, and the text is kept', () async {
      final bloc = ChatBloc(chats, canLog: () => false);
      addTearDown(bloc.close);
      bloc.add(InitialChatEvent());
      await settle(bloc);
      bloc.add(SendMessageEvent(message: 'Headache again this afternoon'));
      await settle(bloc);
      expect(bloc.state.needsPlan, isTrue);
      expect(bloc.state.unsentText, 'Headache again this afternoon');
      expect(Database.getAllChats(), isEmpty);
    });

    test('words a safety rule picks up are still sent, with the safety '
        'text', () async {
      const text = 'Crushing chest pain spreading to my left arm';
      expect(SafetyService().assess(text), isNot(SafetyLevel.none));
      final bloc = ChatBloc(chats, canLog: () => false);
      addTearDown(bloc.close);
      bloc.add(InitialChatEvent());
      await settle(bloc);
      bloc.add(SendMessageEvent(message: text));
      await settle(bloc);
      expect(bloc.state.needsPlan, isFalse);
      expect(bloc.state.safety, isNot(SafetyLevel.none));
      expect(Database.getAllChats(), hasLength(1));
    });

    for (final text in [
      // Jordan's case, the back red flags and a "do you have it now?".
      'My heart is racing and I can\'t catch my breath',
      'Mijn hart gaat tekeer en ik krijg geen lucht',
      'Back pain and numbness around my groin',
      'Rugpijn en mijn been wordt steeds zwakker',
      'Lower back pain that keeps me up at night and I\'m losing weight',
      'Ik had gisteren pijn op de borst',
    ]) {
      test('never held back by the plan: $text', () async {
        final bloc = ChatBloc(chats, canLog: () => false);
        addTearDown(bloc.close);
        bloc.add(InitialChatEvent());
        await settle(bloc);
        bloc.add(SendMessageEvent(message: text));
        await settle(bloc);
        expect(bloc.state.needsPlan, isFalse);
        expect(Database.getAllChats(), hasLength(1));
      });
    }

    // Questions about one's own data or the app are answered, plan or no
    // plan: they store nothing that counts.
    for (final text in [
      'How many headache days did I have this month?',
      'wat was mijn laatste bloeddruk?',
      'does any of what i type here leave the phone?',
    ]) {
      test('a question about my data or the app goes through: $text', () async {
        final withAnswers = ChatRepository(
          AssistantService(
            engine: () => null,
            guided: GuidedAssistant(translate: _t),
            answers: () async => AnswerLibrary.fromJson(
              File(AnswerLibrary.asset).readAsStringSync(),
            ),
          ),
          SettingsRepository(),
        );
        final bloc = ChatBloc(withAnswers, canLog: () => false);
        addTearDown(bloc.close);
        bloc.add(InitialChatEvent());
        await settle(bloc);
        bloc.add(SendMessageEvent(message: text));
        await settle(bloc);
        expect(bloc.state.needsPlan, isFalse);
        expect(Database.getAllChats(), hasLength(1));
        expect(
          QuestionRouter.isPureQuestion(Database.getAllChats().single),
          isTrue,
        );
      });
    }

    test('a medical question still waits for a plan', () async {
      final bloc = ChatBloc(chats, canLog: () => false);
      addTearDown(bloc.close);
      bloc.add(InitialChatEvent());
      await settle(bloc);
      bloc.add(SendMessageEvent(message: 'shld i worry?'));
      await settle(bloc);
      expect(bloc.state.needsPlan, isTrue);
    });

    test('with access, the composer is not touched', () async {
      final bloc = ChatBloc(chats, canLog: () => true);
      addTearDown(bloc.close);
      bloc.add(InitialChatEvent());
      await settle(bloc);
      bloc.add(SendMessageEvent(message: 'Headache again this afternoon'));
      await settle(bloc);
      expect(bloc.state.needsPlan, isFalse);
      expect(Database.getAllChats(), hasLength(1));
    });

    test('what was written stays readable, exportable and in the GP '
        'report', () async {
      await chats.sendMessage(
        content: 'Headache since this morning',
        languageCode: 'en',
      );
      // A trial taken long ago, and no plan.
      final long = DateTime(2025, 1, 1);
      await withClock(Clock.fixed(long), () => takeTrial(long));
      getIt.registerSingleton<PlusService>(plus);
      expect(Access.has, isFalse);

      // Read and search.
      expect(Database.getAllChats(), hasLength(1));
      // Export: CSV and backup.
      final csv = BackupService(iterations: 1000).exportCsv();
      expect(csv.values.join(), contains('Headache since this morning'));

      // The GP report of what is there.
      for (final register in [
        () => getIt.registerSingleton(ExerciseRepository()),
        () => getIt.registerSingleton(MedicineRepository()),
        () => getIt.registerSingleton(TrackerRepository()),
      ]) {
        register();
      }
      addTearDown(() async {
        await getIt.unregister<ExerciseRepository>();
        await getIt.unregister<MedicineRepository>();
        await getIt.unregister<TrackerRepository>();
      });
      final bloc = ReportBloc(chats, CheckInRepository(), SettingsRepository());
      addTearDown(bloc.close);
      bloc.add(InitReportEvent(locale: 'en'));
      final ready =
          await bloc.stream.firstWhere((s) => s is ReportReadyState)
              as ReportReadyState;
      expect(ready.entries, hasLength(1));
      // The report for the GP, with its key numbers, exports as a PDF.
      expect(ready.text, contains('GP.KEY_NUMBERS'));
      expect(ready.text, isNot(contains('GP.KEY_NONE')));
      final pdf = await ReportPdf.build(
        ready.text,
        tables: ready.tables,
        newPageBefore: ready.pageTwoHeading,
      );
      expect(pdf, isNotEmpty);
      // Narrowed (focus) reports are a plan feature.
      expect(ready.canFocus, isFalse);
    });
  });
}
