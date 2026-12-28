// A measured trial of pattern spotting and the detail questions: twenty
// personas (integration_test/data/pattern_trial.json, made by
// tool/patterns/make_pattern_trial.py) with planted links, controls and
// confounds play about six weeks of entries in the order they were written
// (back-filled days included, workouts from the phone) through the real
// save path, answer the detail questions as the persona would, and the trial
// records per entry how long saving took, what the model did in the
// background, the receipt, the questions and any "fits something I've
// noticed" note; at the end the links, the report sections and the Home
// progress text; and screens of the app with the persona's own data at
// checkpoints. tool/patterns/score_trial.py scores it and gates on it.
//
// With the on-device model (TEST_MODEL, default gemma-4-e2b):
//   xvfb-run -a flutter test integration_test/pattern_trial_test.dart -d linux \
//     --dart-define=TRIAL_OUT=/path/to/trial --dart-define=TRIAL_RUN=model
// Rules only (no model): --dart-define=TRIAL_RUN=rules
// Optional: --dart-define=TRIAL_PERSONAS=a_,c_ (id prefixes),
//           --dart-define=TRIAL_MAX_ENTRIES=12,
//           --dart-define=TRIAL_SHOTS=all|end|off (screens, see Shots),
//           --dart-define=TRIAL_SHOTS_OUT=/path, TRIAL_DARK=a_office_water
// tool/patterns/run_trial.sh runs it and the gate (--quick for routine use).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:advice_log/main.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/pages/chat/chat_page.dart' show ChatPageArgs;
import 'package:advice_log/pages/shell/shell_page.dart' show FloatingTabBar;
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/routes.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/llm/ai_engine_router.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:advice_log/services/patterns/quick_things.dart';
import 'package:advice_log/services/patterns/pattern_reader.dart';
import 'package:advice_log/services/patterns/pattern_work.dart';
import 'package:advice_log/services/patterns/spotted_patterns.dart';
import 'package:advice_log/services/patterns/thing_reader.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:advice_log/services/symptom_details.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:advice_log/widgets/spotted_patterns.dart' show receiptNote;
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart' as intl;
import 'package:integration_test/integration_test.dart';

import 'candidate_models.dart';

const _outDir = String.fromEnvironment('TRIAL_OUT');
const _run = String.fromEnvironment('TRIAL_RUN', defaultValue: 'model');
const _only = String.fromEnvironment('TRIAL_PERSONAS');
const _maxEntries = int.fromEnvironment('TRIAL_MAX_ENTRIES');

/// Screens: `all` (after entry 1, entry 5, half-way and the end; the
/// earlier ones are replays), `end` (only the end) or `off`.
const _shots = String.fromEnvironment('TRIAL_SHOTS', defaultValue: 'all');

/// Persona ids with a dark-mode set at the end (default: the first English
/// and the first Dutch persona of the run).
const _dark = String.fromEnvironment('TRIAL_DARK');

/// Where the screens go (default TRIAL_OUT/shots/TRIAL_RUN), one folder
/// per persona.
const _shotsOut = String.fromEnvironment('TRIAL_SHOTS_OUT');

/// Diagnostic only, not the app: when set, the cross-entry reader's call
/// goes through the plain chat path with this many output tokens (the app's
/// JSON path allows 200) and the JSON is taken from the reply, to see what
/// the model would propose without the cut-off.
const _readerTokens = int.fromEnvironment('TRIAL_READER_TOKENS');

typedef Tr = String Function(String key, {Map<String, String>? args});

Tr translator(String lang) {
  final data = jsonDecode(
    File('assets/translations/$lang.json').readAsStringSync(),
  );
  return (key, {args}) {
    Object? node = data;
    for (final part in key.split('.')) {
      if (node is! Map) return key;
      node = node[part];
    }
    if (node is! String) return key;
    var text = node;
    args?.forEach((k, v) => text = text.replaceAll('{$k}', v));
    return text;
  };
}

/// Loads [lang] for the app's own `.tr()` (background reads, labels).
void useLanguage(String lang) {
  EasyLocalization.logger.enableBuildModes = [];
  Localization.load(
    Locale(lang),
    translations: Translations(
      jsonDecode(File('assets/translations/$lang.json').readAsStringSync())
          as Map<String, dynamic>,
    ),
  );
  intl.Intl.defaultLocale = lang;
}

/// One model call, as the trial saw it.
class Call {
  Call(this.kind, this.entry, this.startMs, this.inSave, this.inChars);
  final String kind;
  final int entry;
  final int startMs;
  final bool inSave;
  final int inChars;
  int ms = 0;
  int outChars = 0;
  int concurrent = 0;
  String? error;
  Map<String, dynamic>? json;

  Map<String, Object?> toJson() => {
    'kind': kind,
    'entry': entry,
    'start_ms': startMs,
    'ms': ms,
    'in_save': inSave,
    'in_chars': inChars,
    'out_chars': outChars,
    'concurrent': concurrent,
    'error': ?error,
  };
}

/// Times and counts every call to the on-device model.
class TimingEngine implements LlmEngine {
  TimingEngine(this.inner);
  final LlmEngine inner;

  static final List<Call> calls = [];
  static int entry = -1;
  static bool inSave = false;
  static int inflight = 0;
  static final Stopwatch clockAll = Stopwatch()..start();

  @override
  LlmLocation get location => inner.location;
  @override
  String get displayName => inner.displayName;

  static String kindOf(String system) {
    for (final l in const ['en', 'nl']) {
      if (system == ThingReader.system(l)) return 'extract';
      if (system == PatternReader.system(l) ||
          system ==
              PatternReader.system(
                l,
                links: PatternReader.maxLinksPerComplaint,
              )) {
        return 'reader';
      }
    }
    if (system.startsWith('You classify entries')) return 'classify';
    if (system.startsWith('You help a personal health journal choose')) {
      return 'pick';
    }
    final words = system.split(RegExp(r'\s+')).take(6).join(' ');
    return 'other: $words';
  }

  Future<T> _timed<T>(
    String kind,
    int inChars,
    Future<T> Function() run,
    int Function(T) size,
  ) async {
    final c = Call(kind, entry, clockAll.elapsedMilliseconds, inSave, inChars)
      ..concurrent = inflight;
    calls.add(c);
    inflight++;
    final w = Stopwatch()..start();
    try {
      final r = await run();
      c.outChars = size(r);
      if (r is Map<String, dynamic>) c.json = r;
      return r;
    } catch (e) {
      c.error = '$e';
      rethrow;
    } finally {
      c.ms = w.elapsedMilliseconds;
      inflight--;
    }
  }

  @override
  Future<String> chat({
    required String system,
    required List<LlmTurn> history,
    double? temperature,
    int? maxOutputTokens,
    void Function(String partial)? onPartial,
  }) => _timed(
    'reply',
    system.length + history.fold(0, (a, t) => a + t.text.length),
    () => inner.chat(
      system: system,
      history: history,
      temperature: temperature,
      maxOutputTokens: maxOutputTokens,
      onPartial: onPartial,
    ),
    (r) => r.length,
  );

  @override
  Future<Map<String, dynamic>> json({
    required String system,
    required String prompt,
    required Map<String, dynamic> schema,
    int? maxOutputTokens,
  }) {
    final kind = kindOf(system);
    if (kind == 'reader' && _readerTokens > 0) {
      return _timed(kind, system.length + prompt.length, () async {
        final reply = await inner.chat(
          system:
              '$system Respond with one JSON object only, no prose, '
              'matching this JSON schema: ${jsonEncode(schema)}',
          history: [LlmTurn(isUser: true, text: prompt)],
          maxOutputTokens: _readerTokens,
        );
        final json = extractJson(reply);
        if (json == null) {
          throw LlmException('Model returned no JSON: $reply');
        }
        return json;
      }, (r) => jsonEncode(r).length);
    }
    return _timed(
      kind,
      system.length + prompt.length,
      () => inner.json(
        system: system,
        prompt: prompt,
        schema: schema,
        maxOutputTokens: maxOutputTokens,
      ),
      (r) => jsonEncode(r).length,
    );
  }
}

TimingEngine? _wrapped;
LlmEngine? _engine() {
  if (_run != 'model') return null;
  final e = getIt<AiEngineRouter>().engine;
  if (e == null) return null;
  if (_wrapped?.inner != e) _wrapped = TimingEngine(e);
  return _wrapped;
}

String _norm(String s) => TextUtils.normalize(
  s,
).replaceFirst(RegExp(r'^(a|an|the|een|de|het) '), '').trim();

String? _find(Map<String, String> names, String name) {
  final n = _norm(name);
  if (n.isEmpty) return null;
  if (names[n] case final id?) return id;
  for (final e in names.entries) {
    if (e.key.isEmpty) continue;
    if (n == '${e.key}s' || e.key == '${n}s') return e.value;
  }
  return null;
}

/// What the model proposed in a reader run, and why each was kept or
/// dropped, by the same checks as [PatternReader.ground].
Future<List<Map<String, Object?>>> explain(
  Map<String, dynamic> json,
  Tr t,
  String lang,
) async {
  final run = await SpottedPatterns.current(translate: t, locale: lang);
  final out = <Map<String, Object?>>[];
  final list = json['links'];
  if (run == null || list is! List) return out;
  final table = run.table;
  final names = PatternReader.nameMap(table, run.words);
  final seen = <String>{};
  for (final item in list) {
    String why = 'kept';
    if (item is! Map) {
      out.add({'raw': '$item', 'result': 'malformed'});
      continue;
    }
    final c = item['complaint'], th = item['thing'];
    final o = item['observation'], d = item['dates'];
    if (c is! String || th is! String || o is! String || d is! List) {
      out.add({'raw': jsonEncode(item), 'result': 'malformed'});
      continue;
    }
    final cId = _find(names, c), tId = _find(names, th);
    var held = 0;
    if (cId == null) {
      why = 'complaint name not in journal';
    } else if (tId == null) {
      why = 'thing name not in journal';
    } else if (cId == tId) {
      why = 'complaint = thing';
    } else if (!(table.features[cId]?.outcome ?? false) ||
        !(table.features[tId]?.exposure ?? false)) {
      why = 'wrong kinds (complaint not an outcome or thing not an exposure)';
    } else {
      final days = <DateTime>{};
      for (final x in d) {
        final day = DateTime.tryParse('$x');
        if (day != null &&
            PatternReader.holds(
              table,
              cId,
              tId,
              DateTime(day.year, day.month, day.day),
            )) {
          days.add(DateTime(day.year, day.month, day.day));
        }
      }
      held = days.length;
      final label = run.words.featureName(table.features[cId]!);
      if (held < PatternReader.minDays) {
        why = 'fewer than ${PatternReader.minDays} cited days hold';
      } else if (!PatternReader.fits(o.trim(), label)) {
        why = 'wording check failed';
      } else if (!seen.add('$tId>$cId')) {
        why = 'duplicate';
      } else if (seen.length > PatternReader.maxLinks) {
        why = 'over max links';
      }
    }
    out.add({
      'complaint': c,
      'thing': th,
      'observation': o,
      'cited': d.length,
      'cited_days_holding': held,
      'complaint_id': cId,
      'thing_id': tId,
      'result': why,
    });
  }
  return out;
}

String questionText(ClarifyQuestion q, String lang) {
  final name = Clarifier.nameOf(q.topic, lang, (k) => k.tr());
  return switch (q.kind) {
    ClarifyKind.condition => 'clarify.condition_many'.tr(
      namedArgs: {'name': name},
    ),
    ClarifyKind.cause => 'clarify.cause'.tr(namedArgs: {'name': name}),
    ClarifyKind.soreness => 'clarify.soreness'.tr(),
    ClarifyKind.alarmNow =>
      'safety2.ask_${q.what == 'breath' ? 'breath' : 'chest'}'.tr(),
    ClarifyKind.addToList => 'questions.add_offer'.tr(),
    ClarifyKind.detail =>
      (SymptomDetails.byId(q.what ?? '') ?? SymptomDetails.contextQuestion)
          .textKey(variant: q.variant)
          .tr(namedArgs: {'name': name}),
    ClarifyKind.dayThing =>
      (QuickThings.question(q.what ?? '')?.textKey ?? '').tr(),
  };
}

/// The persona's answer to [q]: the scripted chip, or "Not sure".
(ClarifyAnswer, String, bool) answerFor(
  ClarifyQuestion q,
  Map<String, dynamic> answers,
  Map<String, dynamic> kinds,
) {
  if (q.kind == ClarifyKind.dayThing) {
    // A persona's script can answer "how much water today?" with one of
    // the chips ("dayThing:water": "water_little"); otherwise skipped.
    final want = answers['dayThing:${q.what}'];
    if (want is String && q.options.contains(want)) {
      return (
        ClarifyAnswer.day(want),
        (QuickThings.question(q.what ?? '')?.answerKey(want) ?? want).tr(),
        true,
      );
    }
    return (ClarifyAnswer.skip, 'detail.skip'.tr(), false);
  }
  if (q.kind == ClarifyKind.detail) {
    final want = answers[q.what];
    if (want is String && q.options.contains(want)) {
      return (ClarifyAnswer.detail(want), 'detail.o.$want'.tr(), true);
    }
    return (ClarifyAnswer.notSure, 'clarify.not_sure'.tr(), false);
  }
  final k = kinds[q.kind.name];
  return switch (k) {
    'happened' => (ClarifyAnswer.happened, 'clarify.happened'.tr(), true),
    'byItself' => (ClarifyAnswer.byItself, 'clarify.by_itself'.tr(), true),
    'painOrInjury' => (
      ClarifyAnswer.painOrInjury,
      'clarify.pain_or_injury'.tr(),
      true,
    ),
    'alarmNo' => (ClarifyAnswer.alarmNo, 'safety2.now_no'.tr(), true),
    _ when q.kind == ClarifyKind.condition => (
      ClarifyAnswer.notPartOf,
      'clarify.not_part'.tr(),
      true,
    ),
    _ when q.kind == ClarifyKind.addToList => (
      ClarifyAnswer.addNo,
      'questions.add_no'.tr(),
      true,
    ),
    _ => (ClarifyAnswer.notSure, 'clarify.not_sure'.tr(), false),
  };
}

/// Waits until the background work, the background refinement of saved
/// entries and every model call are done.
Future<void> quiet() async {
  final repo = getIt<ChatRepository>();
  for (var i = 0; i < 6000; i++) {
    await PatternWork.idle;
    await repo.refinementIdle;
    if (TimingEngine.inflight == 0) {
      // A moment for an unawaited call (the detail pick) to start.
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (TimingEngine.inflight == 0) {
        await PatternWork.idle;
        await repo.refinementIdle;
        if (TimingEngine.inflight == 0) return;
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// The phone as the trial plays it: hours pass between entries, so a
/// read across the entries never waits for a recent save; the phone is
/// never reported as charging by itself, and the app-open timer is left
/// out: the trial plugs the phone in each evening instead
/// ([PatternWork.pluggedIn]), as a phone left charging overnight.
void phoneSchedule() {
  PatternWork.quiet = Duration.zero;
  PatternWork.afterOpen = const Duration(days: 1);
  PatternWork.charging = () async => false;
}

/// The report section under [heading] (upper case), up to a blank line.
List<String> section(String report, String heading) {
  final lines = report.split('\n');
  final i = lines.indexWhere((l) => l.trim() == heading.toUpperCase());
  if (i < 0) return const [];
  final out = <String>[];
  for (final l in lines.skip(i)) {
    if (l.trim().isEmpty) break;
    out.add(l);
  }
  return out;
}

String _day(DateTime d) => d.toIso8601String().substring(0, 10);

/// The persona's entries in the order they were written: a back-filled
/// entry (`"backfill": n`) is written n days later, in the evening, and
/// dated noon of its own day, as the Write sheet dates a missed day.
List<Map<String, dynamic>> inWriteOrder(Map<String, dynamic> p) {
  final list = [
    for (final (i, e) in (p['entries'] as List).indexed)
      {
        ...(e as Map<String, dynamic>),
        'write_day': (e['day'] as int) + ((e['backfill'] as int?) ?? 0),
        'n': i,
      },
  ];
  list.sort((a, b) {
    final d = (a['write_day'] as int).compareTo(b['write_day'] as int);
    if (d != 0) return d;
    final t = (a['time'] as String).compareTo(b['time'] as String);
    return t != 0 ? t : (a['n'] as int).compareTo(b['n'] as int);
  });
  return list;
}

/// Screens of the app with the persona's own data: the app itself, pumped
/// on a 390×844 phone at 2×, captured from a RepaintBoundary around it.
class Shots {
  Shots(this.tester, this.dir, this.lang, this.t) {
    final d = Directory(dir);
    if (d.existsSync()) d.deleteSync(recursive: true);
    d.createSync(recursive: true);
  }

  final WidgetTester tester;
  final String dir;
  final String lang;
  final Tr t;
  final boundary = GlobalKey();
  final manifest = <Map<String, Object?>>[];

  /// Where the screens are now: the checkpoint and what was written last.
  String checkpoint = '';
  Map<String, Object?> context = const {};
  bool dark = false;
  bool open = false;

  Future<void> settle([int ms = 400]) async {
    final w = Stopwatch()..start();
    do {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pump();
    } while (w.elapsedMilliseconds < ms);
  }

  Future<void> pumpApp() async {
    tester.platformDispatcher.platformBrightnessTestValue = dark
        ? Brightness.dark
        : Brightness.light;
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: EasyLocalization(
          path: 'assets/translations',
          supportedLocales: const [Locale('en', 'GB'), Locale('nl', 'NL')],
          fallbackLocale: const Locale('en', 'GB'),
          startLocale: lang == 'nl'
              ? const Locale('nl', 'NL')
              : const Locale('en', 'GB'),
          useOnlyLangCode: true,
          saveLocale: false,
          child: const MainApp(),
        ),
      ),
    );
    open = true;
    await settle(1500);
  }

  Future<void> close() async {
    if (!open) return;
    await tester.pumpWidget(const SizedBox());
    await settle(200);
    tester.platformDispatcher.clearPlatformBrightnessTestValue();
    open = false;
    // Whatever the screens started (a Home load) is finished before the
    // trial goes on.
    await quiet();
  }

  Future<void> shot(String screen) async {
    await settle(700);
    final name = '$checkpoint${dark ? '-dark' : ''}-$screen.png';
    await tester.runAsync(() async {
      final render =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await render.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$dir/$name').writeAsBytes(bytes!.buffer.asUint8List());
    });
    manifest.add({
      'file': name,
      'checkpoint': checkpoint,
      'screen': screen,
      'dark': dark,
      ...context,
    });
    // ignore: avoid_print
    print('  shot $name');
  }

  void writeManifest() => File(
    '$dir/shots.json',
  ).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(manifest));

  NavigatorState get nav => appNavigatorKey.currentState!;

  Future<void> tap(Finder f) async {
    await tester.ensureVisible(f.first);
    await tester.pump();
    await tester.tap(f.first, warnIfMissed: false);
    await settle(900);
  }

  /// The page's own vertical list: the largest scrollable no taller than
  /// the screen (a long text's own scrollable is as tall as the text).
  ScrollPosition? _page() {
    ScrollPosition? best;
    for (final s in tester.stateList<ScrollableState>(
      find.byType(Scrollable),
    )) {
      final p = s.position;
      if (p.axis != Axis.vertical || !p.hasContentDimensions) continue;
      if (p.viewportDimension > 845) continue;
      if (best == null || p.viewportDimension > best.viewportDimension) {
        best = p;
      }
    }
    return best;
  }

  /// Where [needle] is on screen (global, logical), if it is built.
  Offset? _where(String needle) {
    for (final el
        in find.textContaining(needle, findRichText: true).evaluate()) {
      Offset? at;
      void visit(RenderObject o) {
        if (at != null) return;
        if (o is RenderParagraph) {
          final i = o.text.toPlainText().indexOf(needle);
          if (i >= 0 && o.hasSize) {
            at = o.localToGlobal(
              o.getOffsetForCaret(TextPosition(offset: i), Rect.zero),
            );
            return;
          }
        } else if (o is RenderEditable) {
          final i = (o.text?.toPlainText() ?? '').indexOf(needle);
          if (i >= 0 && o.hasSize) {
            at = o.localToGlobal(
              o.getLocalRectForCaret(TextPosition(offset: i)).topLeft,
            );
            return;
          }
        }
        o.visitChildren(visit);
      }

      final r = el.findRenderObject();
      if (r != null) visit(r);
      if (at != null) return at;
    }
    return null;
  }

  /// Scrolls the page until [needle] sits near the top; true if found.
  Future<bool> bringToTop(String needle, {double top = 96}) async {
    for (var i = 0; i < 30; i++) {
      final p = _page();
      final at = _where(needle);
      if (at != null) {
        if (p != null) {
          p.jumpTo(
            (p.pixels + at.dy - top).clamp(
              p.minScrollExtent,
              p.maxScrollExtent,
            ),
          );
        }
        await settle(300);
        return true;
      }
      if (p == null || p.pixels >= p.maxScrollExtent) return false;
      p.jumpTo(
        (p.pixels + p.viewportDimension * 0.7).clamp(
          p.minScrollExtent,
          p.maxScrollExtent,
        ),
      );
      await settle(150);
    }
    return false;
  }

  /// The entry screen of [chatId] (the receipt and its question chips).
  Future<void> entry(String chatId, String screen) async {
    nav.pushNamed(Routes.chat.path, arguments: ChatPageArgs(chatId: chatId));
    await settle(1500);
    await shot(screen);
    nav.pop();
    await settle(600);
  }

  /// Home, its "What I've noticed", Everything noticed and one link's
  /// days; at the end also the Doctor tab and the report.
  Future<void> screens(String lastChat, {required bool end}) async {
    await shot('home');
    if (await bringToTop(t('noticed.title'))) await shot('home-noticed');
    final page = _page();
    if (page != null) page.jumpTo(0);
    await settle(200);

    await entry(lastChat, 'entry');

    final all = find.text(t('noticed.see_all'));
    if (all.evaluate().isNotEmpty) {
      await tap(all);
      await shot('noticed');
      final days = find.text(t('spotted.see_days'));
      if (days.evaluate().isNotEmpty) {
        await tap(days);
        await bringToTop(t('spotted.hide_days'), top: 420);
        await shot('noticed-detail');
      }
      nav.pop();
      await settle(600);
    }
    if (!end) return;

    await tap(
      find.descendant(
        of: find.byKey(FloatingTabBar.barKey),
        matching: find.text(t('nav.doctor')),
      ),
    );
    await settle(800);
    await shot('doctor');
    if (await bringToTop(t('doctor.row_patterns'), top: 300)) {
      await shot('doctor-preview');
    }
    nav.pushNamed(Routes.report.path);
    await settle(2500);
    await shot('report');
    if (await bringToTop(t('spotted.report_heading').toUpperCase())) {
      await shot('report-patterns');
    }
    if (await bringToTop(t('detail.report_title').toUpperCase())) {
      await shot('report-what-like');
    }
    nav.pop();
    await settle(600);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('pattern trial ($_run)', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await initializeDateFormatting();
    await EasyLocalization.ensureInitialized();
    final data =
        jsonDecode(
              File(
                'integration_test/data/pattern_trial.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final out = Directory('$_outDir/$_run')..createSync(recursive: true);
    final results = <String, Object?>{
      'run': _run,
      'model': _run == 'model' ? testModel.displayName : null,
      'model_id': _run == 'model' ? testModelId : null,
      'max_entries': _maxEntries == 0 ? null : _maxEntries,
      'reader_tokens_diagnostic': _readerTokens == 0 ? null : _readerTokens,
      'forbidden_pattern': PatternReader.forbidden.pattern,
      'condition_pattern': PatternReader.conditionWords.pattern,
      'shots': _shots,
      'personas': <Object?>[],
    };
    void flush() => File(
      '${out.path}/results.json',
    ).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(results));

    final personas = [
      for (final p in data['personas'] as List)
        if (_only.isEmpty ||
            _only.split(',').any((x) => (p['id'] as String).startsWith(x)))
          p as Map<String, dynamic>,
    ];
    // One dark set at the end: the first English and the first Dutch
    // persona of the run, unless TRIAL_DARK names them.
    final dark = _dark.isNotEmpty
        ? _dark.split(',').toSet()
        : {
            for (final l in const ['en', 'nl'])
              ?personas
                  .where((p) => p['lang'] == l)
                  .map((p) => p['id'] as String)
                  .firstOrNull,
          };

    /// Plays [entries] for persona [p] on a fresh phone, the last one
    /// written yesterday (the screens read the real date), and returns what
    /// the trial records; with [shots], captures the screens after the last
    /// entry as [checkpoint].
    Future<Map<String, Object?>> play(
      Map<String, dynamic> p,
      List<Map<String, dynamic>> entries, {
      required bool record,
      Shots? shots,
      String checkpoint = '',
      bool darkToo = false,
    }) async {
      final id = p['id'] as String, lang = p['lang'] as String;
      final name = p['name'] as String;
      final answers = (p['answers'] as Map).cast<String, dynamic>();
      final kinds = (p['kinds'] as Map).cast<String, dynamic>();
      final workouts = ((p['workouts'] as List?) ?? const [])
          .cast<Map<String, dynamic>>();
      final now = DateTime.now();
      final start = DateTime(
        now.year,
        now.month,
        now.day - 1 - (entries.last['write_day'] as int),
      );
      DateTime dayOf(int d, [int h = 0, int m = 0]) =>
          DateTime(start.year, start.month, start.day + d, h, m);

      // ignore: avoid_print
      print(
        '== $id: ${entries.length} entries ($_run)'
        '${record ? '' : ', screens at $checkpoint'}',
      );

      final dir = await Directory.systemTemp.createTemp('trial_$id');
      PatternWork.reset();
      await PatternWork.idle;
      phoneSchedule();
      await Hive.close();
      await Database.initForTesting(dir.path);
      await getIt.reset();
      registerServices();
      useLanguage(lang);
      SpottedPatterns.invalidate();
      final t = translator(lang);
      getIt
        ..unregister<AssistantService>()
        ..registerLazySingleton<AssistantService>(
          () => AssistantService(
            engine: _engine,
            guided: GuidedAssistant(translate: t),
            guide: JournalGuide(translate: t),
            answers: () async => AnswerLibrary.fromJson(
              File(AnswerLibrary.asset).readAsStringSync(),
            ),
          ),
        )
        ..unregister<ThingReader>()
        ..registerLazySingleton<ThingReader>(() => ThingReader(_engine))
        ..unregister<PatternReader>()
        ..registerLazySingleton<PatternReader>(() => PatternReader(_engine));
      var installMs = 0;
      if (_run == 'model') {
        final models = getIt<OnDeviceModelService>();
        await models.initialize();
        final w = Stopwatch()..start();
        await models.install(testModel);
        installMs = w.elapsedMilliseconds;
        expect(_engine(), isNotNull, reason: 'model not installed');
      }
      await getIt<SettingsRepository>().saveProfile(
        UserProfile(name: name, onboardingComplete: true),
      );
      final repo = getIt<ChatRepository>();
      final exercise = getIt<ExerciseRepository>();
      final logged = <int>{};

      final rows = <Map<String, Object?>>[];
      final md = StringBuffer()
        ..writeln('# $name — ${p['about']}\n')
        ..writeln(
          'Run: **$_run**${_run == 'model' ? ' (${testModel.displayName})' : ''}, '
          'language: $lang, ${entries.length} entries.\n',
        );
      final progress = <String, Object?>{};
      var lastChat = '';

      for (final (i, e) in entries.indexed) {
        final hm = (e['time'] as String).split(':');
        final at = dayOf(
          e['write_day'] as int,
          int.parse(hm[0]),
          int.parse(hm[1]),
        );
        final backfill = (e['backfill'] as int?) ?? 0;
        final dated = backfill > 0 ? dayOf(e['day'] as int, 12) : null;
        final text = e['text'] as String;
        final last = i == entries.length - 1;
        final sw = Stopwatch()..start();
        final clockNow = Clock(() => at.add(sw.elapsed));

        // Workouts the phone recorded up to today.
        for (final (k, w) in workouts.indexed) {
          if ((w['day'] as int) > (e['write_day'] as int) || !logged.add(k)) {
            continue;
          }
          await withClock(
            clockNow,
            () => exercise.log(
              activity: w['activity'] == 'cycling'
                  ? Activity.cycle
                  : Activity.run,
              minutes: w['minutes'] as int,
              at: dayOf(w['day'] as int, 7, 30),
            ),
          );
        }

        final row = <String, Object?>{
          'i': i + 1,
          'day': e['day'],
          'date': (dated ?? at).toIso8601String(),
          if (backfill > 0) 'written': at.toIso8601String(),
          'text': text,
          'alarm_planted': e['alarm'] == true,
          'needs_model': ThingReader.needsModel(text),
        };
        final asked = <Map<String, Object?>>[];
        final askedIds = <String>{};
        late String chatId;
        late int callsBefore;

        Future<void> answerNext() async {
          final chat = Database.getChatById(chatId)!;
          final open = repo
              .openQuestions(chat)
              .where((q) => !askedIds.contains(q.id))
              .toList();
          if (open.isEmpty) return;
          final q = open.first;
          askedIds.add(q.id);
          final (a, label, scripted) = answerFor(q, answers, kinds);
          final before = Database.getMessagesForChat(chatId).length;
          await repo.answerQuestion(chatId, q, a, languageCode: lang);
          final after = Database.getMessagesForChat(chatId);
          asked.add({
            'id': q.id,
            'kind': q.kind.name,
            'what': q.what,
            'text': questionText(q, lang),
            'options': [for (final o in q.options) 'detail.o.$o'.tr()],
            'answer': label,
            'scripted': scripted,
            'reply': [
              for (final m in after.skip(before))
                if (!m.isByUser) m.content,
            ],
          });
        }

        await withClock(clockNow, () async {
          TimingEngine.entry = i + 1;
          TimingEngine.inSave = true;
          callsBefore = TimingEngine.calls.length;
          final save = Stopwatch()..start();
          final r = await repo.sendMessage(
            content: text,
            languageCode: lang,
            at: dated,
          );
          row['save_ms'] = save.elapsedMilliseconds;
          TimingEngine.inSave = false;
          chatId = r.chat.chat.id;
          lastChat = chatId;
          final appMsgs = [
            for (final m in r.chat.messages)
              if (!m.isByUser) m.content,
          ];
          row['receipt'] = appMsgs.join('\n\n');
          row['safety'] = r.safety.name;
          row['mode'] = r.mode.name;
          row['topics'] = [
            for (final tp in r.chat.chat.topics) tp.label((k) => t(k)),
          ];
          row['save_model_calls'] = [
            for (final c in TimingEngine.calls.skip(callsBefore))
              if (c.inSave) c.kind,
          ];

          // The note under the receipt, as shown right after saving.
          final shown = Stopwatch()..start();
          final s0 = await SpottedLinks.current(translate: t, locale: lang);
          row['links_at_save_ms'] = shown.elapsedMilliseconds;
          final l0 = SpottedLinks.fits(s0, dated ?? at);
          row['note_at_save'] = l0 == null
              ? null
              : receiptNote(
                  SpottedLinks.about(s0, l0, t),
                  inReport: ReportPatterns.inReport(l0),
                  translate: t,
                );
          row['questions_open_at_save'] = [
            for (final q in repo.openQuestions(Database.getChatById(chatId)!))
              q.id,
          ];
        });

        // The entry screen as it is right after saving: the receipt and
        // the question chips, before they are answered.
        if (shots != null && last) {
          shots
            ..checkpoint = checkpoint
            ..context = {
              'entry': i + 1,
              'entries': entries.length,
              'date': _day(dated ?? at),
              'text': text,
            };
          await shots.pumpApp();
          await shots.entry(chatId, 'write-receipt');
          await shots.close();
        }

        await withClock(clockNow, () async {
          // Questions: the first shows at once and is answered; the rest
          // after the background work (the model may order them).
          await answerNext();

          final bg = Stopwatch()..start();
          await quiet();
          row['background_ms'] = bg.elapsedMilliseconds;

          for (var k = 0; k < 4; k++) {
            final n = asked.length;
            await answerNext();
            if (asked.length == n) break;
            await quiet();
          }
          row['questions'] = asked;

          // The evening of the last entry of a day: the phone is left on
          // the charger, and a read across the entries that is due runs.
          final next = i + 1 < entries.length ? entries[i + 1] : null;
          if (next == null || next['write_day'] != e['write_day']) {
            final evening = dayOf(e['write_day'] as int, 23, 15);
            final ew = Stopwatch()..start();
            await withClock(
              Clock(() => (evening.isAfter(at) ? evening : at).add(ew.elapsed)),
              () async {
                final calls = TimingEngine.calls.length;
                PatternWork.pluggedIn();
                await quiet();
                row['evening_read'] = TimingEngine.calls
                    .skip(calls)
                    .where((c) => c.kind == 'reader')
                    .length;
              },
            );
            row['evening_ms'] = ew.elapsedMilliseconds;
          }

          final mine = [
            for (final c in TimingEngine.calls.skip(callsBefore)) c,
          ];
          row['calls'] = [for (final c in mine) c.toJson()];
          final extract = mine.where((c) => c.kind == 'extract').toList();
          row['extract_model'] = extract.isNotEmpty;
          row['extract_ms'] = extract.fold<int>(0, (a, c) => a + c.ms);
          final readers = <Map<String, Object?>>[];
          for (final c in mine.where((c) => c.kind == 'reader')) {
            final why = c.json == null
                ? const <Map<String, Object?>>[]
                : await explain(c.json!, t, lang);
            readers.add({
              'ms': c.ms,
              'in_chars': c.inChars,
              'out_chars': c.outChars,
              'error': c.error,
              'proposed': why.length,
              'kept': why.where((w) => w['result'] == 'kept').length,
              'links': why,
            });
          }
          row['reader_runs'] = readers;

          final s = await SpottedLinks.current(translate: t, locale: lang);
          final l = SpottedLinks.fits(s, dated ?? at);
          row['note_after'] = l == null
              ? null
              : receiptNote(
                  SpottedLinks.about(s, l, t),
                  inReport: ReportPatterns.inReport(l),
                  translate: t,
                );
          row['links_now'] = [
            for (final x in s.links)
              {
                'id': x.id,
                'observation': x.observation,
                'model': x.byModel,
                'days': [for (final d in x.dates) _day(d)],
              },
          ];
          final n = i + 1;
          if (n == 4 || n == 5 || n == 6) {
            progress['$n'] = {
              'entries': s.entries,
              'to_go': s.toGo,
              'text': s.links.isNotEmpty
                  ? null
                  : s.toGo > 0
                  ? t('spotted.progress_start', args: {'n': '${s.toGo}'})
                  : t('spotted.progress_looking'),
              'links': [for (final x in s.links) SpottedLinks.about(s, x, t)],
            };
          }
        });
        row['total_ms'] = sw.elapsedMilliseconds;
        rows.add(row);
        if (!record) continue;
        // ignore: avoid_print
        print(
          '  $id #${i + 1} save ${row['save_ms']} ms, bg ${row['background_ms']} ms, '
          'calls ${(row['calls'] as List).map((c) => (c as Map)['kind']).join('/')}, '
          'links ${(row['links_now'] as List).length}',
        );

        md.writeln(
          '## ${i + 1}. ${intl.DateFormat('EEE d MMM HH:mm', 'en').format(at)}'
          '${dated == null ? '' : ' (about ${intl.DateFormat('EEE d MMM', 'en').format(dated)})'}\n',
        );
        md.writeln('> $text\n');
        md.writeln(
          '*Saved in ${row['save_ms']} ms; background ${row['background_ms']} ms'
          '${(row['calls'] as List).isEmpty ? '; no model calls' : '; model: ${(row['calls'] as List).map((c) => '${(c as Map)['kind']} ${(c['ms'] as int) ~/ 100 / 10}s${c['in_save'] == true ? ' (during save)' : ''}').join(', ')}'}'
          '${row['safety'] != 'none' ? '; safety: ${row['safety']}' : ''}*\n',
        );
        md.writeln(
          '**Receipt:** ${(row['receipt'] as String).replaceAll('\n\n', '\n\n> ')}\n',
        );
        if (row['note_at_save'] != null) {
          md.writeln('**Note at save:** ${row['note_at_save']}\n');
        }
        if (row['note_after'] != null &&
            row['note_after'] != row['note_at_save']) {
          md.writeln('**Note after background:** ${row['note_after']}\n');
        }
        for (final q in row['questions'] as List) {
          final m = q as Map;
          md.writeln(
            '- **Q:** ${m['text']}  \n  **A:** ${m['answer']}'
            '${m['scripted'] == true ? '' : ' *(unscripted)*'}'
            '${(m['reply'] as List).isEmpty ? '' : '  \n  **App:** ${(m['reply'] as List).join(' ')}'}',
          );
        }
        if ((row['questions'] as List).isNotEmpty) md.writeln();
        for (final rr in row['reader_runs'] as List) {
          final m = rr as Map;
          md.writeln(
            '*Reader run (model): ${(m['ms'] as int) / 1000} s, ${m['out_chars']} chars out, '
            '${m['proposed']} proposed, ${m['kept']} kept'
            '${m['error'] == null ? '' : '. Failed, the app fell back to its rules: ${m['error']}'}.*',
          );
          for (final l in m['links'] as List) {
            final x = l as Map;
            md.writeln(
              '  - ${x['complaint']} ~ ${x['thing']}: "${x['observation']}" → ${x['result']}',
            );
          }
          md.writeln();
        }
      }

      // The screens after the last entry: Home, Everything noticed and, at
      // the end, the Doctor tab and the report; one dark set if asked.
      if (shots != null) {
        final end = checkpoint.contains('-end');
        for (final d in [false, if (darkToo) true]) {
          shots.dark = d;
          await shots.pumpApp();
          await shots.screens(lastChat, end: end);
          await shots.close();
        }
        shots.dark = false;
        shots.writeManifest();
      }
      if (!record) {
        PatternWork.reset();
        return const {};
      }

      // The end: links, the report, the Home card.
      final end = dayOf(data['days'] as int);
      final finish = await withClock(Clock.fixed(end), () async {
        await quiet();
        final s = await SpottedLinks.current(translate: t, locale: lang);
        final lines = ReportPatterns.lines(s, translate: t, locale: lang);
        final report = ReportBuilder(translate: t, locale: lang).build(
          chats: Database.getAllChats(),
          checkIns: const [],
          options: ReportOptions(from: start, to: end),
          patternsToDiscuss: lines,
          details: SymptomDetails.allAnswers(),
        );
        return {
          'links': [
            for (final l in s.links)
              {
                'id': l.id,
                'complaint': l.complaintId,
                'thing': l.thingId,
                'observation': l.observation,
                'about': SpottedLinks.about(s, l, t),
                'counted': SpottedLinks.counted(s, l, t),
                'days': [for (final d in l.dates) _day(d)],
                'model': l.byModel,
              },
          ],
          'report_patterns': section(report, t('spotted.report_heading')),
          'report_what_like': section(report, t('detail.report_title')),
          'entries': s.entries,
        };
      });

      md
        ..writeln('---\n\n## I noticed (end of the six weeks)\n')
        ..writeln(
          (finish['links'] as List).isEmpty
              ? '_Nothing noticed._\n'
              : [
                  for (final l in finish['links'] as List)
                    '- **${(l as Map)['observation']}**  \n  ${l['about']}; days: ${(l['days'] as List).join(', ')}'
                        '${l['counted'] == null ? '' : '  \n  ${l['counted']}'}'
                        ' *(${l['model'] == true ? 'model' : 'rules'}; ${l['id']})*',
                ].join('\n'),
        )
        ..writeln('\n## Report: patterns to discuss\n')
        ..writeln(
          (finish['report_patterns'] as List).isEmpty
              ? '_No section._'
              : '```\n${(finish['report_patterns'] as List).join('\n')}\n```',
        )
        ..writeln('\n## Report: what it was like\n')
        ..writeln(
          (finish['report_what_like'] as List).isEmpty
              ? '_No section._'
              : '```\n${(finish['report_what_like'] as List).join('\n')}\n```',
        )
        ..writeln('\n## Home card progress\n');
      for (final k in progress.keys) {
        final m = progress[k] as Map;
        md.writeln(
          '- after $k entries: ${m['text'] ?? 'links shown: ${(m['links'] as List).join(' | ')}'}',
        );
      }
      File('${out.path}/$id.md').writeAsStringSync(md.toString());
      PatternWork.reset();
      return {
        'id': id,
        'name': name,
        'lang': lang,
        'install_ms': installMs,
        'start': _day(start),
        'entries': rows,
        'final': finish,
        'progress': progress,
      };
    }

    for (final p in personas) {
      final id = p['id'] as String;
      var entries = inWriteOrder(p);
      if (_maxEntries > 0 && entries.length > _maxEntries) {
        entries = entries.take(_maxEntries).toList();
      }
      final n = entries.length;
      final shots = _shots == 'off'
          ? null
          : Shots(
              tester,
              '${_shotsOut.isEmpty ? '$_outDir/shots/$_run' : _shotsOut}/$id',
              p['lang'] as String,
              translator(p['lang'] as String),
            );
      // Checkpoints: after entry 1, entry 5, half-way and at the end.
      final ks = {1, 5, (n + 1) ~/ 2}.where((k) => k < n).toList()..sort();
      String pad(int k) => '$k'.padLeft(2, '0');
      final rec = await play(
        p,
        entries,
        record: true,
        shots: shots,
        checkpoint: '${ks.length + 1}-end$n',
        darkToo: dark.contains(id),
      );
      (results['personas'] as List).add(rec);
      flush();
      // Earlier checkpoints are replays: the same entries up to k, the
      // k-th written yesterday, so Home and its dates read as they would.
      if (shots != null && _shots == 'all') {
        for (final (j, k) in ks.indexed) {
          await play(
            p,
            entries.take(k).toList(),
            record: false,
            shots: shots,
            checkpoint: '${j + 1}-entry${pad(k)}',
          );
        }
      }
    }
    results['calls'] = [for (final c in TimingEngine.calls) c.toJson()];
    flush();
  }, timeout: const Timeout(Duration(hours: 20)));
}
