import 'dart:async';
import 'dart:io';

import 'package:advice_log/pages/journal/bloc/journal_bloc.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

String _t(String key, {Map<String, String>? args}) => key;

void main() {
  late Directory dir;
  late ChatRepository chats;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('journal_delete');
    await Database.initForTesting(dir.path);
    chats = ChatRepository(
      AssistantService(
        engine: () => null,
        guided: GuidedAssistant(translate: _t),
      ),
      SettingsRepository(),
    );
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test(
    'deleting from the Journal tells the other tabs, once it is gone',
    () async {
      final r = await chats.sendMessage(
        content: 'My knee has been aching for a few days',
        languageCode: 'en',
      );
      final bloc = JournalBloc(chats);
      addTearDown(bloc.close);

      final done = Completer<int>();
      bloc.add(
        DeleteEntryEvent(
          r.chat.chat.id,
          // What the other tabs would read when they refresh.
          onDeleted: () => done.complete(Database.getAllChats().length),
        ),
      );
      expect(await done.future.timeout(const Duration(seconds: 5)), 0);
      expect(bloc.state, isA<JournalLoadedState>());
      expect((bloc.state as JournalLoadedState).chats, isEmpty);
    },
  );
}
