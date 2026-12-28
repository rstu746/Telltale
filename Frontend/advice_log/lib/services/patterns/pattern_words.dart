import 'package:advice_log/services/patterns/day_table.dart';
import 'package:advice_log/services/patterns/pattern_engine.dart';
import 'package:advice_log/services/patterns/things.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:advice_log/services/translator.dart';
import 'package:intl/intl.dart';

/// Puts a finding into words from fixed templates: counts and dates only.
/// Never "because", "causes", "triggers", "linked to" or "likely".
class PatternWords {
  PatternWords({Translate? translate, required this.complaintName, this.locale})
    : _t = translate ?? defaultTranslate;

  final Translate _t;

  /// The name of a complaint key, as on every other screen.
  final String Function(String key) complaintName;
  final String? locale;

  /// "busy days", "short nights".
  String exposureDays(Feature f) => switch (f.kind) {
    FeatureKind.complaint => _t(
      'finder.days.complaint',
      args: {'name': TextUtils.inSentence(complaintName(f.ref))},
    ),
    FeatureKind.activity => _t(
      'finder.days.activity',
      args: {'name': TextUtils.inSentence(_t('exercise.activity.${f.ref}'))},
    ),
    FeatureKind.activityLong =>
      f.ref.isEmpty
          ? _t('finder.days.activity_long')
          : _t('finder.days.activity_long_of', args: {'what': longName(f)}),
    FeatureKind.stepsHigh => _t('finder.days.steps_high'),
    FeatureKind.sleepShort => _t('finder.days.sleep_short'),
    FeatureKind.moodLow => _t('finder.days.mood_low'),
    FeatureKind.energyLow => _t('finder.days.energy_low'),
    FeatureKind.mention => _t(
      'finder.days.mention',
      args: {'what': _t('patterns.mention_${f.ref}')},
    ),
    FeatureKind.thing when ownDays.contains(f.ref) => _t(
      'finder.days.thing.${f.ref}',
    ),
    FeatureKind.thing => _t(
      'finder.days.mention',
      args: {'what': thingName(f.ref)},
    ),
    FeatureKind.busy => _t('finder.days.busy'),
    FeatureKind.tracker => _t('finder.days.tracker', args: {'name': f.ref}),
    FeatureKind.trackerHigh => _t(
      'finder.days.tracker_high',
      args: {'name': f.ref},
    ),
    FeatureKind.periodWindow => _t('finder.days.period_window'),
  };

  /// "days you mentioned screens and a deadline or exam": two things named
  /// as one kind of day. Both are things the entries mention.
  String exposureDaysOfBoth(Feature a, Feature b) => _t(
    'finder.days.mention',
    args: {
      'what': _t(
        'spotted.both',
        args: {'a': _mentioned(a), 'b': _mentioned(b)},
      ),
    },
  );

  String _mentioned(Feature f) => f.kind == FeatureKind.mention
      ? _t('patterns.mention_${f.ref}')
      : thingName(f.ref);

  /// Who a sentence about [f] is about, addressed to the user: "your
  /// headaches", "your knee pain", "je hoofdpijn", "your low moods".
  /// [plural]: the verb goes with more than one (Dutch "kwamen").
  ({String text, bool plural}) subject(Feature f) {
    switch (f.kind) {
      case FeatureKind.moodLow:
        return (text: _t('spotted.subject.mood_low'), plural: true);
      case FeatureKind.energyLow:
        return (text: _t('spotted.subject.energy_low'), plural: true);
      case FeatureKind.sleepShort:
        return (text: _t('spotted.subject.sleep_short'), plural: true);
      case FeatureKind.complaint when f.ref.split('|').last == 'sleep':
        // "Poor sleep", "Slecht slapen": "your bad nights".
        return (text: _t('spotted.subject.sleep'), plural: true);
      case FeatureKind.complaint when _bareMood.hasMatch(outcome(f)):
        // "Mood" alone is not what came: "your low moods".
        return (text: _t('spotted.subject.mood_low'), plural: true);
      default:
        final name = pluralName(TextUtils.inSentence(outcome(f)));
        return (
          text: _t('spotted.your', args: {'name': name.text}),
          plural: name.plural,
        );
    }
  }

  /// A mood complaint named only "mood".
  static final RegExp _bareMood = RegExp(
    r'^(mood|stemming)$',
    caseSensitive: false,
  );

  /// Complaints that come and go one at a time: "headaches", "migraines".
  static final RegExp _countable = RegExp(
    r'(ache|migraine|cramp|attack|nosebleed|spasm|flare-up|palpitation)$',
    caseSensitive: false,
  );

  /// Names that are plural already: "side effects", "bijwerkingen".
  static final RegExp _plural = RegExp(
    r'([^siu]s|ingen|klachten|krampen|aanvallen)$',
    caseSensitive: false,
  );

  /// A complaint's name as more than one where it comes and goes
  /// ("headache" → "headaches"); "knee pain", "dizziness" and "hoofdpijn"
  /// stay as they are.
  static ({String text, bool plural}) pluralName(String name) {
    if (_countable.hasMatch(name)) return (text: '${name}s', plural: true);
    return (text: name, plural: _plural.hasMatch(name));
  }

  /// Things whose days read better in their own words than as "days you
  /// mentioned …": "days you drank little water", "dagen dat je laat naar
  /// bed ging".
  static const Set<String> ownDays = {
    'little_water',
    'skipped_meal',
    'late_night',
    'early_start',
    'late_meal',
  };

  /// "a headache", "low energy".
  String outcome(Feature f) => switch (f.kind) {
    FeatureKind.complaint => TextUtils.inSentence(complaintName(f.ref)),
    FeatureKind.moodLow => _t('finder.outcome.mood_low'),
    FeatureKind.energyLow => _t('finder.outcome.energy_low'),
    FeatureKind.sleepShort => _t('finder.outcome.sleep_short'),
    FeatureKind.tracker => f.ref,
    FeatureKind.trackerHigh => _t(
      'finder.outcome.tracker_high',
      args: {'name': f.ref},
    ),
    _ => f.ref,
  };

  /// A short name for [f] in a digest or a sentence: "headache", "coffee",
  /// "a short night", "a run".
  String featureName(Feature f) => switch (f.kind) {
    FeatureKind.complaint => TextUtils.inSentence(complaintName(f.ref)),
    FeatureKind.thing => thingName(f.ref),
    FeatureKind.activity => TextUtils.inSentence(
      _t('exercise.activity.${f.ref}'),
    ),
    FeatureKind.tracker || FeatureKind.trackerHigh => f.ref,
    FeatureKind.mention => f.ref,
    FeatureKind.activityLong when f.ref.isNotEmpty => longName(f),
    _ => _t('finder.name.${f.id}'),
  };

  /// "long runs", "long workouts": what a long workout feature is about.
  String longName(Feature f) =>
      _t('finder.long.${f.ref.isEmpty ? 'any' : f.ref}');

  /// "coffee", "late nights", "koffie": the app's own name for a thing it
  /// knows, the model's words for the rest.
  String thingName(String key) => BuiltInThings.categoryOf(key) == null
      ? key.replaceAll('_', ' ')
      : _t('things.$key');

  /// The finding in one sentence, with its counts.
  String sentence(PatternFinding f) {
    final c = f.count;
    final args = {
      'days': exposureDays(c.exposure),
      'outcome': outcome(c.outcome),
      'a': '${c.a}',
      'n1': '${c.exposed}',
      'c': '${c.c}',
      'n0': '${c.others}',
    };
    final when = switch (c.lag) {
      Lag.sameDay => 'same',
      Lag.nextDay => 'next',
      Lag.within2 => 'within2',
    };
    final key = c.isCycle ? 'finder.cycle' : 'finder.${c.direction.name}_$when';
    final s = _t(key, args: args);
    return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
  }

  /// "Counted from your entries. It doesn't show what causes what."
  String get note => _t('finder.note');

  /// "4 Dec, 11 Dec, 17 Dec": the days behind it.
  String days(PatternFinding f) => [
    for (final d
        in f.count.direction == Direction.more
            ? f.count.hitDays
            : f.count.exposureDays)
      DateFormat.MMMd(locale).format(d),
  ].join(', ');

  /// Why nothing is claimed yet.
  String notEnough(PatternReport r) => _t(
    'finder.not_enough',
    args: {'logged': '${r.loggedDays}', 'span': '${r.spanDays}'},
  );

  String get none => _t('finder.none');

  /// "Crash after a busy day: 2 of 2 so far. 2 more needed before it
  /// counts."
  String hunchProgress(PatternFinding f) {
    final c = f.count;
    if (f.level == FindingLevel.pattern) return sentence(f);
    final need = PatternEngine.minExposed - c.exposed;
    final s = _t(
      need > 0 ? 'finder.hunch_progress' : 'finder.hunch_unclear',
      args: {
        'days': exposureDays(c.exposure),
        'outcome': outcome(c.outcome),
        'a': '${c.a}',
        'n1': '${c.exposed}',
        'need': '${need > 0 ? need : 0}',
      },
    );
    return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
  }
}
