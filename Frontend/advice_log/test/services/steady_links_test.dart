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
import 'package:advice_log/services/noticed_feed.dart';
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

/// A model whose next answer the test sets: a reply, or a failure (the
/// cut-off JSON the trial saw 103 times).
class _Engine implements LlmEngine {
  Map<String, dynamic> reply = const {'links': []};
  bool fails = false;
  int calls = 0;
  String prompt = '';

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
    this.prompt = prompt;
    if (fails) {
      throw const LlmException(
        'On-device JSON generation failed: IncompleteStructuredOutputException',
      );
    }
    return reply;
  }
}

final DateTime _start = DateTime(2026, 11, 2);

DateTime _day(int d) => _start.add(Duration(days: d, hours: 20));

String _iso(int d) => '2026-11-${'${_start.day + d}'.padLeft(2, '0')}';

void main() {
  late Directory dir;
  late _Engine engine;
  late ChatRepository repo;
  final t = _en();

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('steady_links');
    await Database.initForTesting(dir.path);
    engine = _Engine();
    repo = ChatRepository(
      AssistantService(
        engine: () => null,
        guided: GuidedAssistant(translate: t),
        guide: JournalGuide(translate: t),
      ),
      SettingsRepository(),
    );
    getIt.registerSingleton<ChatRepository>(repo);
    getIt.registerSingleton<CheckInRepository>(CheckInRepository());
    getIt.registerSingleton<PatternReader>(PatternReader(() => engine));
    SpottedLinks.detailsOf = null;
    SpottedPatterns.invalidate();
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

  /// Writes [text] on day [d], as of that evening.
  Future<void> log(int d, String text) => withClock(
    Clock.fixed(_day(d)),
    () => repo.sendMessage(content: text, languageCode: 'en', at: _day(d)),
  );

  /// Reads across the entries as of day [d] (as the background does).
  Future<List<SpottedLink>> readOn(int d) =>
      withClock(Clock.fixed(_day(d).add(const Duration(hours: 1))), () async {
        SpottedPatterns.invalidate();
        await SpottedLinks.read(translate: t);
        return SpottedLinks.stored().links;
      });

  Future<Spotted> shownOn(int d) => withClock(
    Clock.fixed(_day(d).add(const Duration(hours: 2))),
    () => SpottedLinks.current(translate: t),
  );

  /// Headaches on the days with very little water: days 0, 2 and 5.
  Future<void> week() async {
    for (final (d, text) in [
      (0, 'Headache all afternoon, only one glass of water'),
      (1, 'Fine day, nice walk'),
      (2, 'Headache again, barely drank anything'),
      (3, 'Quiet day'),
      (4, 'Fine, cooked dinner'),
      (5, 'Headache, very little water again'),
      (6, 'Good day'),
    ]) {
      await log(d, text);
    }
  }

  Map<String, dynamic> water(List<int> days) => {
    'links': [
      {
        'complaint': 'headache',
        'thing': t('things.little_water'),
        'observation':
            'Your headaches mostly came on days you drank very little water.',
        'dates': [for (final d in days) _iso(d)],
      },
    ],
  };

  test('a failed read keeps what the model read before', () async {
    await week();
    engine.reply = water([0, 2, 5]);
    final first = await readOn(6);
    expect(first.map((l) => l.thingId), ['th:little_water']);
    expect(first.single.byModel, isTrue);

    // The next read is cut off: the link stays, the rules don't take over.
    await log(7, 'Fine day');
    engine.fails = true;
    final second = await readOn(7);
    expect(engine.calls, 2);
    expect(second.map((l) => l.id), [first.single.id]);
    expect(second.single.byModel, isTrue);
    final shown = await shownOn(7);
    expect(shown.links.map((l) => l.id), [first.single.id]);
    expect(shown.byModel, isTrue);
  });

  test('a read that leaves a link out keeps it while its days hold', () async {
    await week();
    engine.reply = water([0, 2, 5]);
    await readOn(6);
    await log(7, 'Quiet day');
    engine.reply = const {'links': []};
    final again = await readOn(7);
    expect(again.map((l) => l.thingId), ['th:little_water']);
    expect(again.single.dates, [_day(0), _day(2), _day(5)].map(_dayStart));
  });

  test('a new link joins the ones still holding', () async {
    await week();
    await log(7, 'Headache, worked late at my laptop');
    await log(8, 'Headache, worked late again');
    engine.reply = water([0, 2, 5]);
    await readOn(8);
    await log(9, 'Headache, worked late once more');
    await log(10, 'Fine');
    engine.reply = {
      'links': [
        {
          'complaint': 'headache',
          'thing': t('things.long_workday'),
          'observation': 'Your headaches came on days you worked late.',
          'dates': [_iso(7), _iso(8), _iso(9)],
        },
      ],
    };
    final links = await readOn(10);
    expect(
      links.map((l) => l.thingId),
      containsAll(['th:long_workday', 'th:little_water']),
    );
  });

  test('before any read got through, the rules show, and say so', () async {
    await week();
    engine.fails = true;
    final links = await readOn(6);
    expect(engine.calls, 1);
    expect(links.map((l) => l.thingId), contains('th:little_water'));
    expect(links.every((l) => !l.byModel), isTrue);
    expect(SpottedLinks.stored().modelRead, isFalse);

    final shown = await shownOn(6);
    expect(shown.byModel, isFalse);
    final snapshot = await withClock(
      Clock.fixed(_day(6).add(const Duration(hours: 2))),
      () => SpottedFeed(translate: t, hasModel: () => true).load(),
    );
    // The AI is on, but it never finished a read: not "read by the AI".
    expect(snapshot.modelOn, isTrue);
    expect(snapshot.byModel, isFalse);

    // Once a read gets through, it is the model's from then on.
    await log(7, 'Fine');
    engine.fails = false;
    engine.reply = water([0, 2, 5]);
    final read = await readOn(7);
    expect(read.single.byModel, isTrue);
    expect(SpottedLinks.stored().modelRead, isTrue);
  });

  test('while the first read is running, the rules show at once', () async {
    await week();
    final shown = await shownOn(6);
    expect(shown.links.map((l) => l.thingId), contains('th:little_water'));
    expect(shown.byModel, isFalse);
  });
}

DateTime _dayStart(DateTime d) => DateTime(d.year, d.month, d.day);
