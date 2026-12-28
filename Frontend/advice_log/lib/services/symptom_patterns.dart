import 'package:advice_log/services/days.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_names.dart';
import 'package:advice_log/services/levels.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:advice_log/services/translator.dart';

/// One pattern in what the user logged, in words: what came up together,
/// what followed what, what was mentioned around a complaint. Never what
/// it means: no causes, no conditions, no diagnosis.
class SymptomPattern {
  const SymptomPattern(this.text, this.times, this.of, {this.keys = const {}});

  final String text;

  /// The complaints it is about (their keys), to show it with each of them.
  final Set<String> keys;

  /// How often it held, out of how many.
  final int times;
  final int of;
}

/// Looks for patterns between the complaints the user logged and what they
/// wrote around them. A pattern needs at least [minTimes] occurrences and
/// to hold most of the time, so one coincidence never shows.
class SymptomPatterns {
  SymptomPatterns({Translate? translate}) : _t = translate ?? defaultTranslate;

  final Translate _t;

  static const int minTimes = 3;
  static const double minShare = 0.6;

  /// Things people mention around their complaints, as they write them.
  static final Map<String, RegExp> mentions = {
    'heat': RegExp(
      r'\b(hot|heat|heatwave|warm weather|so warm|boiling|hitte|warm weer|'
      r'benauwd weer|tropisch|zo warm|bloedheet)\b',
    ),
    'standing': RegExp(
      r'\b(standing|stood|stand up|standing up|on my feet|staan|gestaan|'
      r'opstaan|opstond|lang staan)\b',
    ),
    'period': RegExp(
      r'\b(period|menstrua\w*|time of the month|ongesteld\w*|menstruatie|'
      r'menstrueer\w*)\b',
    ),
    'alcohol': RegExp(
      // Not "koffie gedronken" or "drunk plenty of water".
      r'\b(alcohol|wine|beers?|pints?|drinks last night|got drunk|was drunk|'
      r'hungover|hangover|wijn|bier|biertjes|kater|borrel\w*|'
      r'(te ?veel|flink|stevig) gedronken)\b',
    ),
    'coffee': RegExp(r'\b(coffee|coffees|caffeine|espresso|koffie|cafeine)\b'),
    'stress': RegExp(
      r'\b(stress\w*|deadline\w*|exam\w*|busy at work|pressure|gestrest|'
      r'spanning|druk op het werk|tentamen\w*|toets\w*)\b',
    ),
    'exercise': RegExp(
      r'\b(run|ran|running|gym|training|trained|workout|match|hardlopen|'
      r'gelopen|getraind|sporten|gesport|wedstrijd)\b',
    ),
    'food': RegExp(
      r'\b(ate|eaten|meal|takeaway|spicy|pizza|curry|gluten|dairy|lactose|'
      r'gegeten|maaltijd|pittig|zuivel)\b',
    ),
    'screens': RegExp(
      r'\b(screen\w*|laptop|computer|phone all day|beeldscherm\w*|scherm\w*)\b',
    ),
  };

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// The patterns in [entries] ([words]: what the user wrote in each),
  /// with daily [checkIns] when there are any; strongest first.
  List<SymptomPattern> find(
    Iterable<Chat> entries, {
    Map<String, String> words = const {},
    List<CheckIn> checkIns = const [],
    List<({String key, String name})> Function(Chat)? complaintsOf,
  }) {
    // Each complaint as the user sees it: under their condition when they
    // linked it ("POTS · Dizziness"). [complaintsOf] gives the complaints
    // of an entry the way a caller counts them (All symptoms' chips), so
    // "together in 4 of 4" and "Stress · 5" come from the same counts.
    final names = <String, Map<String, int>>{};
    final entriesOf = <String, List<Chat>>{};
    void note(Chat c, String key, String name) {
      final list = entriesOf[key] ??= [];
      if (!list.contains(c)) list.add(c);
      final n = names[key] ??= {};
      n[name] = (n[name] ?? 0) + 1;
    }

    for (final c in entries) {
      if (!c.isClassified) continue;
      if (complaintsOf != null) {
        for (final k in complaintsOf(c)) {
          note(c, k.key, k.name);
        }
        continue;
      }
      for (final t in c.topics) {
        if (!ComplaintCounts.isComplaint(t)) continue;
        note(c, _keyOf(c, t), _nameOf(c, t));
      }
    }
    String name(String key) {
      final n = names[key]!;
      return (n.keys.toList()..sort((a, b) => n[b]!.compareTo(n[a]!))).first;
    }

    final common = [
      for (final e in entriesOf.entries)
        if (e.value.length >= minTimes) e.key,
    ];
    final found = <SymptomPattern>[];

    // Logged together in the same entry.
    for (var i = 0; i < common.length; i++) {
      for (var j = i + 1; j < common.length; j++) {
        final a = entriesOf[common[i]]!, b = entriesOf[common[j]]!;
        final both = a.where(b.contains).length;
        final fewer = a.length < b.length ? a.length : b.length;
        if (both >= minTimes && both / fewer >= minShare) {
          found.add(
            SymptomPattern(
              _t(
                'patterns.together',
                args: {
                  'a': name(common[i]),
                  'b': TextUtils.inSentence(name(common[j])),
                  'times': '$both',
                  'of': '$fewer',
                },
              ),
              both,
              fewer,
              keys: {common[i], common[j]},
            ),
          );
        }
      }
    }

    // One the day after the other.
    for (final a in common) {
      final daysA = {for (final c in entriesOf[a]!) _day(c.createdAt)};
      for (final b in common) {
        if (a == b) continue;
        final daysB = {for (final c in entriesOf[b]!) _day(c.createdAt)};
        final next = daysA.where((d) => daysB.contains(Days.add(d, 1))).length;
        // Not when they mostly come on the same day anyway.
        final same = daysA.where(daysB.contains).length;
        if (next >= minTimes &&
            next / daysA.length >= minShare &&
            next > same) {
          found.add(
            SymptomPattern(
              _t(
                'patterns.day_after',
                args: {
                  'a': TextUtils.inSentence(name(a)),
                  'b': name(b),
                  'times': '$next',
                  'of': '${daysA.length}',
                },
              ),
              next,
              daysA.length,
              keys: {a, b},
            ),
          );
        }
      }
    }

    // What the user mentioned around a complaint.
    for (final key in common) {
      final list = entriesOf[key]!;
      for (final t in mentions.entries) {
        final n = list
            .where(
              (c) => t.value.hasMatch(TextUtils.normalize(words[c.id] ?? '')),
            )
            .length;
        if (n >= minTimes && n / list.length >= 0.5) {
          found.add(
            SymptomPattern(
              _t(
                'patterns.mentioned',
                args: {
                  'what': _t('patterns.mention_${t.key}'),
                  'name': TextUtils.inSentence(name(key)),
                  'times': '$n',
                  'of': '${list.length}',
                },
              ),
              n,
              list.length,
              keys: {key},
            ),
          );
        }
      }
    }

    // Mood check-ins on the days of a complaint.
    if (checkIns.length >= 5) {
      final moodOn = {
        for (final c in checkIns)
          if (c.mood case final m?) _day(c.timestamp): m,
      };
      for (final key in common) {
        final days = {
          for (final c in entriesOf[key]!)
            if (moodOn.containsKey(_day(c.createdAt))) _day(c.createdAt),
        };
        final low = days.where((d) => moodOn[d]! <= Levels.lowAtMost).length;
        if (low >= minTimes && low / days.length >= minShare) {
          found.add(
            SymptomPattern(
              _t(
                'patterns.low_mood',
                args: {
                  'name': TextUtils.inSentence(name(key)),
                  'times': '$low',
                  'of': '${days.length}',
                },
              ),
              low,
              days.length,
              keys: {key},
            ),
          );
        }
      }
    }

    found.sort((a, b) {
      final share = (b.times / b.of).compareTo(a.times / a.of);
      return share != 0 ? share : b.times.compareTo(a.times);
    });
    return found.take(6).toList();
  }

  String _keyOf(Chat c, Topic t) {
    final condition = c.conditionLinks[ComplaintCounts.keyOf(t)];
    return condition == null
        ? ComplaintCounts.keyOf(t)
        : 'condition:$condition|${ComplaintCounts.keyOf(t)}';
  }

  String _nameOf(Chat c, Topic t) {
    final label = ComplaintNames.of(t, (k) => _t(k));
    final condition = c.conditionLinks[ComplaintCounts.keyOf(t)];
    return condition == null
        ? label
        : '$condition · ${ComplaintCounts.neutralName(t, label)}';
  }
}
