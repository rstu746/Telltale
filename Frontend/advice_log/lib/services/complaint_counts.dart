import 'package:advice_log/services/packs/period.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/classification.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_names.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/local_classifier.dart';
import 'package:advice_log/services/question_router.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:advice_log/services/text_utils.dart';

/// How often a complaint came up.
class ComplaintCount {
  const ComplaintCount(this.key, this.domain, this.label, this.count);

  /// What makes two topics the same complaint ("body:knee", "dizziness").
  final String key;
  final HealthDomain domain;

  /// The label used most for it.
  final String label;
  final int count;

  @override
  String toString() => '$label ($count)';
}

/// When a complaint came up in a period: the first and last day, the
/// number of days and of entries. The appointment list, Insights ("On more
/// than one day") and All symptoms ("on 4 of the 7 days") all use
/// [ComplaintCounts.spans], so the dates and counts agree.
class ComplaintSpan {
  const ComplaintSpan(
    this.key,
    this.first,
    this.last,
    this.days,
    this.entries, {
    this.longestRun = 0,
  });

  final String key;

  /// The first and last day with an entry about it.
  final DateTime first;
  final DateTime last;

  /// Days with an entry about it, and those entries.
  final int days;
  final int entries;

  /// The most days in a row with an entry about it ([Days.longestRun]).
  final int longestRun;
}

/// The one way Insights, "What may help" and the doctor report count
/// complaints, so they agree:
///
/// - each complaint counts once per entry, like "Logs by category"; how
///   long it lasted and how often it came back is [ComplaintTimeline]'s;
/// - pain and injuries count per body part ("Knee pain" and "Neck pain" are
///   two complaints), the rest per kind ("Dizziness" is not "Headache",
///   "Suicidal thoughts" is not "Stress");
/// - food, coffee, exercise and a medicine taken are context, not
///   complaints; a side effect is a complaint.
class ComplaintCounts {
  static final RegExp _numb = RegExp(
    r'numb|tingl|pins and needles|gevoelloos|doof|tintel',
    caseSensitive: false,
  );
  static final RegExp _blood = RegExp(r'blood|bloed', caseSensitive: false);

  static final RegExp _dizzy = RegExp(
    r'dizz|duizel|light.?head|licht in het hoofd|vertigo|draaierig|woozy',
    caseSensitive: false,
  );
  static final RegExp _lowMood = RegExp(
    r'low mood|somber|depress|neerslachtig|feeling down|\bdown\b|mood|'
    r'stemming|humeur',
    caseSensitive: false,
  );

  /// A panic attack is its own complaint, not "Stress": the journal said
  /// "Panic" while All symptoms filed it under stress.
  static final RegExp _panic = RegExp(r'panic|paniek', caseSensitive: false);
  static final RegExp _swollen = RegExp(
    r'swelling|dikke (enkels|voeten|benen)',
    caseSensitive: false,
  );

  static final RegExp _palpitations = RegExp(
    r'palpitation|racing|pounding|fluttering|hartklop|bonzend|fladder',
    caseSensitive: false,
  );

  static final RegExp _fatigue = RegExp(
    r'fatigue|vermoeid|tired|moe\b|uitgeput|exhaust|energy|energie',
    caseSensitive: false,
  );
  static final RegExp _sideEffect = RegExp(
    r'side effect|bijwerking',
    caseSensitive: false,
  );

  static const Set<String> _appQuestionTags = {
    'App question',
    'Vraag over de app',
  };
  static const Set<String> _otherPersonTags = {
    'About a child',
    'Over een kind',
  };

  /// A question about the app itself ("is this private??", "Kan ik dat
  /// ergens in de app zien?"): not a journal entry, so it is not counted
  /// as a note on any screen and never goes on the appointment list.
  static bool isAppQuestion(Chat c) =>
      c.isClassified &&
      c.domain == HealthDomain.general &&
      _appQuestionTags.contains(c.tag?.trim());

  /// An entry about someone else (a child's fever): not the user's own
  /// complaint, so it stays off their appointment list.
  static bool isAboutSomeoneElse(Chat c) =>
      c.isClassified && _otherPersonTags.contains(c.tag?.trim());

  /// Whether [c] counts as a note in the journal's counts ("7 notes"):
  /// everything but a question that names no complaint of its own (about
  /// the app, about the user's data, or a medical question;
  /// QuestionRouter.isPureQuestion).
  static bool isJournalEntry(Chat c) =>
      !isAppQuestion(c) && !QuestionRouter.isPureQuestion(c);

  /// Whether [t] is a complaint rather than context.
  static bool isComplaint(Topic t) => switch (t.domain) {
    HealthDomain.general ||
    HealthDomain.nutrition ||
    HealthDomain.wellbeing ||
    HealthDomain.fitness => false,
    HealthDomain.medication => _sideEffect.hasMatch(t.tag),
    _ => true,
  };

  static final RegExp _bloodPressure = RegExp(
    r'blood pressure|bloeddruk',
    caseSensitive: false,
  );

  /// What can come with a high (or low) blood pressure, in the sentence
  /// that names it: "bloeddruk hoog en duizelig", "BP up, pounding head".
  static final RegExp _pressureSymptom = RegExp(
    r'dizz|duizel|draaierig|light.?head|licht in (het|mijn) hoofd|headache|'
    r'hoofdpijn|pounding|thumping|bonz|bonk|palpitat|hartklop|nosebleed|'
    r'bloedneus|blurred|wazig|chest|borst|short of breath|kortademig|'
    r'benauwd|faint|flauw|nause|misselijk|ringing|oorsuizen|suizen|'
    r'tinnitus|onwel|unwell|flushed|rood hoofd|druk op (mijn|het) hoofd',
    caseSensitive: false,
  );

  static final RegExp _namesPressure = RegExp(
    r'blood pressure|bloeddruk|\bbp\b',
    caseSensitive: false,
  );

  /// Whether topic [t] counts as a complaint in an entry where the user
  /// wrote [text]. A blood pressure topic counts only on an entry with a
  /// blood pressure reading or a symptom with it; an entry that only talks
  /// about it ("should I check it more often?", "licht verhoogde
  /// bloeddruk, geen bloeddrukpillen") is context. Without the text, it
  /// counts as before.
  static bool countsIn(Topic t, String? text) {
    if (!isComplaint(t)) return false;
    if (t.domain != HealthDomain.heart ||
        !_bloodPressure.hasMatch(t.tag) ||
        text == null ||
        text.trim().isEmpty) {
      return true;
    }
    if (Readings.find(text).any((r) => r.kind == ReadingKind.bloodPressure)) {
      return true;
    }
    return text
        .split(RegExp(r'[.!?\n\u2029]'))
        .any((s) => _namesPressure.hasMatch(s) && _pressureSymptom.hasMatch(s));
  }

  /// What makes two topics the same complaint.
  /// The key of period cramps: their own complaint, never a stomach one.
  static const String periodCrampsKey = 'period-cramps';

  static String keyOf(Topic t) {
    if (Classification.crisisTags.contains(t.tag)) return 'crisis';
    switch (t.domain) {
      case HealthDomain.pain || HealthDomain.injury:
        if (Period.isCrampsTag(t.tag)) return periodCrampsKey;
        final parts = LocalClassifier.bodyPartsIn(t.tag).toList()..sort();
        return parts.isEmpty
            ? 'body:${t.domain.id}'
            : 'body:${parts.join('+')}';
      // Tingling feet are not a headache: numbness and pins and needles
      // are a complaint of their own.
      case HealthDomain.headache:
        if (_dizzy.hasMatch(t.tag)) return 'dizziness';
        return _numb.hasMatch(t.tag) ? 'numbness' : 'headache';
      // Blood when wiping is never counted as a stomach upset.
      case HealthDomain.digestive:
        return _blood.hasMatch(t.tag) ? 'blood-stool' : 'digestive';
      case HealthDomain.mental:
        if (_panic.hasMatch(t.tag)) return 'panic';
        return _lowMood.hasMatch(t.tag) ? 'mood' : 'stress';
      // A racing heart is not chest pain: two complaints.
      case HealthDomain.heart:
        // Swollen ankles are not pain in the ankle, nor a heart complaint.
        if (_swollen.hasMatch(t.tag)) return 'swelling';
        return _palpitations.hasMatch(t.tag) ? 'palpitations' : 'heart';
      case HealthDomain.sleep:
        return _fatigue.hasMatch(t.tag) ? 'fatigue' : 'sleep';
      case HealthDomain.medication:
        return _sideEffect.hasMatch(t.tag) ? 'side-effects' : 'medicine';
      default:
        return t.domain.id;
    }
  }

  static final _hayFever = RegExp(r'hay ?fever|hooikoorts|pollen');

  /// The journal situation a complaint is about, for "What may help".
  static String? situationOf(Topic t) => switch (keyOf(t)) {
    'dizziness' => 'dizziness',
    'headache' => 'headache',
    'stress' || 'mood' || 'panic' => 'stress',
    'fatigue' => 'fatigue',
    'sleep' => 'sleep',
    'respiratory' when _hayFever.hasMatch(t.tag.toLowerCase()) => 'hay_fever',
    'respiratory' => 'cold',
    'digestive' => 'stomach',
    final k when k.startsWith('body:') =>
      t.domain == HealthDomain.injury ? 'injury' : 'pain',
    _ => null,
  };

  /// The complaints in one entry, keyed the way [of] counts them: under a
  /// long-term condition ("condition:POTS|dizziness"), apart when urgent
  /// help was advised ("alarm|headache"), else [keyOf]. A key can repeat
  /// (two names for one complaint); [of] counts it once per entry.
  static List<({String key, Topic topic, String name})> entryKeys(
    Chat c, {
    required String Function(Topic) label,
    String? text,
    bool alarmed = false,
  }) {
    if (!c.isClassified) return const [];
    final alarmAt = alarmed ? alarmTopic(c, text) : null;
    return [
      for (final (i, t) in c.topics.indexed)
        if (countsIn(t, text) || (i == 0 && t.domain == HealthDomain.fitness))
          _entryKey(c, i, t, label, alarmAt == i),
    ];
  }

  /// Domains urgent help is never about on their own: a crisis entry that
  /// also mentions poor sleep is not "Poor sleep (urgent-help message shown)".
  static const Set<HealthDomain> _neverAlarm = {
    HealthDomain.sleep,
    HealthDomain.mental,
  };

  static final RegExp _chest = RegExp(r'\b(chest|borst)', caseSensitive: false);

  /// Which of [c]'s topics urgent help was advised for, read from what
  /// the user wrote ([text], messages split by
  /// [ComplaintTimeline.messageBreak]): a crisis is about the mental-health
  /// complaint, chest pain about the heart (or breathing), a sudden severe
  /// headache about the headache, anything else about the complaint its
  /// words name. Null when no topic is what the alarm was about: the mark
  /// never lands on an unrelated complaint like poor sleep or nausea. The
  /// timeline, Insights and the report all use this, so they agree.
  static int? alarmTopic(Chat c, String? text) {
    final topics = c.topics;
    int? first(bool Function(Topic) test) {
      for (final (i, t) in topics.indexed) {
        if (isComplaint(t) && test(t)) return i;
      }
      return null;
    }

    bool crisis(Topic t) => keyOf(t) == 'crisis';
    final safety = SafetyService();
    for (final message in (text ?? '').split(ComplaintTimeline.messageBreak)) {
      final level = safety.assess(message);
      if (level == SafetyLevel.crisis) {
        return first(crisis) ?? first((t) => t.domain == HealthDomain.mental);
      }
      if (level == SafetyLevel.emergency) {
        final words = TextUtils.normalize(message);
        bool named(Topic t) =>
            !_neverAlarm.contains(t.domain) && _names(words, t);
        // Chest pain is about the heart or breathing, not the churning
        // stomach in the same sentence; a thunderclap about the headache.
        return switch (safety.emergencyKind([message])) {
          'headache' => first((t) => t.domain == HealthDomain.headache),
          'chest' =>
            first((t) => t.domain == HealthDomain.heart) ??
                first((t) => t.domain == HealthDomain.respiratory) ??
                first((t) => _chest.hasMatch(t.tag)),
          _ => first(named),
        };
      }
    }
    // The words are not at hand (or a child who needs a doctor today):
    // the main complaint, but never sleep or mood on their own.
    return first(crisis) ?? first((t) => !_neverAlarm.contains(t.domain));
  }

  /// Whether [text] is about complaint [t]: for pain and injuries, its
  /// body part ("the Achilles", "mn enkel"); else its label or one of its
  /// category's words. A sentence about the ankle is not about the
  /// Achilles; the appointment list and per-complaint severity use this.
  static bool isAbout(String text, Topic t) {
    final key = keyOf(t);
    if (key.startsWith('body:')) {
      final parts = key.substring('body:'.length).split('+');
      final named = LocalClassifier.bodyPartsIn(text);
      if (parts.any(named.contains)) return true;
      // Only "body:pain" (no part known) falls back to the words.
      if (parts.any((p) => p != t.domain.id)) return false;
    }
    if (key == 'side-effects' && _fromTablets.hasMatch(text)) return true;
    // "dizzy", "duizelig" for "Dizziness" / "Duizeligheid"; a headache is
    // the head itself, not the dizziness its domain also holds.
    if (key == 'dizziness' && _dizzy.hasMatch(text)) return true;
    if (key == 'numbness' && _numb.hasMatch(text)) return true;
    if (key == 'blood-stool' && _blood.hasMatch(text)) return true;
    if (key == 'headache') return _head.hasMatch(text);
    return _names(TextUtils.normalize(text), t);
  }

  static final RegExp _head = RegExp(
    r'head|hoofd|migr|koppijn',
    caseSensitive: false,
  );

  static final RegExp _fromTablets = RegExp(
    r'tablet|pill|pil\b|pillen|medic|bijwerk|side.?effect|\bdos(e|is)\b',
    caseSensitive: false,
  );

  /// Whether [words] (normalized) name topic [t]: its label or one of its
  /// domain's words.
  static bool _names(String words, Topic t) {
    bool has(String w) =>
        w.length > 2 &&
        RegExp('\\b${RegExp.escape(TextUtils.normalize(w))}').hasMatch(words);
    return t.tag
            .split(RegExp(r'\s+'))
            .any(
              (w) =>
                  w.length > 3 &&
                  !_vague.contains(TextUtils.normalize(w)) &&
                  has(w),
            ) ||
        t.domain.keywords.any(has);
  }

  /// Words of a label that say nothing about which complaint it is: "Slecht
  /// geslapen" is not named by "de knie is slechter".
  static const Set<String> _vague = {
    'poor',
    'slecht',
    'slechte',
    'good',
    'goed',
    'goede',
    'erge',
    'veel',
    'last',
    'problems',
    'problemen',
    'general',
    'algemene',
    'notitie',
    'note',
    'other',
    'andere',
  };

  static ({String key, Topic topic, String name}) _entryKey(
    Chat c,
    int i,
    Topic t,
    String Function(Topic) label,
    bool alarmed,
  ) {
    // Part of a long-term condition: counted under it ("POTS · Back").
    final condition = c.conditionLinks[keyOf(t)];
    // The headache the app sent to urgent care is not one of the usual
    // headaches: counted apart, so "Hoofdpijn (2×)" doesn't hide it.
    // [alarmed] is true only for the complaint the alarm was about.
    final urgent = condition == null && alarmed;
    final k = condition != null
        ? 'condition:$condition|${keyOf(t)}'
        : urgent
        ? 'alarm|${keyOf(t)}'
        : keyOf(t);
    final name = condition == null
        ? label(t)
        : '$condition · ${neutralName(t, label(t))}';
    return (key: k, topic: t, name: name);
  }

  /// Every complaint with how many episodes it came up in, most frequent
  /// first. [label] names a topic (for an empty tag, the category).
  static List<ComplaintCount> of(
    Iterable<Chat> entries, {
    required String Function(Topic) label,
    String Function(Chat)? textOf,
    bool Function(Chat)? alarmed,
    String Function(String key)? translate,
  }) {
    // Entries per complaint (each entry once): the same unit as "Logs by
    // category", so the numbers on one screen agree. How long it lasted
    // and how often it came back is the timeline's job.
    final counts = <String, int>{};
    final labels = <String, Map<String, int>>{};
    final domains = <String, HealthDomain>{};
    final last = <String, DateTime>{};
    for (final c in entries) {
      if (!c.isClassified) continue;
      final seen = <String>{};
      for (final (:key, :topic, :name) in entryKeys(
        c,
        label: label,
        text: textOf?.call(c),
        alarmed: alarmed?.call(c) ?? false,
      )) {
        final k = key;
        final l = labels[k] ??= {};
        l[name] = (l[name] ?? 0) + 1;
        if (!seen.add(k)) continue;
        counts[k] = (counts[k] ?? 0) + 1;
        domains.putIfAbsent(k, () => topic.domain);
        if (last[k] == null || c.createdAt.isAfter(last[k]!)) {
          last[k] = c.createdAt;
        }
      }
    }
    // The name used most for the complaint: "Poor sleep / Sleep problems"
    // or "Hoofdpijn / Headache" read as two complaints.
    String best(String key) {
      final l = labels[key]!;
      final sorted = l.keys.toList()
        ..sort((a, b) {
          final byCount = l[b]!.compareTo(l[a]!);
          return byCount != 0 ? byCount : a.compareTo(b);
        });
      final most = sorted.first;
      if (key.startsWith('alarm|')) {
        final suffix =
            translate?.call('complaints.alarm_suffix') ??
            'urgent-help message shown';
        final fixed = translate == null
            ? null
            : ComplaintNames.forKey(
                key.substring('alarm|'.length),
                most,
                translate,
              );
        return '${fixed ?? most} ($suffix)';
      }
      if (translate == null) return most;
      // One name per complaint on every screen, in the app's language:
      // not "Poor sleep" here and "Sleep problems" there, and the same
      // name as the entry's chip in the journal (ComplaintNames).
      if (key.startsWith('condition:')) {
        final condition = key.substring('condition:'.length, key.indexOf('|'));
        final base = key.split('|').last;
        final fixed = nameFor(base, most, translate);
        if (fixed != null) return '$condition · $fixed';
        final usual = ComplaintNames.learned(base);
        if (usual == null) return most;
        return '$condition · ${neutralName(Topic(domains[key]!, usual), usual)}';
      }
      return ComplaintNames.forKey(key, most, translate);
    }

    final keys = counts.keys.toList()
      ..sort((a, b) {
        final byCount = counts[b]!.compareTo(counts[a]!);
        return byCount != 0 ? byCount : last[b]!.compareTo(last[a]!);
      });
    return [
      for (final k in keys) ComplaintCount(k, domains[k]!, best(k), counts[k]!),
    ];
  }

  /// [ComplaintSpan] per complaint key in [entries], counted like [of]
  /// (each complaint once per entry).
  static Map<String, ComplaintSpan> spans(
    Iterable<Chat> entries, {
    required String Function(Topic) label,
    String Function(Chat)? textOf,
    bool Function(Chat)? alarmed,
  }) {
    final days = <String, Set<DateTime>>{};
    final count = <String, int>{};
    for (final c in entries) {
      if (!c.isClassified) continue;
      final day = DateTime(
        c.createdAt.year,
        c.createdAt.month,
        c.createdAt.day,
      );
      for (final k in {
        for (final e in entryKeys(
          c,
          label: label,
          text: textOf?.call(c),
          alarmed: alarmed?.call(c) ?? false,
        ))
          e.key,
      }) {
        (days[k] ??= {}).add(day);
        count[k] = (count[k] ?? 0) + 1;
      }
    }
    return {
      for (final e in days.entries)
        e.key: ComplaintSpan(
          e.key,
          e.value.reduce((a, b) => a.isBefore(b) ? a : b),
          e.value.reduce((a, b) => a.isAfter(b) ? a : b),
          e.value.length,
          count[e.key]!,
          longestRun: Days.longestRun(e.value).days,
        ),
    };
  }

  static final RegExp _migraine = RegExp(r'migr', caseSensitive: false);

  /// The one name for a complaint that has no body part ([keyOf]), or null
  /// to keep the name it was logged with ("Knee pain"). A migraine stays a
  /// migraine.
  static String? nameFor(
    String key,
    String logged,
    String Function(String key) translate,
  ) => switch (key) {
    'headache' when _migraine.hasMatch(logged) => 'Migraine',
    'sleep' ||
    'fatigue' ||
    'headache' ||
    'dizziness' ||
    'side-effects' => translate('complaints.names.$key'),
    // Mood and worry keep the user's own word: "Piekeren" or "Somber" next
    // to a dark remark is not "Stress".
    _ => null,
  };

  /// A complaint named without "pain" or "injury", for when it is part of
  /// a condition ("Back pain" -> "Back", "Rugpijn" -> "Rug").
  static String neutralName(Topic t, String label) {
    if (t.domain != HealthDomain.pain && t.domain != HealthDomain.injury) {
      return label;
    }
    final stripped = label
        .replaceFirst(
          RegExp(r'\s*\b(pain|injury)$|(pijn|blessure)$', caseSensitive: false),
          '',
        )
        .trim();
    return stripped.isEmpty ? label : stripped;
  }

  /// Entries per long-term condition the user linked complaints to.
  static List<MapEntry<String, int>> perCondition(Iterable<Chat> entries) {
    final counts = <String, int>{};
    for (final c in entries) {
      for (final condition in c.conditionLinks.values.toSet()) {
        counts[condition] = (counts[condition] ?? 0) + 1;
      }
    }
    return counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  }

  /// Entries per category ("Logs by category"): each entry once for each
  /// category it has a complaint in; food and coffee are not counted, and
  /// complaints that are part of a long-term condition count under it.
  ///
  /// With [textOf] (what the user wrote in an entry), a blood pressure
  /// topic counts only where [countsIn] says so.
  static List<MapEntry<HealthDomain, int>> perDomain(
    Iterable<Chat> entries, {
    String Function(Chat)? textOf,
  }) {
    final counts = <HealthDomain, int>{};
    for (final c in entries) {
      if (!c.isClassified) continue;
      final text = textOf?.call(c);
      for (final d in {
        for (final (i, t) in c.topics.indexed)
          // Training and good days count as entries too.
          if ((countsIn(t, text) ||
                  (i == 0 && t.domain == HealthDomain.fitness) ||
                  t.domain == HealthDomain.wellbeing) &&
              !c.conditionLinks.containsKey(keyOf(t)))
            t.domain,
      }) {
        counts[d] = (counts[d] ?? 0) + 1;
      }
    }
    return counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  }

  /// Entries per journal situation, for "What may help": the same unit as
  /// "Logs by category".
  static Map<String, int> perSituation(Iterable<Chat> entries) {
    final counts = <String, int>{};
    for (final c in entries) {
      if (!c.isClassified) continue;
      for (final s in {
        for (final t in c.topics)
          if (isComplaint(t)) ?situationOf(t),
      }) {
        counts[s] = (counts[s] ?? 0) + 1;
      }
    }
    return counts;
  }
}
