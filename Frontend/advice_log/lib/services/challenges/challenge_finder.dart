import 'dart:async';

import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/journal_exercise.dart';
import 'package:advice_log/services/llm/llm_engine.dart';

/// A challenge the user wrote they are starting ("no sugar for 30 days"),
/// as a tracker the app can offer to make. Nothing is made until they tap
/// Add, and they can change every field first.
class ChallengeIdea {
  const ChallengeIdea({
    required this.name,
    required this.kind,
    required this.days,
    this.icon = 'star',
    this.target,
    this.unit = '',
    this.words = const [],
    this.auto,
  });

  /// "No sugar", "Steps", "Glasses of water".
  final String name;

  /// yes/no (kept it or not), a count or a number with a [unit].
  final TrackerKind kind;

  /// How long: 3 to 100 days, today included.
  final int days;
  final String icon;

  /// The daily goal of a count or a number.
  final double? target;
  final String unit;

  /// Lower-case words that point at it in a later entry.
  final List<String> words;

  /// Filled in by the app: a diary entry, minutes of exercise.
  final TrackerAuto? auto;

  static const int minDays = 3, maxDays = 100;

  /// The challenge's last day when it starts on [start].
  String endDay(DateTime start) =>
      CheckIn.dayKey(Days.add(Days.start(start), days - 1));

  /// As a tracker starting [now]; [group] names the named challenge it
  /// is a part of ("75 Hard").
  Tracker toTracker(DateTime now, {String? group}) => Tracker(
    id: TrackerRepository.newId(),
    name: name,
    kind: kind,
    icon: icon,
    unit: kind == TrackerKind.number ? unit : '',
    added: now,
    endDay: endDay(now),
    target: kind == TrackerKind.yesNo ? null : target,
    words: words,
    group: group,
    auto: auto,
  );

  Map<String, dynamic> toJson() => {
    'name': name,
    'kind': kind.name,
    'days': days,
    'icon': icon,
    'target': ?target,
    if (unit.isNotEmpty) 'unit': unit,
    if (words.isNotEmpty) 'words': words,
    'auto': ?auto?.name,
  };

  static ChallengeIdea? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = json['name'], days = json['days'];
    if (name is! String || name.isEmpty || days is! int) return null;
    return ChallengeIdea(
      name: name,
      kind: TrackerKind.fromId(json['kind'] as String?),
      days: days.clamp(minDays, maxDays),
      icon: json['icon'] as String? ?? 'star',
      target: (json['target'] as num?)?.toDouble(),
      unit: json['unit'] as String? ?? '',
      words: [
        for (final w in json['words'] as List? ?? const [])
          if (w is String) w,
      ],
      auto: TrackerAuto.fromId(json['auto']),
    );
  }

  @override
  String toString() =>
      'ChallengeIdea($name, ${kind.name}, $days days'
      '${target == null ? '' : ', target $target'}'
      '${unit.isEmpty ? '' : ' $unit'}, $words)';
}

/// Finds a challenge in what the user wrote: with rules always, and with
/// the optional on-device model for freer wording. Never for challenges
/// about medicines, fasting, weight loss or calories: those are for a GP or
/// pharmacist, so nothing is offered.
class ChallengeFinder {
  ChallengeFinder._();

  static final RegExp _blocked = RegExp(
    // Medicines.
    r'\bmedic|\bmeds?\b|\bpills?\b|\btablets?\b|\binsulin|\binhaler|'
    r'antidepress|sertraline|paracetamol|ibuprofen|\bprescri|\bdoses?\b|'
    r'painkill|pain ?relie|antibiotic|opioid|codeine|naproxen|aspirin|'
    r'pijnstill|antibiotica|'
    r'medicijn|medicatie|\bpillen\b|tabletten|'
    // Fasting and not eating.
    r'\bfast(?:ing|ed)?\b(?!\s*food)|\bno food\b|\bnot eat|\bstop eating|'
    r'skip(?:ping)? meals|\bno water\b|\bvasten\b|niet eten|geen eten|'
    r'zonder eten|zonder water|geen water\b|'
    // Weight loss and calories.
    r'\blose \d|\blose weight|weight ?loss|\bcalorie|\bkcal\b|'
    r'\b\d+(?:[.,]\d+)?\s?(?:kg|kilo|lbs?|pounds|stone)\b|afvallen|'
    r'kilo kwijt|'
    // Diets and religious fasts: not for an app to keep score of.
    r'whole ?30|\bketo\b|\bcleanse\b|\bjuice (?:diet|detox)|'
    r'\bdetox (?:diet|tea|juice)|\bcarnivore diet|\bramad[h]?an\b|'
    // Harm.
    r'\bpurg|\bvomit|laxative|self.?harm|zelfbeschadig|\bno sleep\b|'
    r'zonder slaap|niet slapen',
    caseSensitive: false,
  );

  /// Whether [text] touches a challenge the app never offers.
  static bool blocked(String text) => _blocked.hasMatch(text);

  static const String _number =
      r'(\d+|a|an|one|two|three|four|five|six|een|twee|drie|vier|vijf|zes)';

  static final RegExp _length = RegExp(
    r'\b(\d+)\s*-?\s*(?:days?|dagen|dag)\b|'
    '\\b$_number\\s*-?\\s*(?:weeks?|weken)\\b|'
    '\\b$_number\\s*-?\\s*(?:months?|maanden|maand)\\b|'
    r'\b(this month|deze maand)\b',
    caseSensitive: false,
  );

  static final RegExp _challengeWord = RegExp(
    r'\bchallenge|\buitdaging|\bdry ?january\b|\bsober october\b|'
    r'\bstoptober\b|\bveganuary\b|\bdry ?july\b|\bdry feb(?:ruary)?\b|'
    r'\bocsober\b|\bgo sober\b|\bsteptember\b|\bred january\b|'
    r'\bikpas\b|\btourn[eé]e min[eé]rale\b|\bdigita(?:l|le) detox\b|'
    r'\bfor lent\b|\bvastentijd\b|\bveertigdagentijd\b|'
    r'\b75\s*-?\s*(?:hard|soft)\b|\bdays of gratitude\b|'
    r'\b\d+\s*(?:days|dagen) (?:of|van) (?:yoga|running|walking|reading|'
    r'meditation|meditating|stretching|journal\w*|gratitude|squats|'
    r'push-?ups|planks?|cold showers?|wandelen|hardlopen|lezen|mediteren)\b',
    caseSensitive: false,
  );

  static final RegExp _intent = RegExp(
    r"\b(?:going to|gonna|i'?ll|i will|i'?m starting|starting|start|"
    r'trying|try to|aim(?:ing)? to|plan(?:ning)? to|want to|from today|'
    r'from now on|commit|ik ga|ga ik|vanaf vandaag|vanaf nu|probeer|'
    r'ik wil|wil ik|begin|beginnen)\b',
    caseSensitive: false,
  );

  static final RegExp _everyDay = RegExp(
    r'\bevery ?day\b|\beach day\b|\bdaily\b|\belke dag\b|\biedere dag\b|'
    r'\bdagelijks\b',
    caseSensitive: false,
  );

  /// Whether [text] sounds like the start of a challenge: the word
  /// "challenge", or a plan ("going to", "from today") with a length or
  /// "every day". Only then is the model asked.
  static bool signal(String text) =>
      _challengeWord.hasMatch(text) ||
      (_intent.hasMatch(text) &&
          (_length.hasMatch(text) || _everyDay.hasMatch(text)));

  static const Map<String, int> _words = {
    'a': 1,
    'an': 1,
    'one': 1,
    'een': 1,
    'two': 2,
    'twee': 2,
    'three': 3,
    'drie': 3,
    'four': 4,
    'vier': 4,
    'five': 5,
    'vijf': 5,
    'six': 6,
    'zes': 6,
  };

  static int? _count(String? s) =>
      s == null ? null : int.tryParse(s) ?? _words[s.toLowerCase()];

  /// How many days [text] says (today included), or null.
  static int? daysIn(String text, DateTime now) {
    final m = _length.firstMatch(text);
    if (m == null) {
      final lower = text.toLowerCase();
      for (final (name, days) in _namedLengths) {
        if (name.hasMatch(lower)) return days;
      }
      return null;
    }
    if (m.group(1) case final d?) return int.parse(d);
    if (_count(m.group(2)) case final w?) return w * 7;
    if (_count(m.group(3)) case final mo?) return mo * 30;
    // "This month": 30 days from today, whatever the date.
    if (m.group(4) != null) return 30;
    return null;
  }

  /// Named challenges with a set length, used when the entry gives none.
  static final List<(RegExp, int)> _namedLengths = [
    (
      RegExp(
        r'\b(?:dry ?january|sober october|stoptober|veganuary|dry ?july|'
        r'ocsober|go sober|red january)\b',
      ),
      31,
    ),
    (RegExp(r'\b(?:dry feb(?:ruary)?|tourn[eé]e min[eé]rale)\b'), 28),
    (RegExp(r'\bsteptember\b'), 28),
    (RegExp(r'\bikpas\b'), 30),
    (RegExp(r'\b(?:lent|vastentijd|veertigdagentijd)\b'), 40),
    (RegExp(r'\b22\s*(?:push|press)-?ups?\b'), 22),
    (RegExp(r'\bdigita(?:l|le) detox\b'), 7),
  ];

  // What the challenge is about. Each rule gives a name in the words of
  // the entry, a kind, a goal and the words to spot it by later.
  static const Map<String, String> _avoidIcons = {
    'sugar': 'food',
    'sweets': 'food',
    'candy': 'food',
    'chocolate': 'food',
    'crisps': 'food',
    'snacks': 'food',
    'snacking': 'food',
    'takeaway': 'food',
    'takeaways': 'food',
    'junk food': 'food',
    'fast food': 'food',
    'meat': 'food',
    'dairy': 'food',
    'alcohol': 'glass',
    'booze': 'glass',
    'drinking': 'glass',
    'wine': 'glass',
    'beer': 'glass',
    'fizzy drinks': 'glass',
    'soda': 'glass',
    'caffeine': 'coffee',
    'coffee': 'coffee',
    'smoking': 'smoke',
    'cigarettes': 'smoke',
    'vaping': 'smoke',
    'social media': 'star',
    'instagram': 'star',
    'tiktok': 'star',
    'screens': 'star',
    'screen time': 'star',
    // Dutch.
    'suiker': 'food',
    'snoep': 'food',
    'chips': 'food',
    'chocola': 'food',
    'vlees': 'food',
    'zuivel': 'food',
    'afhaal': 'food',
    'drank': 'glass',
    'wijn': 'glass',
    'bier': 'glass',
    'frisdrank': 'glass',
    'cafeïne': 'coffee',
    'koffie': 'coffee',
    'roken': 'smoke',
    'sigaretten': 'smoke',
    'vapen': 'smoke',
    'sociale media': 'star',
    'schermtijd': 'star',
  };

  static final RegExp _avoid = RegExp(
    r'\b(no|zero|cut(?:ting)? out|quit(?:ting)?|giv(?:e|ing) up|stop(?:ping)?|'
    r'without|avoid(?:ing)?|geen|zonder|stoppen met|minder)\s+('
    '${(_avoidIcons.keys.toList()..sort((a, b) => b.length - a.length)).map(RegExp.escape).join('|')}'
    r')\b',
    caseSensitive: false,
  );

  static final RegExp _steps = RegExp(
    r'(\d{1,3}(?:[,.]\d{3})+|\d+(?:[.,]\d+)?\s?k|\d+)\s*(steps|stappen)\b',
    caseSensitive: false,
  );

  static final RegExp _glasses = RegExp(
    r'(\d+)\s*(glasses|glass|cups|glazen|glas|bekers)\s+(?:of\s+)?water\b',
    caseSensitive: false,
  );

  static final RegExp _litres = RegExp(
    r'(\d+(?:[.,]\d+)?)\s*(l|litres?|liters?)\s+(?:of\s+)?water\b',
    caseSensitive: false,
  );

  static final RegExp _moreWater = RegExp(
    r'\bdrink(?:ing)? (?:more )?water\b|\b(?:meer )?water drinken\b',
    caseSensitive: false,
  );

  static final RegExp _reps = RegExp(
    r'(\d+)\s*(push-?ups?|press-?ups?|squats?|sit-?ups?|burpees?|'
    r'pull-?ups?|lunges?|opdrukoefeningen|opdrukken)\b',
    caseSensitive: false,
  );

  static const Map<String, String> _activityIcons = {
    'walk': 'walk',
    'walking': 'walk',
    'run': 'walk',
    'running': 'walk',
    'swim': 'heart',
    'cycle': 'heart',
    'exercise': 'heart',
    'stretch': 'spa',
    'stretching': 'spa',
    'yoga': 'spa',
    'do yoga': 'spa',
    'meditate': 'spa',
    'meditation': 'spa',
    'meditating': 'spa',
    'journal': 'star',
    'read': 'star',
    'reading': 'star',
    'wandelen': 'walk',
    'hardlopen': 'walk',
    'zwemmen': 'heart',
    'fietsen': 'heart',
    'bewegen': 'heart',
    'rekken': 'spa',
    'mediteren': 'spa',
    'lezen': 'star',
  };

  static final RegExp _minutes = RegExp(
    r'(\d+)\s*(?:min|mins|minutes|minuten)\s+(?:of\s+)?('
    r'walking|walk|yoga|stretching|meditation|meditating|reading|running|'
    r'exercise|wandelen|rekken|mediteren|lezen|hardlopen|bewegen)\b',
    caseSensitive: false,
  );

  static final RegExp _verb = RegExp(
    r'\b(do yoga|yoga|walking|walk|running|run|stretching|stretch|'
    r'meditating|meditate|journall?ing|journal|reading|read|swimming|swim|'
    r'cycling|cycle|wandelen|hardlopen|rekken|mediteren|lezen|zwemmen|'
    r'fietsen)\b',
    caseSensitive: false,
  );

  static final RegExp _bedtime = RegExp(
    r'\b(?:in bed|bed|asleep|sleep)\s+(?:by|before)\s+'
    r'(\d{1,2}(?:[:.]\d{2})?\s*(?:pm|am)?)|'
    r'\b(?:voor|om)\s+(\d{1,2}(?:[:.]\d{2})?)\s*(?:uur\s+)?(?:in bed|naar bed|slapen)\b',
    caseSensitive: false,
  );

  static String _cap(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  /// A word as it will show up in later entries: "walking" → "walk",
  /// "wandelen" → "wandel", "steps" → "step".
  static String stem(String word) {
    final w = word.toLowerCase().trim();
    if (w.length > 5 && w.endsWith('ing')) return w.substring(0, w.length - 3);
    if (w.length > 5 && w.endsWith('en')) return w.substring(0, w.length - 2);
    if (w.length > 3 && w.endsWith('s')) return w.substring(0, w.length - 1);
    return w;
  }

  /// "12,000" / "12.000" / "12k" / "8" / "1,5" as a number.
  static double? parseNumber(String raw) {
    var s = raw.toLowerCase().replaceAll(' ', '');
    var factor = 1.0;
    if (s.endsWith('k')) {
      factor = 1000;
      s = s.substring(0, s.length - 1);
    }
    // Thousands separators: "12,000", "12.000".
    if (RegExp(r'^\d{1,3}([,.]\d{3})+$').hasMatch(s)) {
      s = s.replaceAll(RegExp('[,.]'), '');
    } else {
      s = s.replaceAll(',', '.');
    }
    final n = double.tryParse(s);
    return n == null ? null : n * factor;
  }

  /// The challenge in [text] found by rules, or null. [languageCode] names
  /// the ones the entry gives no word for ("Steps" / "Stappen").
  static ChallengeIdea? rules(
    String text, {
    required DateTime now,
    String languageCode = 'en',
  }) {
    if (!signal(text) || blocked(text)) return null;
    final nl = languageCode == 'nl';
    final days = (daysIn(text, now) ?? 30).clamp(
      ChallengeIdea.minDays,
      ChallengeIdea.maxDays,
    );
    final lower = text.toLowerCase();

    ChallengeIdea idea(
      String name,
      TrackerKind kind,
      String icon,
      List<String> words, {
      double? target,
      String unit = '',
    }) => ChallengeIdea(
      name: name,
      kind: kind,
      days: days,
      icon: icon,
      target: target,
      unit: unit,
      words: words,
    );

    for (final (month, thing, icon) in const [
      ('dry january', 'alcohol', 'glass'),
      ('dryjanuary', 'alcohol', 'glass'),
      ('dry july', 'alcohol', 'glass'),
      ('dryjuly', 'alcohol', 'glass'),
      ('dry feb', 'alcohol', 'glass'),
      ('sober october', 'alcohol', 'glass'),
      ('go sober', 'alcohol', 'glass'),
      ('ocsober', 'alcohol', 'glass'),
      ('ikpas', 'alcohol', 'glass'),
      ('tournee minerale', 'alcohol', 'glass'),
      ('tournée minérale', 'alcohol', 'glass'),
      ('stoptober', 'smoking', 'smoke'),
    ]) {
      if (lower.contains(month)) {
        final nlThing = thing == 'alcohol' ? 'alcohol' : 'roken';
        return idea(
          nl ? 'Geen $nlThing' : 'No $thing',
          TrackerKind.yesNo,
          icon,
          [
            if (thing == 'alcohol') ...['alcohol', 'drink', 'wine'] else 'smok',
          ],
        );
      }
    }
    if (lower.contains('veganuary')) {
      return idea('Vegan', TrackerKind.yesNo, 'food', ['vegan']);
    }
    if (lower.contains('steptember')) {
      return idea(
        nl ? 'Stappen' : 'Steps',
        TrackerKind.number,
        'walk',
        [nl ? 'stap' : 'step'],
        target: 10000,
        unit: nl ? 'stappen' : 'steps',
      );
    }
    if (lower.contains('red january')) {
      return idea(nl ? 'Actief' : 'Active', TrackerKind.yesNo, 'heart', [
        'active',
        'actief',
        'beweg',
        'run',
        'walk',
      ]);
    }
    if (_avoid.firstMatch(text) case final m?) {
      final thing = m.group(2)!.toLowerCase();
      final dutch = RegExp(
        r'^(geen|zonder|stoppen met|minder)$',
      ).hasMatch(m.group(1)!.toLowerCase());
      return idea(
        dutch ? 'Geen $thing' : 'No $thing',
        TrackerKind.yesNo,
        _avoidIcons[thing] ?? 'star',
        [stem(thing.split(' ').first)],
      );
    }
    if (_steps.firstMatch(text) case final m?) {
      final n = parseNumber(m.group(1)!);
      if (n != null && n >= 1000 && n <= 100000) {
        final unit = m.group(2)!.toLowerCase();
        return idea(
          unit == 'stappen' ? 'Stappen' : 'Steps',
          TrackerKind.number,
          'walk',
          [stem(unit)],
          target: n,
          unit: unit,
        );
      }
    }
    if (_glasses.firstMatch(text) case final m?) {
      final dutch = const {
        'glazen',
        'glas',
        'bekers',
      }.contains(m.group(2)!.toLowerCase());
      return idea(
        dutch ? 'Glazen water' : 'Glasses of water',
        TrackerKind.count,
        'glass',
        ['water'],
        target: double.parse(m.group(1)!),
      );
    }
    if (_litres.firstMatch(text) case final m?) {
      return idea(
        'Water',
        TrackerKind.number,
        'glass',
        ['water'],
        target: parseNumber(m.group(1)!),
        unit: 'L',
      );
    }
    if (_reps.firstMatch(text) case final m?) {
      var what = m.group(2)!.toLowerCase();
      if (!what.endsWith('s') && !what.endsWith('en')) what = '${what}s';
      return idea(_cap(what), TrackerKind.count, 'bolt', [
        stem(what.replaceAll('-', '')),
      ], target: double.parse(m.group(1)!));
    }
    // "Squat challenge": a count without a goal.
    if (_repsChallenge.firstMatch(text) case final m?) {
      var what = m.group(1)!.toLowerCase();
      if (!what.endsWith('s') && !what.endsWith('en')) what = '${what}s';
      return idea(_cap(what), TrackerKind.count, 'bolt', [
        stem(what.replaceAll('-', '')),
      ]);
    }
    // Only by name: "plank" alone is often how a sore shoulder started.
    if (_challengeWord.hasMatch(text) &&
        RegExp(r'\bplank', caseSensitive: false).hasMatch(text)) {
      return idea('Plank', TrackerKind.number, 'bolt', ['plank'], unit: 'sec');
    }
    if (_minutes.firstMatch(text) case final m?) {
      final what = m.group(2)!.toLowerCase();
      return idea(
        _cap(what),
        TrackerKind.number,
        _activityIcons[what] ?? 'star',
        [stem(what)],
        target: double.parse(m.group(1)!),
        unit: 'min',
      );
    }
    if (_bedtime.firstMatch(text) case final m?) {
      final time = (m.group(1) ?? m.group(2))!.trim();
      final dutch = m.group(2) != null;
      return idea(
        dutch ? 'Om $time naar bed' : 'In bed by $time',
        TrackerKind.yesNo,
        'bed',
        ['bed'],
      );
    }
    if (_moreWater.hasMatch(text)) {
      return idea(
        nl ? 'Glazen water' : 'Glasses of water',
        TrackerKind.count,
        'glass',
        ['water'],
      );
    }
    for (final (pattern, en, nlName, icon, words) in _habits) {
      if (pattern.hasMatch(text)) {
        return idea(nl ? nlName : en, TrackerKind.yesNo, icon, words);
      }
    }
    if (_verb.firstMatch(text) case final m?) {
      final what = m.group(1)!.toLowerCase();
      final base = _base[what] ?? what;
      return idea(
        _cap(what),
        TrackerKind.yesNo,
        _activityIcons[base] ?? 'star',
        {stem(base.replaceFirst('do ', '')), stem(what)}.toList(),
      );
    }
    return null;
  }

  static final RegExp _repsChallenge = RegExp(
    r'\b(push-?ups?|press-?ups?|squats?|sit-?ups?|burpees?|pull-?ups?|'
    r'lunges?|opdrukken)\s+(?:challenge|uitdaging)',
    caseSensitive: false,
  );

  /// Common yes/no challenges by their usual names: (pattern, English
  /// name, Dutch name, icon, words to spot later).
  static final List<(RegExp, String, String, String, List<String>)> _habits = [
    (
      RegExp(r'\bgratitude\b|\bdankbaarheid', caseSensitive: false),
      'Gratitude',
      'Dankbaarheid',
      'heart',
      ['gratitude', 'grateful', 'thankful', 'dankba'],
    ),
    (
      RegExp(r'\bcold shower|\bkoude? douche', caseSensitive: false),
      'Cold shower',
      'Koude douche',
      'drop',
      ['cold', 'shower', 'douche'],
    ),
    (
      RegExp(
        r'\bno.?spend|\bniets uitgeven|\bgeen geld uitgeven',
        caseSensitive: false,
      ),
      'No spending',
      'Geen uitgaven',
      'star',
      ['spen', 'bought', 'uitgegeven', 'uitgave'],
    ),
    (
      RegExp(r'\bdigita(?:l|le) detox', caseSensitive: false),
      'Digital detox',
      'Digitale detox',
      'star',
      ['detox', 'phone', 'screen', 'telefoon', 'scherm'],
    ),
  ];

  /// The plain verb of a gerund, for its icon and later words.
  static const Map<String, String> _base = {
    'running': 'run',
    'walking': 'walk',
    'swimming': 'swim',
    'cycling': 'cycle',
    'stretching': 'stretch',
    'meditating': 'meditate',
    'reading': 'read',
    'journaling': 'journal',
    'journalling': 'journal',
  };

  /// A named challenge with several parts ("75 Hard") in [text], or null.
  /// Its parts are offered together, each one can be left out.
  static NamedChallenge? named(String text, {String languageCode = 'en'}) {
    if (blocked(text)) return null;
    final nl = languageCode == 'nl';
    for (final c in NamedChallenge.all(nl: nl)) {
      if (c.pattern.hasMatch(text)) return c.asWritten(text, nl: nl);
    }
    return null;
  }

  static String _plain(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  /// Whether [text] names the named challenge [group] ("75 Hard").
  static bool mentionsGroup(String group, String text) {
    final g = _plain(group);
    return g.length >= 4 && _plain(text).contains(g);
  }

  static Map<String, dynamic> get schema => {
    'type': 'object',
    'properties': {
      'challenge': {'type': 'boolean'},
      'name': {'type': 'string', 'maxLength': 30},
      'kind': {
        'type': 'string',
        'enum': ['yesNo', 'count', 'number'],
      },
      'target': {'type': 'number', 'minimum': 0},
      'unit': {'type': 'string', 'maxLength': 10},
      'days': {
        'type': 'integer',
        'minimum': ChallengeIdea.minDays,
        'maximum': ChallengeIdea.maxDays,
      },
      'icon': {'type': 'string', 'enum': TrackerIcons.all.keys.toList()},
      'word': {'type': 'string', 'maxLength': 20},
    },
    'required': [
      'challenge',
      'name',
      'kind',
      'target',
      'unit',
      'days',
      'icon',
      'word',
    ],
    'additionalProperties': false,
  };

  static const String _system =
      'You read one entry from a personal health journal. Decide whether '
      'the writer says they are starting a personal challenge or habit to '
      'keep up for some days, such as "no sugar for 30 days" or "10,000 '
      'steps every day this month". If not, set challenge to false. If '
      'yes, describe a simple daily tracker for it: name: short, in the '
      'language of the entry ("No sugar", "Steps"); kind: yesNo when each '
      'day is either kept or not, count for how many of something, number '
      'for an amount with a unit; target: the daily goal of a count or '
      'number, else 0; unit: for a number ("steps", "min", "L"), else '
      'empty; days: how long, 30 if not said; icon: from the list; word: '
      'one lower-case word from the entry that will appear when they write '
      'about it later. Set challenge to false for anything about '
      'medicines, fasting, not eating, diets, weight loss or calories.';

  /// The challenge in [text] as the on-device [engine] reads it, or null
  /// (none, a blocked one, an answer that does not fit, or no answer in
  /// [timeout]).
  static Future<ChallengeIdea?> withModel(
    LlmEngine engine,
    String text, {
    required DateTime now,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    if (engine.location != LlmLocation.device || blocked(text)) return null;
    try {
      final json = await engine
          .json(
            system: _system,
            prompt: 'Entry: """$text"""',
            schema: schema,
            maxOutputTokens: 120,
          )
          .timeout(timeout);
      return fromModel(json, text: text, now: now);
    } catch (_) {
      return null;
    }
  }

  /// The model's answer [json] for [text], checked: a name that is not
  /// blocked, a kind, a length in range and only listed icons.
  static ChallengeIdea? fromModel(
    Map<String, dynamic> json, {
    required String text,
    required DateTime now,
  }) {
    if (json['challenge'] != true) return null;
    final name = '${json['name'] ?? ''}'.trim();
    if (name.isEmpty || name.length > 30 || blocked(name)) return null;
    final kind = switch (json['kind']) {
      'yesNo' => TrackerKind.yesNo,
      'count' => TrackerKind.count,
      'number' => TrackerKind.number,
      _ => null,
    };
    if (kind == null) return null;
    final rawDays = json['days'];
    final days = (rawDays is num ? rawDays.round() : daysIn(text, now) ?? 30)
        .clamp(ChallengeIdea.minDays, ChallengeIdea.maxDays);
    final target = switch (json['target']) {
      final num t when t > 0 && t <= 100000 => t.toDouble(),
      _ => null,
    };
    final unit = '${json['unit'] ?? ''}'.trim();
    final icon = TrackerIcons.all.containsKey(json['icon'])
        ? json['icon'] as String
        : 'star';
    final word = '${json['word'] ?? ''}'.trim().toLowerCase();
    final words = [
      if (word.length >= 3 && text.toLowerCase().contains(word)) stem(word),
      ...wordsOf(name),
    ];
    return ChallengeIdea(
      name: name,
      kind: kind,
      days: days,
      icon: icon,
      target: kind == TrackerKind.yesNo ? null : target,
      unit: kind == TrackerKind.number && unit.length <= 10 ? unit : '',
      words: words.toSet().toList(),
    );
  }

  static const Set<String> _stopWords = {
    'no',
    'zero',
    'without',
    'geen',
    'zonder',
    'the',
    'a',
    'an',
    'de',
    'het',
    'een',
    'of',
    'van',
    'in',
    'by',
    'om',
    'naar',
    'every',
    'day',
    'daily',
    'elke',
    'dag',
    'more',
    'meer',
    'less',
    'minder',
    'my',
    'mijn',
  };

  /// The words of a challenge's [name] worth spotting later: "No sugar" →
  /// ["sugar"].
  static List<String> wordsOf(String name) => [
    for (final w in name.toLowerCase().split(RegExp(r"[^a-zà-ÿ'-]+")))
      if (w.length >= 3 && !_stopWords.contains(w)) stem(w),
  ];

  /// The first of [challenges] that [text] talks about, or null.
  static Tracker? mentioned(Iterable<Tracker> challenges, String text) {
    final lower = text.toLowerCase();
    for (final t in challenges) {
      if (_talksAbout(t, lower)) return t;
    }
    return null;
  }

  /// Every one of [challenges] that [text] talks about: "read my book and
  /// drank lots of water" is two parts of 75 Hard.
  static List<Tracker> allMentioned(Iterable<Tracker> challenges, String text) {
    final lower = text.toLowerCase();
    return [
      for (final t in challenges)
        if (_talksAbout(t, lower)) t,
    ];
  }

  static List<String> _wordsFor(Tracker t) =>
      t.words.isEmpty ? wordsOf(t.name) : t.words;

  static bool _isWater(Tracker t) => _wordsFor(t).contains('water');
  static bool _isPages(Tracker t) => _wordsFor(t).contains('page');
  static bool _isWorkout(Tracker t) =>
      t.auto == TrackerAuto.exercise || _wordsFor(t).contains('workout');
  static bool _isEating(Tracker t) => _wordsFor(t).contains('eating plan');

  /// Having drunk something, not "a water infection" or a hot water bottle.
  static final RegExp _drank = RegExp(
    r'\b(?:drank|drunk|drink(?:ing|s)?|sipp(?:ed|ing)|gedronken|dronk)\b'
    r'[^.!?\n]{0,40}\b(?:water|tea|thee|squash|fluids?)\b|'
    r'\b(?:water|thee|tea)\b[^.!?\n]{0,20}\b(?:gedronken|drunk)\b|'
    r'\d\s*(?:l|ml|litres?|liters?|glass(?:es)?|cups?|bottles?|glazen|glas|'
    r'bekers|flessen)\s+(?:of\s+|van\s+)?(?:water|tea|thee)\b|'
    r'\bwater\b[^.!?\n]{0,10}\d|\b(?:lots|plenty|enough) of (?:water|fluids)|'
    r'\b(?:veel|genoeg) (?:water|thee)\b|\bhydrated\b|\bwater intake\b',
  );

  static final RegExp _readBook = RegExp(
    r'\b\d+ (?:pages?|bladzijden?|pagina)|\bpages\b|'
    r'\bread(?:ing)?\b[^.!?\n]{0,30}\b(?:book|novel|chapters?)\b|'
    r'\b(?:book|novel)\b[^.!?\n]{0,20}\bread(?:ing)?\b|\bmy book\b|'
    r'\bread (?:for|a bit|a little|some)\b|\bdid (?:some|my) reading\b|'
    r'\bboek\b[^.!?\n]{0,30}\b(?:gelezen|lezen)\b|\bin mijn boek\b|'
    r'\b(?:gelezen|lezen)\b[^.!?\n]{0,30}\bboek\b|\bhoofdstuk',
  );

  static final RegExp _ateToPlan = RegExp(
    r'\b(?:my|the|this) diet\b|\bdiet (?:went|was|is)\b|\beating plan\b|'
    r'\bate (?:well|healthy|healthily|clean)\b|\bate to plan\b|'
    r'\beetplan|\bdieet\b|\bgezond gegeten\b|\bgoed gegeten\b',
  );

  static bool _talksAbout(Tracker t, String lower) {
    if (t.auto == TrackerAuto.entry) return false;
    if (_isWater(t)) return _drank.hasMatch(lower);
    if (_isPages(t)) return _readBook.hasMatch(lower);
    if (_isEating(t)) return _ateToPlan.hasMatch(lower);
    if (_isWorkout(t) && JournalExercise.find(lower).isNotEmpty) return true;
    for (final w in _wordsFor(t)) {
      if (w.length >= 3 && RegExp('\\b${RegExp.escape(w)}').hasMatch(lower)) {
        return true;
      }
    }
    return false;
  }

  /// How a question about [t] is put.
  static ChallengeAsk askFor(Tracker t) {
    if (t.kind == TrackerKind.yesNo) {
      return _isEating(t) ? ChallengeAsk.eating : ChallengeAsk.kept;
    }
    if (t.auto == TrackerAuto.exercise) return ChallengeAsk.minutes;
    if (_isWater(t) && t.unit.toLowerCase() == 'l') return ChallengeAsk.litres;
    if (t.target == null) return ChallengeAsk.amount;
    return _isPages(t) ? ChallengeAsk.pages : ChallengeAsk.goal;
  }

  static final RegExp _volume = RegExp(
    r'(\d+(?:[.,]\d+)?)\s*(ml|cl|l|litres?|liters?)\b(?:\s+[a-zà-ÿ]+){0,3}?'
    r'\s+(?:water|tea|thee|fluids?)\b|'
    r'\bwater\b[^.!?\d\n]{0,10}(\d+(?:[.,]\d+)?)\s*(ml|cl|l|litres?|liters?)\b',
    caseSensitive: false,
  );

  /// The amount [text] gives for count or number challenge [t] ("12,000
  /// steps", "drank 6 glasses of water"), or null.
  static double? amountFor(Tracker t, String text) {
    if (t.kind != TrackerKind.count && t.kind != TrackerKind.number) {
      return null;
    }
    // Litres only from litres: "2 glasses of water" is not 2 L.
    if (_isWater(t) && t.unit.toLowerCase() == 'l') {
      final m = _volume.firstMatch(text);
      if (m == null) return null;
      final n = parseNumber(m.group(1) ?? m.group(3)!);
      final litres = switch ((m.group(2) ?? m.group(4)!).toLowerCase()) {
        'ml' => n == null ? null : n / 1000,
        'cl' => n == null ? null : n / 100,
        _ => n,
      };
      return litres != null && litres > 0 && litres <= 20 ? litres : null;
    }
    final words = _wordsFor(t);
    for (final w in words) {
      final e = RegExp.escape(w);
      final m = RegExp(
        '(\\d{1,3}(?:[,.]\\d{3})+|\\d+(?:[.,]\\d+)?\\s?k?)\\s*'
        '(?:[a-zà-ÿ]+\\s+){0,2}?$e',
        caseSensitive: false,
      ).firstMatch(text);
      if (m != null) {
        final n = parseNumber(m.group(1)!.trim());
        if (n != null && n > 0 && n <= 1000000) return n;
      }
    }
    return null;
  }
}

/// How the question about a challenge part is put: kept it or not, how
/// many litres, reached the goal, how many minutes, or how much.
enum ChallengeAsk { kept, eating, litres, pages, goal, minutes, amount }

/// A part of a [NamedChallenge], ticked to start with it or not.
class NamedPart {
  const NamedPart(this.idea, {this.on = true});

  final ChallengeIdea idea;

  /// Ticked when offered. Parts about eating start unticked: the user
  /// chooses whether that is theirs to track.
  final bool on;
}

/// A well-known challenge made of several daily parts, such as 75 Hard:
/// offered as one, made as one tracker per part, shown together on Home.
/// Only the parts an app can note are in: no progress photos, no diets.
class NamedChallenge {
  const NamedChallenge({
    required this.title,
    required this.days,
    required this.pattern,
    required this.parts,
    this.dayNow = 1,
  });

  /// "75 Hard": also the [Tracker.group] of its parts.
  final String title;
  final int days;
  final RegExp pattern;
  final List<NamedPart> parts;

  /// The day of the challenge the entry says it is ("day 5 of 75 Hard").
  final int dayNow;

  static final RegExp _day = RegExp(
    r'\b(?:day|dag)\s*(\d{1,2})\b',
    caseSensitive: false,
  );

  /// This challenge the way [text] gives it: the user's own parts when two
  /// or more are written ("modified 75 Hard: 90 minutes exercise, 3L water,
  /// 10 pages"), and the day they are on.
  NamedChallenge asWritten(String text, {bool nl = false}) {
    final own = OwnParts.of(text, days: days, nl: nl);
    final day = int.tryParse(_day.firstMatch(text)?.group(1) ?? '') ?? 1;
    return NamedChallenge(
      title: title,
      days: days,
      pattern: pattern,
      parts: own.length >= 2 ? [for (final p in own) NamedPart(p)] : parts,
      dayNow: day >= 1 && day <= days ? day : 1,
    );
  }

  static List<NamedChallenge> all({bool nl = false}) {
    ChallengeIdea part(
      String name,
      TrackerKind kind,
      String icon,
      List<String> words, {
      double? target,
      String unit = '',
    }) => ChallengeIdea(
      name: name,
      kind: kind,
      days: 75,
      icon: icon,
      target: target,
      unit: unit,
      words: words,
    );

    final workout = part(
      nl ? 'Training 45 min' : 'Workout 45 min',
      TrackerKind.yesNo,
      'heart',
      ['workout', 'training', 'gym'],
    );
    final pages = part(
      nl ? 'Bladzijden gelezen' : 'Pages read',
      TrackerKind.count,
      'star',
      ['page', 'pagina', 'bladzijde'],
      target: 10,
    );
    ChallengeIdea water(double litres) => part(
      'Water',
      TrackerKind.number,
      'glass',
      ['water'],
      target: litres,
      unit: 'L',
    );
    return [
      NamedChallenge(
        title: '75 Hard',
        days: 75,
        pattern: RegExp(r'\b75\s*-?\s*hard\b', caseSensitive: false),
        parts: [
          NamedPart(workout),
          NamedPart(
            part(
              nl ? 'Buitentraining 45 min' : 'Outdoor workout 45 min',
              TrackerKind.yesNo,
              'sun',
              ['outdoor', 'outside', 'buiten'],
            ),
          ),
          NamedPart(water(3.8)),
          NamedPart(pages),
          NamedPart(
            part(
              nl ? 'Geen alcohol' : 'No alcohol',
              TrackerKind.yesNo,
              'glass',
              ['alcohol', 'booze', 'sober'],
            ),
          ),
          NamedPart(
            part(
              nl ? 'Volgens mijn eetplan' : 'Kept to my eating plan',
              TrackerKind.yesNo,
              'food',
              ['eating plan', 'eetplan'],
            ),
            on: false,
          ),
          NamedPart(OwnParts.diary(days: 75, nl: nl), on: false),
        ],
      ),
      NamedChallenge(
        title: '75 Soft',
        days: 75,
        pattern: RegExp(r'\b75\s*-?\s*soft\b', caseSensitive: false),
        parts: [
          NamedPart(workout),
          NamedPart(water(3)),
          NamedPart(pages),
          NamedPart(
            part(nl ? 'Goed gegeten' : 'Ate well', TrackerKind.yesNo, 'food', [
              'ate well',
              'goed gegeten',
            ]),
            on: false,
          ),
          NamedPart(OwnParts.diary(days: 75, nl: nl), on: false),
        ],
      ),
    ];
  }
}

/// The daily parts of a challenge as the user wrote them out: "90 minutes
/// exercise, 3L water, 10 pages of a book, follow a diet, diary every day".
class OwnParts {
  OwnParts._();

  static final RegExp _exercise = RegExp(
    r'(?:(\d)\s*[x×]\s*)?(\d+(?:[.,]\d+)?)\s*'
    r'(min(?:s|utes?|uten|uut)?|h(?:ou)?rs?|hours?|uur)\s+'
    r'(?:(?:of|a day of|per dag)\s+)?(?:daily\s+)?'
    r'(?:exercis\w*|work\s?outs?|training|movement|bewegen|beweging|sporten?)\b|'
    r'\b(?:exercise|work\s?out|train|bewegen|sporten)\s+(?:for\s+)?'
    r'(\d+)\s*min',
    caseSensitive: false,
  );
  static final RegExp _water = RegExp(
    r'(\d+(?:[.,]\d+)?)\s*(?:l|litres?|liters?)\b'
    r'(?:\s+(?:of\s+)?(?:water|fluids?|drinken))?',
    caseSensitive: false,
  );
  static final RegExp _pages = RegExp(
    r"(\d+)\s*(?:pages?|bladzijden?|pagina(?:'?s)?)\b",
    caseSensitive: false,
  );
  static final RegExp _eating = RegExp(
    r'\bdiet\b|\bdieet\b|\beating plan\b|\beetplan\b|'
    r'\bhealthy eating\b|\beat (?:healthy|healthily|well|clean)\b|'
    r'\bgezond eten\b',
    caseSensitive: false,
  );
  static final RegExp _diary = RegExp(
    r'\bdiary\b|\bjournal(?:l?ing)?\b|\bdagboek',
    caseSensitive: false,
  );
  static final RegExp _noAlcohol = RegExp(
    r'\b(?:no|geen|zero|without|zonder) (?:alcohol|booze|drank)\b|'
    r'\balcohol.?(?:free|vrij)\b',
    caseSensitive: false,
  );

  static ChallengeIdea diary({required int days, bool nl = false}) =>
      ChallengeIdea(
        name: nl ? 'Dagboek geschreven' : 'Diary entry',
        kind: TrackerKind.yesNo,
        days: days,
        words: const ['diary', 'dagboek'],
        auto: TrackerAuto.entry,
      );

  static List<ChallengeIdea> of(
    String text, {
    required int days,
    bool nl = false,
  }) {
    double? exercise;
    if (_exercise.firstMatch(text) case final m?) {
      final n = ChallengeFinder.parseNumber(m.group(2) ?? m.group(4)!);
      final hours = RegExp(
        r'^[hu]',
        caseSensitive: false,
      ).hasMatch(m.group(3) ?? '');
      final times = int.tryParse(m.group(1) ?? '') ?? 1;
      if (n != null) exercise = n * times * (hours ? 60 : 1);
    }
    final water = ChallengeFinder.parseNumber(
      _water.firstMatch(text)?.group(1) ?? '',
    );
    final glasses = double.tryParse(
      ChallengeFinder._glasses.firstMatch(text)?.group(1) ?? '',
    );
    final pages = double.tryParse(_pages.firstMatch(text)?.group(1) ?? '');
    final steps = ChallengeFinder.parseNumber(
      ChallengeFinder._steps.firstMatch(text)?.group(1) ?? '',
    );
    return [
      if (exercise != null && exercise >= 5 && exercise <= 600)
        ChallengeIdea(
          name: nl ? 'Beweging' : 'Exercise',
          kind: TrackerKind.number,
          days: days,
          icon: 'heart',
          target: exercise,
          unit: 'min',
          words: const ['exercise', 'workout', 'training', 'gym', 'beweg'],
          auto: TrackerAuto.exercise,
        ),
      if (steps != null && steps >= 1000 && steps <= 100000)
        ChallengeIdea(
          name: nl ? 'Stappen' : 'Steps',
          kind: TrackerKind.number,
          days: days,
          icon: 'walk',
          target: steps,
          unit: nl ? 'stappen' : 'steps',
          words: [nl ? 'stap' : 'step'],
        ),
      if (water != null && water > 0 && water <= 10)
        ChallengeIdea(
          name: 'Water',
          kind: TrackerKind.number,
          days: days,
          icon: 'glass',
          target: water,
          unit: 'L',
          words: const ['water'],
        )
      else if (glasses != null && glasses > 0 && glasses <= 40)
        ChallengeIdea(
          name: nl ? 'Glazen water' : 'Glasses of water',
          kind: TrackerKind.count,
          days: days,
          icon: 'glass',
          target: glasses,
          words: const ['water'],
        ),
      if (pages != null && pages > 0 && pages <= 99)
        ChallengeIdea(
          name: nl ? 'Bladzijden gelezen' : 'Pages read',
          kind: TrackerKind.count,
          days: days,
          target: pages,
          words: const ['page', 'pagina', 'bladzijde'],
        ),
      if (_noAlcohol.hasMatch(text))
        ChallengeIdea(
          name: nl ? 'Geen alcohol' : 'No alcohol',
          kind: TrackerKind.yesNo,
          days: days,
          icon: 'glass',
          words: const ['alcohol', 'booze', 'sober'],
        ),
      if (_eating.hasMatch(text))
        ChallengeIdea(
          name: nl ? 'Volgens mijn eetplan' : 'Kept to my eating plan',
          kind: TrackerKind.yesNo,
          days: days,
          icon: 'food',
          words: const ['eating plan', 'eetplan'],
        ),
      if (_diary.hasMatch(text)) diary(days: days, nl: nl),
    ];
  }
}
