import 'dart:async';
import 'dart:io';

import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/llm/on_device_llm_engine.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoModels implements OnDeviceModelService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('saving and changing', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('waiting');
      await Database.initForTesting(dir.path);
    });

    test('a second entry is saved while the first is still answered', () async {
      final answer = Completer<void>();
      final log = <String>[];
      final first = Database.alongside(() async {
        log.add('first saved');
        await answer.future;
        log.add('first answered');
      });
      await Database.alongside(() async => log.add('second saved'));
      expect(log, ['first saved', 'second saved']);
      answer.complete();
      await first;
    });

    test('two additions to one entry go one after the other', () async {
      final answer = Completer<void>();
      final log = <String>[];
      final first = Database.alongside(() async {
        await answer.future;
        log.add('first');
      }, chatId: 'a');
      final second = Database.alongside(
        () async => log.add('second'),
        chatId: 'a',
      );
      final third = Database.alongside(
        () async => log.add('third'),
        chatId: 'a',
      );
      await Database.alongside(() async => log.add('other entry'), chatId: 'b');
      expect(log, ['other entry']);
      answer.complete();
      await Future.wait([first, second, third]);
      expect(log, ['other entry', 'first', 'second', 'third']);
    });

    test('a change waits for savings, and savings for a change', () async {
      final answer = Completer<void>(), change = Completer<void>();
      final log = <String>[];
      final saving = Database.alongside(() async {
        await answer.future;
        log.add('answered');
      });
      final changing = Database.oneAtATime(() async {
        log.add('change starts');
        await Database.alongside(() async => log.add('part of the change'));
        await change.future;
        log.add('change ends');
      });
      await pumpEventQueue();
      expect(log, isEmpty);
      answer.complete();
      await saving;
      await pumpEventQueue();
      final later = Database.alongside(() async => log.add('saved after'));
      final next = Database.oneAtATime(() async => log.add('next change'));
      await pumpEventQueue();
      expect(log, ['answered', 'change starts', 'part of the change']);
      change.complete();
      await Future.wait([changing, later, next]);
      expect(log.sublist(3, 4), ['change ends']);
      expect(log.sublist(4), unorderedEquals(['saved after', 'next change']));
    });

    test('a failed one keeps nothing waiting', () async {
      await expectLater(
        Database.alongside<void>(() async => throw StateError('x')),
        throwsStateError,
      );
      await expectLater(
        Database.oneAtATime<void>(() async => throw StateError('x')),
        throwsStateError,
      );
      expect(await Database.oneAtATime(() async => 1), 1);
      expect(await Database.alongside(() async => 2), 2);
    });
  });

  test('a model that hangs is given up on, until it is done', () async {
    final before = OnDeviceLlmEngine.limit;
    addTearDown(() => OnDeviceLlmEngine.limit = before);
    OnDeviceLlmEngine.limit = const Duration(milliseconds: 40);
    final engine = OnDeviceLlmEngine(_NoModels());
    final hangs = Completer<String>();
    await expectLater(
      engine.limited(() => hangs.future),
      throwsA(isA<LlmException>()),
    );
    // Not started next to the one that still runs.
    var started = false;
    await expectLater(() async {
      await engine.limited(() async => started = true);
    }(), throwsA(isA<LlmException>()));
    expect(started, isFalse);
    hangs.complete('late');
    await pumpEventQueue();
    expect(await engine.limited(() async => 'fine'), 'fine');
  });
}
