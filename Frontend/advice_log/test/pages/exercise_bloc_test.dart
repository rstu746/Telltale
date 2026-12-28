import 'dart:convert';
import 'dart:io';

import 'package:advice_log/service_locator.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/pages/exercise/bloc/exercise_bloc.dart';
import 'package:advice_log/pages/exercise/widgets/exercise_cards.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/repositories/programme_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:advice_log/services/programmes.dart';
import 'package:advice_log/services/training_insights.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

String _t(String key, {Map<String, String>? args}) => key;

Map<String, dynamic> _strings(String lang) =>
    jsonDecode(File('assets/translations/$lang.json').readAsStringSync())
        as Map<String, dynamic>;

void main() {
  group('the Exercise tab', () {
    late Directory dir;
    late ChatRepository chats;
    late ExerciseRepository exercise;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('exercise_bloc');
      await Database.initForTesting(dir.path);
      chats = ChatRepository(
        AssistantService(
          engine: () => null,
          guided: GuidedAssistant(translate: _t),
        ),
        SettingsRepository(),
      );
      exercise = ExerciseRepository();
    });

    tearDown(() async {
      if (getIt.isRegistered<PlusService>()) {
        await getIt.unregister<PlusService>();
      }
      await Hive.close();
      await dir.delete(recursive: true);
    });

    Future<ExerciseReadyState> load(
      ExerciseBloc bloc, {
      String? languageCode,
    }) async {
      final next = bloc.stream.firstWhere((s) => s is ExerciseReadyState);
      bloc.add(LoadExerciseEvent(languageCode: languageCode));
      return await next as ExerciseReadyState;
    }

    ExerciseBloc newBloc({bool plus = false}) {
      if (getIt.isRegistered<PlusService>()) getIt.unregister<PlusService>();
      getIt.registerSingleton(PlusService(AppStoreGateway(), forced: plus));
      final bloc = ExerciseBloc(
        exercise,
        chats,
        CheckInRepository(),
        programmes: ProgrammeRepository(exercise),
        translate: _t,
      );
      addTearDown(bloc.close);
      return bloc;
    }

    test('logged sessions are on the day they were done', () async {
      await exercise.log(activity: Activity.walk, minutes: 30);
      final s = await load(newBloc());
      expect(s.today.single.activity, Activity.walk);
      expect(s.yesterday, isEmpty);
      expect(s.recent.length, 1);
      expect(s.week.sessions.length, 1);
    });

    test('a pain from the journal is noted, with no exercises', () async {
      await chats.sendMessage(
        content: 'My knee has been aching for a few days',
        languageCode: 'en',
      );
      final bloc = newBloc();
      final s = await load(bloc);
      expect(s.pains, isNotEmpty);
      expect(s.painInLegs, isTrue);
      expect(s.alarms, isEmpty);
    });

    test('an alarm in the journal pauses the plan', () async {
      await chats.sendMessage(
        content: 'Crushing chest pain spreading to my left arm',
        languageCode: 'en',
      );
      final s = await load(newBloc());
      expect(s.alarm, isNotNull);
      expect(s.alarms.single.$2, isNotEmpty);
    });

    test('programmes are part of Plus; weekly goals are not gated', () async {
      final free = await load(newBloc());
      expect(free.programmesUnlocked, isFalse);
      expect(free.programme, isNull);

      await ProgrammeRepository(exercise).start(Programmes.strength);
      final plus = await load(newBloc(plus: true));
      expect(plus.programmesUnlocked, isTrue);
      expect(plus.programme, Programmes.strength);
      expect(plus.programmeProgress!.week, 0);
      expect(plus.statusOf(Programmes.strength), ProgrammeStatus.ready);
    });

    test(
      'a sore knee pauses the programme: the GP or physio says when',
      () async {
        await chats.sendMessage(
          content: 'My knee has been aching for a few days',
          languageCode: 'en',
        );
        final s = await load(newBloc(plus: true));
        expect(s.legPainLabel, isNotNull);
        for (final p in Programmes.all) {
          expect(s.statusOf(p), ProgrammeStatus.paused);
        }
      },
    );

    test('an alarm pauses the programme', () async {
      await chats.sendMessage(
        content: 'Crushing chest pain spreading to my left arm',
        languageCode: 'en',
      );
      final s = await load(newBloc(plus: true));
      for (final p in Programmes.all) {
        expect(s.statusOf(p), ProgrammeStatus.paused);
      }
    });

    test('a deleted entry leaves the tab on the next load', () async {
      final r = await chats.sendMessage(
        content: 'My knee has been aching for a few days',
        languageCode: 'en',
      );
      final bloc = newBloc();
      expect((await load(bloc)).pains, isNotEmpty);
      await chats.deleteChat(r.chat.chat.id);
      expect((await load(bloc)).pains, isEmpty);
    });
  });

  group('personal bests', () {
    ExerciseSession run(double km, int minutes, DateTime at) => ExerciseSession(
      id: '$at',
      at: at,
      activity: Activity.run,
      minutes: minutes,
      distanceKm: km,
    );

    test('a run at walking pace is no fastest pace', () {
      // 5 km in 57 minutes: 11:24 /km, 18:20 /mi.
      final bests = TrainingInsights.bests([
        run(5, 57, DateTime(2026, 11, 20)),
      ]);
      expect(bests.map((b) => b.kind), ['distance']);
    });

    test('a real run still sets one', () {
      final bests = TrainingInsights.bests([
        run(5, 57, DateTime(2026, 11, 20)),
        run(5, 30, DateTime(2026, 11, 22)),
      ]);
      final pace = bests.singleWhere((b) => b.kind == 'pace');
      expect(pace.value, 6.0);
    });

    test('the activity reads mid-sentence in lower case', () {
      expect(midSentence('Run'), 'run');
      expect(midSentence('Hardlopen'), 'hardlopen');
      expect(midSentence('HIIT'), 'HIIT');
    });
  });

  group('words', () {
    for (final lang in ['en', 'nl']) {
      test('$lang: how hard and how it felt are two scales', () {
        final s = _strings(lang);
        final exercise = s['exercise'] as Map<String, dynamic>;
        final training = s['training'] as Map<String, dynamic>;
        final hard = (exercise['effort'] as Map)['hard'] as String;
        final sluggish = training['feel_sluggish'] as String;
        expect(sluggish.toLowerCase(), isNot(hard.toLowerCase()));
        expect(
          (training['readiness_scale'] as String).toLowerCase(),
          contains(sluggish.toLowerCase()),
        );
        expect(feelKey(1), 'training.feel_sluggish');
        expect(feelKey(3), 'training.feel_3');
      });

      test('$lang: sleep comes from the phone\'s own health app', () {
        final training = _strings(lang)['training'] as Map<String, dynamic>;
        final hint = training['readiness_hint_platform'] as String;
        expect(hint, contains('{platform}'));
        expect(hint, isNot(contains('Apple')));
      });
    }
  });
}
