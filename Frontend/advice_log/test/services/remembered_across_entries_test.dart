import 'dart:convert';
import 'dart:io';

import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

String Function(String, {Map<String, String>? args}) _translator(String lang) {
  final data = jsonDecode(
    File('assets/translations/$lang.json').readAsStringSync(),
  );
  return (key, {args}) {
    Object? node = data;
    for (final part in key.split('.')) {
      node = node is Map ? node[part] : null;
    }
    var text = node is String ? node : key;
    args?.forEach((k, v) => text = text.replaceAll('{$k}', v));
    return text;
  };
}

/// A new entry is read with the ones before it.
void main() {
  setUpAll(() => initializeDateFormatting());
  group('remembered across entries', () {
    late Directory dir;
    late ChatRepository repo;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('healthlog_watch');
      await Database.initForTesting(dir.path);
      final t = _translator('nl');
      repo = ChatRepository(
        AssistantService(
          engine: () => null,
          guided: GuidedAssistant(translate: t),
          guide: JournalGuide(translate: t),
        ),
        SettingsRepository(),
      );
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    test('a new entry says what goes on and what is new', () async {
      await repo.sendMessage(
        content: 'Rugpijn na het tillen van dozen',
        languageCode: 'nl',
      );
      final second = await repo.sendMessage(
        content: 'Mijn rug doet pijn en nu ook mijn schouder',
        languageCode: 'nl',
      );
      final reply = second.chat.messages.last.content;
      // Plain words and a date, never a tally or "day 2".
      expect(reply, startsWith('Je rugpijn houdt nog aan (sinds '));
      expect(reply, contains('Je schouderpijn is nieuw.'));
      expect(reply, isNot(contains('dag ')));
      expect(reply, isNot(contains('keer')));
    });
  });
}
