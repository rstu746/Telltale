import 'dart:io';

import 'package:advice_log/pages/symptoms/bloc/symptoms_bloc.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/patterns/pattern_engine.dart';
import 'package:advice_log/services/patterns/pattern_finder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';

String _t(String key, {Map<String, String>? args}) => key;

void main() {
  late Directory dir;
  late ChatRepository chats;

  setUp(() async {
    await initializeDateFormatting('en');
    dir = await Directory.systemTemp.createTemp('symptoms_finder');
    await Database.initForTesting(dir.path);
    chats = ChatRepository(
      AssistantService(
        engine: () => null,
        guided: GuidedAssistant(translate: _t),
      ),
      SettingsRepository(),
    );
    await chats.sendMessage(
      content: 'Busy day at work, headache this afternoon',
      languageCode: 'en',
    );
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<SymptomsReadyState> next(
    SymptomsBloc bloc,
    bool Function(SymptomsReadyState) done,
  ) => bloc.stream
      .where((s) => s is SymptomsReadyState && done(s))
      .cast<SymptomsReadyState>()
      .first
      .timeout(const Duration(seconds: 10));

  test('one day logged: the finder says it has not enough yet, and '
      'claims nothing', () async {
    final bloc = SymptomsBloc(chats, CheckInRepository(), translate: _t)
      ..add(LoadSymptomsEvent(days: 30));
    final s = await next(bloc, (s) => s.finder != null);
    final report = s.finder!.report;
    expect(report.enoughData, isFalse);
    expect(report.patterns, isEmpty);
    expect(report.earlySigns, isEmpty);
    expect(s.finder!.words.notEnough(report), 'finder.not_enough');
    // A busy day and a complaint were read from the words.
    expect(report.features.map((f) => f.id), contains('busy'));
    expect(report.features.any((f) => f.id.startsWith('cx:')), isTrue);
    await bloc.close();
  });

  test('a hunch is kept, counted from the first day, and can be '
      'removed', () async {
    final bloc = SymptomsBloc(chats, CheckInRepository(), translate: _t)
      ..add(LoadSymptomsEvent(days: 30));
    final s = await next(bloc, (s) => s.finder != null);
    final headache = s.finder!.report.features.firstWhere(
      (f) => f.id.startsWith('cx:'),
    );
    final hunch = Hunch('busy', headache.id, Lag.sameDay);

    bloc.add(AddHunchEvent(hunch));
    final added = await next(bloc, (s) => s.finder!.report.hunches.isNotEmpty);
    expect(Hunches.all(), [hunch]);
    final f = added.finder!.report.hunches.single;
    expect(f.hunch, isTrue);
    expect(f.level, FindingLevel.earlySign);
    expect(f.count.exposed, 1);
    expect(f.count.a, 1);

    // Twice is once.
    await Hunches.add(hunch);
    expect(Hunches.all(), hasLength(1));

    bloc.add(RemoveHunchEvent(hunch));
    await next(bloc, (s) => s.finder!.report.hunches.isEmpty);
    expect(Hunches.all(), isEmpty);
    await bloc.close();
  });

  test('at most 5 hunches', () async {
    for (var i = 0; i < 7; i++) {
      await Hunches.add(Hunch('busy', 'cx:$i', Lag.nextDay));
    }
    expect(Hunches.all(), hasLength(Hunches.max));
  });
}
