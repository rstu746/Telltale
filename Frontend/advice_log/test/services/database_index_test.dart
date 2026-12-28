import 'dart:io';

import 'package:advice_log/services/database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_index');
    await Database.initForTesting(dir.path);
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<void> say(String chatId, String text, int minute) =>
      Database.createMessage(
        chatId: chatId,
        content: text,
        isByUser: true,
        timestamp: DateTime(2026, 11, 1, 9, minute),
      );

  test('entries are listed by when they were made, newest first', () async {
    final older = await Database.createChat(
      title: 'Old',
      createdAt: DateTime(2026, 10, 30),
    );
    final newer = await Database.createChat(
      title: 'New',
      createdAt: DateTime(2026, 11, 2),
    );
    // A follow-up note on the old entry today must not move it up.
    await Database.updateChat(older.copyWith(updatedAt: DateTime(2026, 11, 5)));
    expect(Database.getAllChats().map((c) => c.id), [newer.id, older.id]);
  });

  test('messages per entry stay right through every write', () async {
    await say('a', 'a2', 2);
    await say('b', 'b1', 1);
    await say('a', 'a1', 1);
    expect(Database.getMessagesForChat('a').map((m) => m.content), [
      'a1',
      'a2',
    ]);
    expect(Database.getMessagesForChat('b').length, 1);

    await Database.deleteAllMessagesForChat('b');
    expect(Database.getMessagesForChat('b'), isEmpty);
    expect(Database.getMessagesForChat('b').length, 0);

    await Database.clearAllData();
    expect(Database.getMessagesForChat('a'), isEmpty);
    await say('a', 'after clear', 3);
    expect(Database.getMessagesForChat('a').single.content, 'after clear');
  });

  test('the index is built from what is on disk when the app opens', () async {
    await say('a', 'kept', 1);
    await say('b', 'other', 2);
    await Hive.close();
    await Database.initForTesting(dir.path);
    expect(Database.getMessagesForChat('a').single.content, 'kept');
    expect(Database.getMessagesForChat('b').length, 1);
  });
}
