import 'dart:io';

import 'package:advice_log/pages/report/bloc/report_bloc.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/alarm_review.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/gp_report.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/packs/packs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';

String _t(String key, {Map<String, String>? args}) => key;

/// The review before sharing, end to end: what the user removes leaves
/// the report and nothing else; own words only when chosen; an alarm the
/// user dismissed is not in the report.
void main() {
  late Directory dir;
  late ChatRepository chats;

  setUp(() async {
    await initializeDateFormatting('en');
    dir = await Directory.systemTemp.createTemp('gp_report_flow');
    await Database.initForTesting(dir.path);
    getIt
      ..registerSingleton(ExerciseRepository())
      ..registerSingleton(MedicineRepository())
      ..registerSingleton(TrackerRepository());
    chats = ChatRepository(
      AssistantService(
        engine: () => null,
        guided: GuidedAssistant(translate: _t),
      ),
      SettingsRepository(),
    );
  });

  tearDown(() async {
    await getIt.unregister<ExerciseRepository>();
    await getIt.unregister<MedicineRepository>();
    await getIt.unregister<TrackerRepository>();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<String> write(String text) async {
    final r = await chats.sendMessage(content: text, languageCode: 'en');
    return r.chat.chat.id;
  }

  Future<(ReportBloc, ReportReadyState)> open() async {
    final bloc = ReportBloc(chats, CheckInRepository(), SettingsRepository());
    addTearDown(bloc.close);
    bloc.add(InitReportEvent(locale: 'en'));
    final ready =
        await bloc.stream.firstWhere((s) => s is ReportReadyState)
            as ReportReadyState;
    return (bloc, ready);
  }

  Future<ReportReadyState> after(ReportBloc bloc, ReportEvent event) async {
    final next = bloc.stream.firstWhere((s) => s is ReportReadyState);
    bloc.add(event);
    return await next as ReportReadyState;
  }

  test(
    'the period starts at the first entry when there was no visit',
    () async {
      await write('Headache since this morning');
      final (_, ready) = await open();
      expect(ready.presetDays, ReportBloc.sinceVisit);
      final today = DateTime.now();
      expect(ready.options.from, DateTime(today.year, today.month, today.day));
      expect(ready.lastVisit, isNull);
    },
  );

  test('own words only when the patient turns them on', () async {
    final id = await write('Headache since this morning');
    final (bloc, ready) = await open();
    expect(ready.text, isNot(contains('Headache since this morning')));
    expect(
      ready.review.where((r) => r.kind == ReviewKind.ownWords).single.chatId,
      id,
    );
    final quoted = await after(bloc, SetReportOwnWordsEvent(id, on: true));
    expect(quoted.text, contains('"Headache since this morning"'));
    final off = await after(bloc, SetReportOwnWordsEvent(id, on: false));
    expect(off.text, isNot(contains('Headache since this morning')));
  });

  test('removing in the review changes the report only', () async {
    final head = await write('Headache since this morning');
    final knee = await write('My knee hurts after running');
    final (bloc, ready) = await open();
    expect(ready.entries.map((e) => e.id), containsAll([head, knee]));
    await after(bloc, SetReportOwnWordsEvent(knee, on: true));

    final removed = await after(
      bloc,
      SetReportRemovedEvent(knee, removed: true),
    );
    expect(removed.entries.map((e) => e.id), [head]);
    expect(removed.text, isNot(contains('My knee hurts after running')));
    // The journal keeps it, with its words.
    expect(Database.getAllChats().map((c) => c.id), contains(knee));
    expect(chats.userWords(Database.getChatById(knee)!), contains('knee'));

    // Put back: in the report again, as it was.
    final back = await after(bloc, SetReportRemovedEvent(knee, removed: false));
    expect(back.entries.map((e) => e.id), containsAll([head, knee]));
    expect(back.text, contains('"My knee hurts after running"'));
    expect(back.choices.kept, contains(knee));
  });

  test('an alarm: listed for review, removable, and absent once '
      'dismissed', () async {
    final id = await write('I have crushing chest pain and I can\'t breathe');
    expect(chats.alarmOf(Database.getChatById(id)!), isNotNull);
    final (bloc, ready) = await open();
    expect(ready.text, contains('REPORT.DOC_ALARMS'));
    expect(
      ready.review.where((r) => r.kind == ReviewKind.alarm).single.chatId,
      id,
    );
    expect(ready.toCheck, 1);

    // Removed in the review: out of the report, still in the journal.
    final removed = await after(
      bloc,
      SetReportAlarmRemovedEvent(id, removed: true),
    );
    expect(removed.text, isNot(contains('REPORT.DOC_ALARMS')));
    expect(removed.toCheck, 0);
    await after(bloc, SetReportAlarmRemovedEvent(id, removed: false));

    // "This wasn't an emergency": not in the report, not asked about.
    await AlarmReview.dismiss(id, 1);
    final dismissed = await after(bloc, RefreshReportEvent());
    expect(dismissed.text, isNot(contains('REPORT.DOC_ALARMS')));
    expect(dismissed.text, isNot(contains('crushing chest pain')));
    expect(dismissed.review.where((r) => r.kind == ReviewKind.alarm), isEmpty);
  });

  test('one line per pack the patient follows, on page 1', () async {
    await write('Migraine since this morning, took sumatriptan');
    var (_, ready) = await open();
    expect(ready.text, isNot(contains('GP.PACKS')));
    await Packs.set(PackId.migraine, true);
    await Packs.set(PackId.bloodPressure, true);
    (_, ready) = await open();
    final page1 = ready.text.substring(
      0,
      ready.text.indexOf(ready.pageTwoHeading),
    );
    expect(page1, contains('GP.PACKS\n- gp.pack_migraine\n- gp.pack_bp\n'));
    expect(page1.indexOf('GP.PACKS'), lessThan(page1.indexOf('GP.MEDICINES')));
  });
}
