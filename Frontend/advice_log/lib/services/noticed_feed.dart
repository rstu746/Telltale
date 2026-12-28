import 'dart:async';

import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/patterns/day_table.dart';
import 'package:advice_log/services/patterns/pattern_reader.dart';
import 'package:advice_log/services/patterns/pattern_work.dart';
import 'package:advice_log/services/patterns/spotted_patterns.dart';
import 'package:advice_log/services/patterns/thing_reader.dart';
import 'package:advice_log/services/translator.dart';
import 'package:advice_log/theme.dart';
import 'package:flutter/foundation.dart';

/// One thing the app noticed across several entries.
class NoticedItem {
  const NoticedItem({
    required this.sentence,
    required this.topic,
    required this.inReport,
    this.detail = '',
    this.contrast = '',
    this.days = const [],
    this.link,
  });

  /// A second sentence, without numbers, where the days back it up: "On
  /// days you mentioned drinking plenty of water, it rarely came." Empty
  /// otherwise.
  final String contrast;

  /// The headline, in words: never a tally ("Headaches often came after
  /// short nights").
  final String sentence;

  /// The counts and days behind it, shown only when the user opens it.
  final String detail;
  final TopicColor topic;

  /// Whether it goes into the doctor report.
  final bool inReport;

  /// The days it is about, oldest first.
  final List<DateTime> days;

  /// The noticed link behind it, so it can be left out of the report.
  final SpottedLink? link;
}

/// What the app noticed, and how far it is from looking at all.
class NoticedSnapshot {
  const NoticedSnapshot({
    required this.items,
    required this.entries,
    this.byModel = false,
    bool? modelOn,
  }) : modelOn = modelOn ?? byModel;

  static const NoticedSnapshot empty = NoticedSnapshot(items: [], entries: 0);

  /// Links are only looked for across several entries, never in one.
  static const int minEntries = PatternReader.minEntries;

  final List<NoticedItem> items;

  /// Journal entries so far.
  final int entries;

  /// Read by the AI on this phone: it got through a read across the
  /// entries. False: the app's own word list (also while the AI is on but
  /// hasn't finished a read yet).
  final bool byModel;

  /// The AI is on this phone (whether or not it has read yet).
  final bool modelOn;

  bool get looking => entries >= minEntries;
  int get toGo => looking ? 0 : minEntries - entries;
}

/// Where Home, Move and "Everything noticed" get their findings. The
/// screens only know this interface, so the source behind it can change
/// (the on-device model reading between the lines, or the app's own
/// rules without it) without touching them.
abstract class NoticedFeed {
  Future<NoticedSnapshot> load();

  /// Fires when what was noticed changed in the background (the model
  /// finished reading); null when it never does.
  Listenable? get changed => null;
}

/// What the AI on this phone (or, without it, the app's own rules) noticed
/// across the journal: [SpottedLinks], put in the screens' terms. Never
/// waits for the model: the stored links show while it reads again.
class SpottedFeed implements NoticedFeed {
  SpottedFeed({Translate? translate, bool Function()? hasModel})
    : _t = translate ?? defaultTranslate,
      _hasModel = hasModel ?? _modelOnPhone;

  final Translate _t;
  final bool Function() _hasModel;

  static bool _modelOnPhone() =>
      getIt.isRegistered<PatternReader>() && getIt<PatternReader>().hasModel;

  @override
  Listenable get changed => SpottedLinks.changed;

  /// The model reads older entries once per app run.
  static bool _backfillStarted = false;

  @override
  Future<NoticedSnapshot> load() async {
    unawaited(_backfill());
    final s = await SpottedLinks.current(translate: _t);
    final on = _hasModel();
    return NoticedSnapshot(
      entries: s.entries,
      // Only "read by the AI" when a read actually got through.
      byModel: on && s.byModel,
      modelOn: on,
      items: [for (final l in s.links) item(s, l)],
    );
  }

  /// Entries written before the AI was added: read once, in the
  /// background, so their things count too.
  static Future<void> _backfill() async {
    if (_backfillStarted ||
        !getIt.isRegistered<ThingReader>() ||
        !getIt.isRegistered<ChatRepository>()) {
      return;
    }
    final reader = getIt<ThingReader>();
    if (!reader.hasModel) return;
    _backfillStarted = true;
    try {
      final chats = getIt<ChatRepository>();
      final read = await reader.backfill(
        await chats.getAllChats(),
        chats.userWords,
      );
      if (read > 0) {
        SpottedPatterns.invalidate();
        PatternWork.refresh();
      }
    } catch (e) {
      debugPrint('Reading older entries failed: $e');
    }
  }

  /// One link: the model's own sentence, its days, and the counts only
  /// where the counting backs it up (for "See the days").
  NoticedItem item(Spotted s, SpottedLink l) {
    final features = s.run?.table.features;
    final thing = features?[l.thingId];
    final complaint = features?[l.complaintId];
    return NoticedItem(
      sentence: l.observation,
      detail: [
        ?SpottedLinks.counted(s, l, _t),
        ?SpottedLinks.source(s, l, _t),
      ].join(' '),
      contrast: SpottedLinks.contrast(s, l, _t) ?? '',
      topic: thing != null && complaint != null
          ? topicOf(thing, complaint)
          : complaint != null
          ? _topic(complaint)
          : TopicColor.calm,
      inReport: ReportPatterns.inReport(l),
      days: l.dates,
      link: l,
    );
  }

  /// The colour of a link: what came first, unless that says little
  /// (a medicine), then the complaint.
  static TopicColor topicOf(Feature exposure, Feature outcome) {
    final first = _topic(exposure);
    return first == TopicColor.calm ? _topic(outcome) : first;
  }

  static final _drink = RegExp(
    r'water|drink|drank|drinken|vocht|thee|tea|coffee|alcohol|fizzy|food|'
    r'meal|chocolate|sweets|cheese|dairy|bread|meat|salty|spicy',
  );
  static final _move = RegExp(
    r'running|walking|cycling|swimming|gym|sport|exercise|fitness',
  );
  static final _sleep = RegExp(r'sleep|fatigue|tired|nap|insomnia');
  static final _mood = RegExp(r'mood|stress|panic|anx|mental|worry|low');

  static TopicColor _topic(Feature f) => switch (f.kind) {
    FeatureKind.complaint =>
      _sleep.hasMatch(f.ref)
          ? TopicColor.sleep
          : _mood.hasMatch(f.ref)
          ? TopicColor.mood
          : f.ref.contains('medic') || f.ref.contains('side-effects')
          ? TopicColor.calm
          : TopicColor.pain,
    FeatureKind.activity ||
    FeatureKind.activityLong ||
    FeatureKind.stepsHigh => TopicColor.move,
    FeatureKind.sleepShort => TopicColor.sleep,
    FeatureKind.moodLow ||
    FeatureKind.energyLow ||
    FeatureKind.busy => TopicColor.mood,
    FeatureKind.periodWindow => TopicColor.calm,
    _ => _byWords(f.ref.toLowerCase()),
  };

  static TopicColor _byWords(String ref) {
    if (_drink.hasMatch(ref)) return TopicColor.drink;
    if (_move.hasMatch(ref)) return TopicColor.move;
    if (_sleep.hasMatch(ref)) return TopicColor.sleep;
    if (_mood.hasMatch(ref)) return TopicColor.mood;
    return TopicColor.calm;
  }
}
