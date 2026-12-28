import 'dart:convert';
import 'dart:io';

import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/patterns/pattern_reader.dart';
import 'package:advice_log/services/patterns/pattern_work.dart';
import 'package:advice_log/services/patterns/spotted_patterns.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

String Function(String, {Map<String, String>? args}) _en() {
  final data = jsonDecode(
    File('assets/translations/en.json').readAsStringSync(),
  );
  return (key, {args}) {
    Object? node = data;
    for (final part in key.split('.')) {
      node = (node as Map)[part];
    }
    var text = node as String;
    args?.forEach((k, v) => text = text.replaceAll('{$k}', v));
    return text;
  };
}

/// Counts the reads across the entries; answers with no links.
class _Engine implements LlmEngine {
  int calls = 0;

  @override
  LlmLocation get location => LlmLocation.device;

  @override
  String get displayName => 'Test';

  @override
  Future<String> chat({
    required String system,
    required List<LlmTurn> history,
    double? temperature,
    int? maxOutputTokens,
    void Function(String partial)? onPartial,
  }) async => '';

  @override
  Future<Map<String, dynamic>> json({
    required String system,
    required String prompt,
    required Map<String, dynamic> schema,
    int? maxOutputTokens,
  }) async {
    calls++;
    return const {'links': []};
  }
}

final DateTime _start = DateTime(2026, 11, 2);

/// Day [d] at [hour].
DateTime _at(int d, [int hour = 20]) =>
    DateTime(_start.year, _start.month, _start.day + d, hour);

void main() {
  late Directory dir;
  late _Engine engine;
  late ChatRepository repo;
  late DateTime now;
  var charging = false;
  var day = 0;
  final t = _en();

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('read_less');
    await Database.initForTesting(dir.path);
    engine = _Engine();
    charging = false;
    day = 0;
    now = _at(0);
    repo = ChatRepository(
      AssistantService(
        engine: () => null,
        guided: GuidedAssistant(translate: t),
        guide: JournalGuide(translate: t),
      ),
      SettingsRepository(),
      onEntryLogged: (chat) => PatternWork.entryLogged(chat, ''),
    );
    getIt.registerSingleton<ChatRepository>(repo);
    getIt.registerSingleton<CheckInRepository>(CheckInRepository());
    getIt.registerSingleton<PatternReader>(PatternReader(() => engine));
    SpottedLinks.detailsOf = null;
    SpottedPatterns.invalidate();
    PatternWork.quiet = Duration.zero;
    PatternWork.charging = () async => charging;
  });

  tearDown(() async {
    await PatternWork.idle;
    PatternWork.reset();
    await getIt.unregister<ChatRepository>();
    await getIt.unregister<CheckInRepository>();
    await getIt.unregister<PatternReader>();
    SpottedPatterns.invalidate();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  /// Runs [f] with the clock at [now] (also in the timers it starts).
  Future<T> at<T>(Future<T> Function() f) =>
      withClock(Clock(() => now), () async {
        final result = await f();
        await PatternWork.idle;
        return result;
      });

  Future<void> log(String text) =>
      at(() => repo.sendMessage(content: text, languageCode: 'en', at: now));

  /// One headache entry a day for [n] days, from the day after the last.
  Future<void> headaches(int n) async {
    for (var i = 0; i < n; i++) {
      now = _at(day++);
      await log('Headache, only one glass of water');
    }
  }

  test('nothing before the 5th entry; the first read right after it', () async {
    await headaches(4);
    expect(await at(() async => SpottedLinks.due()), isNull);
    expect(engine.calls, 0);
    await headaches(1);
    // Not charging, the app not just opened: the first read comes anyway.
    expect(engine.calls, 1);
    expect(SpottedLinks.stored().modelRead, isTrue);
  });

  test('then at most once a day, and only when something changed', () async {
    await headaches(5);
    expect(engine.calls, 1);
    // More entries the same day, even charging: not again today.
    charging = true;
    await log('Headache again');
    await log('And a stiff neck');
    expect(engine.calls, 1);
    expect(await at(() async => SpottedLinks.due()), isNull);

    // The next day: due, but not while on battery and busy.
    now = _at(5, 9);
    charging = false;
    expect(await at(() async => SpottedLinks.due()), ReadDue.daily);
    await at(() async => PatternWork.refresh());
    expect(engine.calls, 1);
    // Plugged in: it reads.
    await at(() async => PatternWork.pluggedIn());
    expect(engine.calls, 2);
    await at(() async => PatternWork.pluggedIn());
    expect(engine.calls, 2);

    // A day with nothing new: no read at all.
    now = _at(6, 9);
    expect(await at(() async => SpottedLinks.due()), isNull);
    await at(() async => PatternWork.pluggedIn());
    expect(engine.calls, 2);
  });

  test('a quiet moment after the app opened reads too', () async {
    await headaches(5);
    now = _at(5, 9);
    await log('Headache again');
    expect(engine.calls, 1);
    PatternWork.afterOpen = Duration.zero;
    await at(() async {
      PatternWork.appOpened();
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });
    expect(engine.calls, 2);
  });

  test('never right after a save: it waits for the quiet', () async {
    PatternWork.quiet = const Duration(milliseconds: 300);
    await headaches(5);
    // Saved just now: the first read waits.
    expect(engine.calls, 0);
    await at(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect(engine.calls, 0);
    // Later, when the clock has moved on.
    now = now.add(const Duration(seconds: 1));
    await at(() => Future<void>.delayed(const Duration(milliseconds: 400)));
    expect(engine.calls, 1);
  });
}
