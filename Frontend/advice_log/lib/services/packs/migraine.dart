import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_severity.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/packs/period.dart';
import 'package:advice_log/services/symptom_patterns.dart';

/// One migraine attack: consecutive migraine days ("day 2" is the same
/// attack, not a new one).
class Attack {
  const Attack(this.start, this.end, this.worst);

  final DateTime start;
  final DateTime end;

  /// The highest 0–10 score logged during the attack, if any.
  final int? worst;

  int get days => Days.between(start, end) + 1;
}

/// Where the migraine pack reads its words: the acute medicines, the
/// signs that belong to an attack and the ones a doctor wants dated.
abstract final class MigraineWords {
  static final RegExp migraine = RegExp(
    r'\bmigraine?s?\b|\bmigräne\b|\bmigrai?ne-?aanval\w*',
    caseSensitive: false,
  );

  static final RegExp _not = RegExp(
    r"\b(no|not|without|never|geen|niet|zonder|nooit)\s+(\w+\s+){0,2}$",
    caseSensitive: false,
  );

  /// "Day 2", "still", "nog steeds": the same attack goes on.
  static final RegExp continues = RegExp(
    r'\b(day|dag)\s*(2|3|4|two|three|twee|drie)\b|\bstill\b|\bnog steeds\b|'
    r'\bnog altijd\b|\bsecond day\b|\btweede dag\b',
    caseSensitive: false,
  );

  /// As-needed headache medicines by name. They are recognised, never
  /// sorted into kinds: the report names what the user wrote.
  static final RegExp medicine = RegExp(
    r'\w*triptan\b|\bimigran\b|\bmaxalt\b|\bzomig\b|\brelpax\b|'
    r'\balmogran\b|\bnaramig\b|\bsuma\b|\briza\b|\bzolmi\b|'
    r'\bergotamin\w*|\bcafergot\b|\bdihydroergotamin\w*|'
    r'\bco-?codamol\b|\bexcedrin\b|\bsaridon\b|\bfinimal\b|\bchefarine\b|'
    r'\bapc\b|\bcode[iï]ne?\b|\btramadol\b|\boxycodon\w*|\bmorphine?\b|'
    r'\bmorfine\b|\bparacetamol\b|\bacetaminophen\b|\bibuprofen\b|'
    r'\bnurofen\b|\badvil\b|\bbrufen\b|\bnaproxen\b|\baleve\b|\baspirine?\b|'
    r'\bascal\b|\bdiclofenac\b|\bvoltaren\b|\bpanadol\b',
    caseSensitive: false,
  );

  static String _name(Match m) {
    final w = m.group(0)!.toLowerCase();
    return w[0].toUpperCase() + w.substring(1);
  }

  /// The headache medicine a medicine on the list is ("Sumatriptan 50 mg"
  /// is "Sumatriptan"), or null for another one (a preventive, say).
  static String? nameOf(String name) {
    final m = medicine.firstMatch(name);
    return m == null ? null : _name(m);
  }

  /// The headache medicines [text] says were taken.
  static Set<String> inText(String text) => {
    for (final m in medicine.allMatches(text))
      if (!_denied(text, m.start)) _name(m),
  };

  static bool _denied(String text, int at) {
    final clause = text.substring(0, at).split(RegExp(r'[.!?,;\n]')).last;
    return _not.hasMatch(clause);
  }

  static bool mentions(RegExp re, String text) {
    for (final m in re.allMatches(text)) {
      if (!_denied(text, m.start)) return true;
    }
    return false;
  }

  /// What is part of the attack itself.
  static final Map<String, RegExp> features = {
    'nausea': RegExp(
      r'\bnause\w*|\bmisselijk\w*|\bqueasy\b',
      caseSensitive: false,
    ),
    'vomiting': RegExp(
      r'\bvomit\w*|\bthrew up\b|\bthrow(ing)? up\b|\bpuk\w*|'
      r'\bovergegeven\b|\bovergeven\b|\bbraken\b|\bgebraakt\b|\bkots\w*',
      caseSensitive: false,
    ),
    'light': RegExp(
      r'\blight[- ]sensitiv\w*|\bsensitive to light\b|\bphotophob\w*|'
      r'\blichtgevoelig\w*|\bbright light\b|\bcurtains? (closed|shut|dicht)\b|'
      r'\bgordijnen dicht\b',
      caseSensitive: false,
    ),
    'sound': RegExp(
      r'\bsound[- ]sensitiv\w*|\bsensitive to (sound|noise)\b|'
      r'\bphonophob\w*|\bgeluidsgevoelig\w*',
      caseSensitive: false,
    ),
  };

  /// Signs a doctor wants dated: aura and new neurological symptoms.
  static final Map<String, RegExp> neuro = {
    'aura': RegExp(
      r'\baura\b|\bzig-?zag\w*|\bflicker\w*|\bflashing lights?\b|'
      r'\bblind spot\b|\bsterretjes\b|\bflikker\w*|\blichtflits\w*|'
      r'\bvlekken voor (mijn|m\x27n|mn) ogen\b',
      caseSensitive: false,
    ),
    'numbness': RegExp(
      r'\bnumb\w*|\btingl\w*|\bpins and needles\b|\bdoof gevoel\b|'
      r'\btintel\w*',
      caseSensitive: false,
    ),
    'speech': RegExp(
      r'\btrouble (speaking|talking)\b|\bslurr\w*|\bcould(n.t| not) speak\b|'
      r'\bwords came out wrong\b|\bmoeite met praten\b|\bkon niet praten\b|'
      r'\bwoorden kwamen verkeerd\b',
      caseSensitive: false,
    ),
    'weakness': RegExp(
      r'\bweak(ness)? (in|on) (my|one|the) (arm|leg|side)\w*|'
      r'\bkrachtverlies\b|\barm (voelde )?slap\b',
      caseSensitive: false,
    ),
  };
}

/// Headache, migraine, acute-medicine and period days in a span: the one
/// count the Today line and the headache report share.
class HeadacheStats {
  HeadacheStats._({
    required this.from,
    required this.to,
    required this.headacheDays,
    required this.migraineDays,
    required this.periodDays,
    required this.acuteDays,
    required this.attacks,
    required this.features,
    required this.neuro,
    required this.mentioned,
    required this.daysWithEntries,
  });

  /// The first and last day of the span (start of day).
  final DateTime from;
  final DateTime to;

  /// Days with any headache (migraine days included).
  final Set<DateTime> headacheDays;
  final Set<DateTime> migraineDays;
  final Set<DateTime> periodDays;

  /// The days each headache medicine was taken, by its name.
  final Map<String, Set<DateTime>> acuteDays;
  final List<Attack> attacks;

  /// Attack days with nausea, vomiting, light or sound sensitivity.
  final Map<String, int> features;

  /// Dated aura and neurological signs: (day, kind).
  final List<(DateTime, String)> neuro;

  /// Headache days on which the user mentioned something (heat, coffee),
  /// per thing mentioned. Counted, never called a cause.
  final Map<String, int> mentioned;
  final int daysWithEntries;

  int get spanDays => Days.between(from, to) + 1;

  Set<DateTime> get anyAcuteDays => {for (final s in acuteDays.values) ...s};

  bool get isEmpty => headacheDays.isEmpty && anyAcuteDays.isEmpty;

  static bool _isHeadache(Chat c) =>
      c.topics.any((t) => ComplaintCounts.keyOf(t) == 'headache');

  /// The rating the user gave the headache in [c] (typed or tapped): the
  /// report says "worst 7/10". An entry that only names a migraine in its
  /// words has the rating of its main complaint.
  static int? _givenRating(Chat c, String text) {
    final rated = ComplaintSeverity.listOf(
      c,
      text,
      label: (t) => t.tag,
      givenOnly: true,
    );
    final own = rated.where(
      (r) => ComplaintCounts.keyOf(r.topic) == 'headache',
    );
    return (own.isEmpty && !_isHeadache(c) ? rated : own).firstOrNull?.value;
  }

  static bool _taggedMigraine(Chat c) => c.topics.any(
    (t) =>
        ComplaintCounts.keyOf(t) == 'headache' &&
        RegExp(r'migr', caseSensitive: false).hasMatch(t.tag),
  );

  static HeadacheStats of({
    required List<Chat> entries,
    required String Function(Chat) textOf,
    required DateTime from,
    required DateTime to,
    List<Dose> doses = const [],
    List<Medicine> medicines = const [],
  }) {
    final first = Days.start(from), last = Days.start(to);
    bool inSpan(DateTime d) => !d.isBefore(first) && !d.isAfter(last);

    final byDay = <DateTime, List<(Chat, String)>>{};
    for (final c in entries) {
      final d = Days.start(c.createdAt);
      // One day either side: an attack can start before the span.
      if (d.isBefore(Days.add(first, -3)) || d.isAfter(last)) continue;
      byDay.putIfAbsent(d, () => []).add((c, textOf(c)));
    }

    final headache = <DateTime>{};
    final migraine = <DateTime>{};
    final goesOn = <DateTime>{};
    for (final e in byDay.entries) {
      for (final (c, text) in e.value) {
        final head = _isHeadache(c);
        final named = MigraineWords.mentions(MigraineWords.migraine, text);
        if (head || named) headache.add(e.key);
        if (_taggedMigraine(c) || named) migraine.add(e.key);
        if ((head || named) && MigraineWords.continues.hasMatch(text)) {
          goesOn.add(e.key);
        }
      }
    }
    // "Still" on the day after a migraine day: the same attack.
    final ordered = headache.toList()..sort();
    for (final d in ordered) {
      if (goesOn.contains(d) &&
          (migraine.contains(Days.add(d, -1)) ||
              migraine.contains(Days.add(d, -2)))) {
        migraine.add(d);
      }
    }

    // Attacks: consecutive migraine days; one day apart only when the
    // later day says it goes on.
    final attacks = <Attack>[];
    final mdays = migraine.toList()..sort();
    DateTime? start, end;
    void close() {
      final a = start, b = end;
      if (a == null || b == null) return;
      int? worst;
      for (var d = a; !d.isAfter(b); d = Days.add(d, 1)) {
        for (final (c, text) in byDay[d] ?? const <(Chat, String)>[]) {
          if (!_isHeadache(c) &&
              !MigraineWords.mentions(MigraineWords.migraine, text)) {
            continue;
          }
          final s = _givenRating(c, text);
          if (s != null && (worst == null || s > worst)) worst = s;
        }
      }
      if (inSpan(b)) attacks.add(Attack(a, b, worst));
    }

    for (final d in mdays) {
      final e = end;
      final gap = e == null ? 99 : Days.between(e, d);
      if (gap == 1 || (gap == 2 && goesOn.contains(d))) {
        end = d;
      } else {
        close();
        start = d;
        end = d;
      }
    }
    close();

    // Acute medicine: marked doses and what the entries say was taken.
    final acute = <String, Set<DateTime>>{};
    final names = {for (final m in medicines) m.id: m.name};
    for (final dose in doses) {
      final d = Days.start(dose.at);
      if (!inSpan(d)) continue;
      final name = MigraineWords.nameOf(names[dose.medicineId] ?? '');
      if (name != null) acute.putIfAbsent(name, () => {}).add(d);
    }
    for (final e in byDay.entries) {
      if (!inSpan(e.key)) continue;
      for (final (_, text) in e.value) {
        for (final name in MigraineWords.inText(text)) {
          acute.putIfAbsent(name, () => {}).add(e.key);
        }
      }
    }

    // What came with the attacks, the dated signs and what was mentioned.
    final features = <String, int>{};
    final attackDays = {
      for (final a in attacks)
        for (var d = a.start; !d.isAfter(a.end); d = Days.add(d, 1)) d,
    };
    final neuro = <(DateTime, String)>[];
    final mentioned = <String, int>{};
    final days = byDay.keys.where(inSpan).toList()..sort();
    for (final d in days) {
      final texts = [for (final (_, t) in byDay[d]!) t];
      if (attackDays.contains(d)) {
        for (final f in MigraineWords.features.entries) {
          if (texts.any((t) => MigraineWords.mentions(f.value, t))) {
            features[f.key] = (features[f.key] ?? 0) + 1;
          }
        }
      }
      for (final n in MigraineWords.neuro.entries) {
        if (texts.any((t) => MigraineWords.mentions(n.value, t))) {
          neuro.add((d, n.key));
        }
      }
      if (headache.contains(d)) {
        for (final t in SymptomPatterns.mentions.entries) {
          if (t.key == 'period') continue;
          if (texts.any((x) => t.value.hasMatch(x.toLowerCase()))) {
            mentioned[t.key] = (mentioned[t.key] ?? 0) + 1;
          }
        }
      }
    }

    final period = PeriodDays.of(entries, textOf: textOf).days;
    return HeadacheStats._(
      from: first,
      to: last,
      headacheDays: headache.where(inSpan).toSet(),
      migraineDays: migraine.where(inSpan).toSet(),
      periodDays: period.where(inSpan).toSet(),
      acuteDays: acute,
      attacks: attacks,
      features: features,
      neuro: neuro,
      mentioned: mentioned,
      daysWithEntries: days.length,
    );
  }
}
