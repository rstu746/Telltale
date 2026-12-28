import 'package:advice_log/services/local_format.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/services/entry_corrections.dart';

/// What a reading measures.
enum ReadingKind { bloodPressure, pulse, glucose, temperature }

/// The part of the day a reading was taken, as the words say ("this
/// morning", "vanavond").
enum ReadingTime { morning, afternoon, evening, night }

/// How the user was when measuring ("sitting", "staand", "lying down").
enum ReadingPosition { sitting, standing, lying }

/// A health reading the user wrote in a journal entry ("bloeddruk 148/92",
/// "pols 71", "glucose 7,8 mmol/l", "temp 37.8 on the thermometer").
class Reading {
  const Reading(
    this.kind,
    this.value, {
    this.lower,
    this.afterMeal = false,
    this.at,
    this.entryId,
    this.time,
    this.fasting = false,
    this.position,
    this.arm,
  });

  final ReadingKind kind;

  /// The systolic pressure (mmHg), the pulse (beats per minute), glucose
  /// (mmol/L) or the temperature (°C).
  final double value;

  /// The diastolic pressure, for blood pressure.
  final double? lower;

  /// Glucose measured after eating ("2 uur na het eten").
  final bool afterMeal;

  /// When it was written: the time of its entry.
  final DateTime? at;
  final String? entryId;

  /// The part of the day the words give ("this morning"); null when they
  /// give none.
  final ReadingTime? time;

  /// Measured fasting ("nuchter", "before breakfast").
  final bool fasting;

  /// Sitting, standing or lying, when the words say so.
  final ReadingPosition? position;

  /// "left" or "right": the arm a blood pressure was taken on, when the
  /// user said so on the receipt.
  final String? arm;

  /// The part of the day: what the words say, or else the time of the
  /// entry (before 12 morning, from 17 evening, from 23 or before 5
  /// night).
  ReadingTime? get partOfDay {
    if (time != null) return time;
    final h = at?.hour;
    if (h == null) return null;
    if (h >= 23 || h < 5) return ReadingTime.night;
    if (h < 12) return ReadingTime.morning;
    if (h < 17) return ReadingTime.afternoon;
    return ReadingTime.evening;
  }

  Reading inEntry(Chat chat) => Reading(
    kind,
    value,
    lower: lower,
    afterMeal: afterMeal,
    at: chat.createdAt,
    entryId: chat.id,
    time: time,
    fasting: fasting,
    position: position,
    arm: arm,
  );

  @override
  bool operator ==(Object other) =>
      other is Reading &&
      other.kind == kind &&
      other.value == value &&
      other.lower == lower &&
      other.afterMeal == afterMeal &&
      other.at == at &&
      other.entryId == entryId &&
      other.time == time &&
      other.fasting == fasting &&
      other.position == position &&
      other.arm == arm;

  @override
  int get hashCode => Object.hash(
    kind,
    value,
    lower,
    afterMeal,
    at,
    entryId,
    time,
    fasting,
    position,
    arm,
  );

  /// "blood pressure 148/92", "glucose 7.8": for tests and debugging.
  @override
  String toString() => switch (kind) {
    ReadingKind.bloodPressure => 'blood pressure ${Readings.number(this)}',
    ReadingKind.pulse => 'pulse ${Readings.number(this)}',
    ReadingKind.glucose =>
      'glucose ${Readings.number(this)}${afterMeal ? ' after eating' : ''}',
    ReadingKind.temperature => 'temperature ${Readings.number(this)}',
  };
}

/// The readings of one kind in a period: the latest, how many, the
/// average, and every reading for the chart and the report.
class ReadingSummary {
  ReadingSummary(this.kind, List<Reading> readings)
    : readings = [...readings]
        ..sort((a, b) => (a.at ?? DateTime(0)).compareTo(b.at ?? DateTime(0)));

  final ReadingKind kind;

  /// Oldest first.
  final List<Reading> readings;

  int get count => readings.length;
  Reading get latest => readings.last;

  /// The average of the period, as a reading.
  Reading get average {
    double mean(Iterable<double> xs) =>
        xs.fold<double>(0, (a, b) => a + b) / xs.length;
    final lowers = readings.map((r) => r.lower).whereType<double>();
    return Reading(
      kind,
      mean(readings.map((r) => r.value)),
      lower: lowers.isEmpty ? null : mean(lowers),
    );
  }

  /// The highest reading.
  Reading get highest => readings.reduce((a, b) => b.value > a.value ? b : a);

  /// One summary per kind, in a fixed order, for kinds with readings.
  static List<ReadingSummary> of(Iterable<Reading> readings) => [
    for (final kind in ReadingKind.values)
      if (readings.where((r) => r.kind == kind).toList() case final list
          when list.isNotEmpty)
        ReadingSummary(kind, list),
  ];
}

/// Finds health readings in what the user wrote: blood pressure, pulse
/// (resting heart rate), blood glucose in mmol/L and body temperature,
/// with Dutch decimal commas.
///
/// Strict on purpose, since a wrong number in a doctor report is worse
/// than a missing one: a number counts only with a word that says what it
/// is in the same sentence (or its unit), and only within a plausible
/// range. Dates ("28/11"), scores ("3/10", "6 op 10"), times ("07.15 u"),
/// distances, doses ("500 mg"), targets ("onder de 7"), ranges ("4 tot 7"),
/// questions ("is 148/92 too high?"), hypotheticals ("als mijn suiker boven
/// 10 komt") and a heart rate during exercise ("avg HR 158") are left out.
class Readings {
  const Readings._();

  // Sentences (and messages); a full stop between digits is a decimal
  // ("7.8").
  static final RegExp _sentence = RegExp(
    r'(?:[^.!?\n\u2029]|(?<=\d)\.(?=\d))+[.!?]*',
  );

  // Clauses of a question: ", is that too high?" is the question, what
  // comes before it a statement. A comma before a digit is a decimal.
  static final RegExp _clauseBreak = RegExp(r',(?!\d)|;');

  static const String _num = r'(\d{1,3}(?:[.,]\d{1,2})?)';

  static final RegExp _bpSlash = RegExp(
    r'(?<![\d/.,:])(\d{2,3})\s?/\s?(\d{2,3})(?![\d/]|[.,:]\d)',
  );
  static final RegExp _bpWords = RegExp(
    r'(?<![\d/.,:])(\d{2,3})\s(?:over|op)\s(\d{2,3})(?![\d/]|[.,:]\d)',
  );

  /// Says a slash pair is a blood pressure.
  static final RegExp _bpContext = RegExp(
    r'\b(blood ?pressure|bp|bd|bloeddruk\w*|rr|tensie|mm ?hg|bovendruk|'
    r'onderdruk|systol\w*|diastol\w*|pols|pulse|hartslag|heart ?rate|'
    r'gemeten|measured|meting|metingen|reading|readings)\b',
  );

  /// Says "152 over 94" is a blood pressure.
  static final RegExp _bpStrict = RegExp(
    r'\b(blood ?pressure|bp|bd|bloeddruk\w*|rr|tensie|mm ?hg|bovendruk|'
    r'onderdruk)\b',
  );

  static final RegExp _pulseBefore = RegExp(
    r'\b(resting (?:heart ?rate|hr|pulse)|rusthartslag|hartslag in rust|'
    r'heart ?rate|hartslag|polsslag|pols|pulse(?: rate)?|hr)$',
  );
  static final RegExp _pulseAfter = RegExp(
    r'^\s?(bpm|b\.p\.m\.?|slagen per minuut|slagen per min|slagen/min|'
    r'beats per minute|beats a minute)(?!\w)',
  );
  static final RegExp _resting = RegExp(r'\b(resting|rust\w*|in rust)\b');

  /// A heart rate during or right after exercise is not a resting pulse.
  static final RegExp _exercise = RegExp(
    r'\b(avg|average|gem|gemiddeld\w*|max\w*|peak|piek|tijdens|during|'
    r'zone ?\d|threshold|drempel|run|runs|running|ran|jog\w*|rit|ride|'
    r'cycl\w*|fiets\w*|workout|training|getraind|race|tempo|intervals?|'
    r'interval\w*|hardlo\w*|gelopen|sprint\w*|gym|session|sessie|km|k|'
    r'miles?|marathon|parkrun|wedstrijd|match|game|spinning|zwem\w*|'
    r'swim\w*|klim\w*|climb\w*|wandel\w*|walk\w*|squash|tennis|voetbal\w*|'
    r'football)\b|\d ?(?:k|km|kms|mi|miles?)\b',
  );

  static final RegExp _glucoseBefore = RegExp(
    r'\b(bloedsuiker\w*|blood ?sugars?|blood glucose|glucose\w*|'
    r'suiker(?:spiegel|waarde)?s?|sugars?|bg)$',
  );
  static final RegExp _glucoseAfter = RegExp(
    r'^\s?mmol(?!\s?/\s?mol)(?:\s?/\s?l(?!\w))?(?![\w/])',
  );
  static final RegExp _afterMeal = RegExp(
    r'\b(na het (eten|ontbijt|avondeten)|na de (maaltijd|lunch)|'
    r'after (eating|meals?|a meal|my meal|breakfast|lunch|dinner)|'
    r'postprandial)\b',
  );

  static final RegExp _temperatureBefore = RegExp(
    r'\b(temperatuur|temperature|temp|koorts|fever|verhoging|thermometer)$',
  );
  static final RegExp _temperatureAfter = RegExp(
    r'^\s?(°\s?c?|graden(?: celsius)?|degrees(?: c(?:elsius)?)?|c(?!\w)|'
    r'(?:on|op) (?:the|my|de|mijn) thermometer)',
  );
  static final RegExp _temperatureContext = RegExp(
    r'\b(temperatuur|temperature|temp|koorts\w*|fever\w*|verhoging|'
    r'thermometer)\b',
  );

  /// Graden of the weather or of a joint, not of the body.
  static final RegExp _notBody = RegExp(
    r'\b(buiten|outside|outdoors|weather|weerbericht|zon|sun\w*|hitte|'
    r'heat\w*|hot day|warm weer|tropisch\w*|schaduw|shade|bad|bath|douche|'
    r'shower|water|kamer|room|oven|koelkast|fridge|sauna|buig\w*|bend\w*|'
    r'bent|hoek|angle|flex\w*|strek\w*|extend\w*|rotat\w*|draai\w*)\b',
  );

  /// Words that can stand between what is measured and its number:
  /// "glucose nuchter 6,9", "pols vanochtend 71", "hartslag in rust 52".
  static final Set<String> _filler =
      '''
    is was were are of van op at around rond rondom ongeveer about approx
    approximately ca circa nuchter fasting vanochtend vanmorgen vanmiddag
    vanavond vannacht this morning evening afternoon today vandaag tonight
    gisteren yesterday gemeten measured reading meting level levels waarde nu
    now weer again still nog steeds rate in rust bij het opstaan on waking
    before breakfast voor ontbijt net just my mijn me de the a een says said
    zegt showed shows toont gaf gave staat stond zat came out kwam uit 's
    ochtends morgens avonds ook also dus so only maar right when i woke up
    wakker werd first thing eerst thermometer reads read
'''
          .trim()
          .split(RegExp(r'\s+'))
          .toSet();

  /// Phrases that can stand there too: a time ("om 07.15 u") or a meal
  /// ("2 uur na het eten").
  static final RegExp _fillerPhrase = RegExp(
    r'\b(?:om|at) \d{1,2}[.:]\d{2}(?: ?(?:u|uur|h|am|pm)(?!\w))?|'
    r'\b\d(?:[.,]5)? ?(?:uur|hours?|h) (?:na|after) (?:het|de|a|my|the)? ?'
    r'(?:eten|ontbijt|maaltijd|lunch|avondeten|eating|meals?|breakfast|'
    r'dinner)\b|'
    r'\b(?:na|after) (?:het|de|a|my|the)? ?(?:eten|ontbijt|maaltijd|lunch|'
    r'avondeten|eating|meals?|breakfast|dinner)\b',
  );

  /// What makes a number not a measured value: a target or limit ("onder
  /// de 7", "below 135/85"), the end of a range ("4 tot 7"), a negation.
  static final RegExp _notAValue = RegExp(
    r'(?:\b(?:onder|boven|below|above|under|over|beneath|less than|'
    r'more than|higher than|lower than|hoger dan|lager dan|meer dan|'
    r'minder dan|max(?:imaal|imum)?|min(?:imaal|imum)?|tot|to|up to|'
    r'tussen|between|target|doel|streef\w*|norm\w*|aim(?:ing)? for|'
    r'should be|moet|from|vanaf|(?:geen|niet|no|not|never|nooit)'
    r'(?:\s(?:even|eens|zelfs|ook|meer|al|quite|really))?)|[<>≤≥]|'
    r'\d\s?(?:en|and|-|–|to|tot))\s*(?:de|het|the|a|een|:)?\s*$',
  );

  /// Not a value either: the start of a range ("4 tot 7", "4-7").
  static final RegExp _rangeAfter = RegExp(r'^\s?(?:-|–|tot|to|en|and)\s?\d');

  /// A unit that is not a reading's: "5,4 km", "500 mg", "3 dagen".
  static final RegExp _otherUnit = RegExp(
    r'^\s?(?:km|kms|k|m|mi|miles?|meters?|kg|kilo\w*|g|gr|gram\w*|mg|mcg|'
    r'µg|ml|cl|l|liter\w*|%|min|mins|minutes?|minuten|minuutjes|uur|u|'
    r'h|hrs?|hours?|sec\w*|s|seconden|dagen|dag|days?|weken|week|weeks?|'
    r'maanden|maand|months?|jaar|jaren|years?|keer|x|times|stappen|steps|'
    r'kcal|cal|calorie\w*|euro|eur|€|pagina\w*|blz|pages?|klont\w*|'
    r'lepel\w*|theelepel\w*|schep\w*|spoons?|teaspoons?|tsp|cubes?|'
    r'sachets?|zakje\w*|stuks?|pieces?|tabletten|tablets?|pillen|pills?|'
    r'units?|eenheden|ie|iu|mmol\s?/\s?mol|mg\s?/\s?dl|van de|op de|out of|'
    r'/\s?10)(?!\w)',
  );

  /// Not something measured now: "if my sugar goes over 10", "should I
  /// check my blood pressure", "doel 140/90".
  static final RegExp _hypothetical = RegExp(
    r"\b(if|als|zodra|once|unless|tenzij|should|would|could|zou|zouden|"
    r"target|doel|streef\w*|aim|goal|plan|planning|going to|gonna|will|"
    r"morgen|tomorrow)\b",
  );

  static double _parse(String s) => double.parse(s.replaceAll(',', '.'));

  // ------------------------------------------------------------ context

  static final Map<ReadingTime, RegExp> _times = {
    ReadingTime.morning: RegExp(
      r"\b(mornings?|this am|vanochtend|vanmorgen|ochtend\w*|morgens|"
      r"sochtends|smorgens|bij het opstaan|na het opstaan|on waking|"
      r"when i woke up|woke up|wakker|first thing|before breakfast|"
      r"voor (?:het )?ontbijt)\b",
    ),
    ReadingTime.afternoon: RegExp(
      r"\b(afternoons?|vanmiddag|middags?|smiddags|after lunch|"
      r"na de lunch)\b",
    ),
    ReadingTime.evening: RegExp(
      r"\b(evenings?|tonight|vanavond|avond\w*|savonds|before bed|"
      r"bedtime|before sleeping|voor het slapen\w*)\b",
    ),
    ReadingTime.night: RegExp(
      r"\b(night|vannacht|nacht|nachts|snachts|middle of the night)\b",
    ),
  };

  static final Map<ReadingPosition, RegExp> _positions = {
    ReadingPosition.sitting: RegExp(
      r'\b(sitting|seated|sat down|zittend\w*|in zit)\b',
    ),
    // "Als ik rechtsta" (Belgian Dutch), "net opgestaan", "als ik opsta",
    // "when I stand up".
    ReadingPosition.standing: RegExp(
      r'\b(standing|stood(?: up)?|stand(?:s|ing)? up|when i stand|on standing|'
      r'upright|staand\w*|staan|sta ik|ik sta|rechtsta\w*|recht te staan|'
      r'rechtop|opgestaan|opsta)\b',
    ),
    ReadingPosition.lying: RegExp(
      r'\b(lying(?: down)?|laying(?: down)?|lay down|liggend\w*)\b',
    ),
  };

  static final RegExp _asPosition = RegExp(
    r'\b(als|wanneer|when|if) (ik|i) (recht)?(sta|stand|opsta|lig|zit|sit|lie)\w*',
  );

  static const String _positionWord =
      r'(lying(?: down)?|laying(?: down)?|liggend\w*|sitting|seated|'
      r'zittend\w*|standing|staand\w*|upright|rechtop)';
  static final RegExp _positionBefore = RegExp(
    '(^|[\\s,;])$_positionWord[:\\s]*\$',
  );
  static final RegExp _positionAfter = RegExp('^\\s*$_positionWord\\b');

  static final RegExp _fasting = RegExp(
    r'\b(fasting|nuchter|before breakfast|voor (?:het )?ontbijt|'
    r'empty stomach|lege maag|before eating|voor het eten)\b',
  );

  /// Parts of a statement for its context words: "135/85 this morning,
  /// 128/80 this evening" are two.
  static final RegExp _contextBreak = RegExp(
    r',(?!\d)|;|\s(?:and|en|but|maar|then|daarna|dan)\s',
  );

  /// What the words around a reading at [start] in [unit] say about when
  /// and how it was measured: its own part of the statement first, then
  /// the nearest word before it, then the first after it.
  static T? _contextOf<T>(Map<T, RegExp> words, String unit, int start) {
    final hits = <(int, T)>[
      for (final e in words.entries)
        for (final m in e.value.allMatches(unit)) (m.start, e.key),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    if (hits.isEmpty) return null;
    var from = 0;
    var to = unit.length;
    for (final b in _contextBreak.allMatches(unit)) {
      if (b.end <= start) from = b.end;
      if (b.start > start) {
        to = b.start;
        break;
      }
    }
    for (final (at, value) in hits) {
      if (at >= from && at < to) return value;
    }
    final before = hits.where((h) => h.$1 < start).lastOrNull;
    return (before ?? hits.first).$2;
  }

  /// [r] with the context the words in [unit] give it.
  static Reading _withContext(Reading r, String unit, int start) {
    final time = _contextOf(_times, unit, start);
    final fasting = _fasting.hasMatch(unit) && !r.afterMeal;
    return Reading(
      r.kind,
      r.value,
      lower: r.lower,
      afterMeal: r.afterMeal,
      time:
          time ??
          (fasting && RegExp(r'breakfast|ontbijt').hasMatch(unit)
              ? ReadingTime.morning
              : null),
      fasting: fasting,
      position:
          r.kind == ReadingKind.bloodPressure || r.kind == ReadingKind.pulse
          ? _contextOf(_positions, unit, start)
          : null,
    );
  }

  /// The readings in [text], in the order they were written; the same
  /// reading twice counts once.
  static List<Reading> find(String text) {
    final found = <(int, Reading)>[];
    final normalized = text.toLowerCase().replaceAll('’', "'");
    for (final m in _sentence.allMatches(normalized)) {
      final sentence = m.group(0)!;
      if (sentence.trim().endsWith('?')) {
        // Only the clauses before the question itself.
        final clauses = sentence.split(_clauseBreak);
        var offset = m.start;
        for (final clause in clauses.take(clauses.length - 1)) {
          found.addAll(_inUnit(clause, offset));
          offset += clause.length + 1;
        }
      } else {
        found.addAll(_inUnit(sentence, m.start));
      }
    }
    found.sort((a, b) => a.$1.compareTo(b.$1));
    final out = <Reading>[];
    for (final (_, r) in found) {
      if (!out.contains(r)) out.add(r);
    }
    return out;
  }

  /// The readings in one statement, with where each starts in the text.
  static List<(int, Reading)> _inUnit(String unit, int offset) {
    final out = <(int, Reading)>[];
    final used = <int>{};
    bool free(int start, int end) {
      for (var i = start; i < end; i++) {
        if (used.contains(i)) return false;
      }
      return true;
    }

    void use(int start, int end) {
      for (var i = start; i < end; i++) {
        used.add(i);
      }
    }

    // What comes before a number in the statement: a plan or an "if" says
    // it is not a measurement; a limit or a negation right before it says
    // it is not a value.
    bool measured(int start) {
      // "Als ik rechtsta", "when I stand up": how, not an "if".
      final before = unit.substring(0, start).replaceAll(_asPosition, ' ');
      return !_hypothetical.hasMatch(before) && !_notAValue.hasMatch(before);
    }

    bool plainNumber(int end) {
      final after = unit.substring(end);
      return !_otherUnit.hasMatch(after) &&
          !_rangeAfter.hasMatch(after) &&
          !RegExp(r'^\s?[:.]\d').hasMatch(after);
    }

    // Blood pressure: "148/92" with a word for it in the statement, or
    // "152 over 94" with "bloeddruk" in it.
    for (final (pattern, context) in [
      (_bpSlash, _bpContext),
      (_bpWords, _bpStrict),
    ]) {
      if (!context.hasMatch(unit)) continue;
      for (final b in pattern.allMatches(unit)) {
        // "120/80 mmHg" is fine; "12/10 km" is not.
        if (!free(b.start, b.end) ||
            !measured(b.start) ||
            !plainNumber(b.end)) {
          continue;
        }
        final s = double.parse(b.group(1)!);
        final d = double.parse(b.group(2)!);
        if (s < 70 || s > 260 || d < 40 || d > 160 || s <= d) continue;
        use(b.start, b.end);
        out.add((
          offset + b.start,
          _withContext(
            Reading(ReadingKind.bloodPressure, s, lower: d),
            unit,
            b.start,
          ),
        ));
      }
    }

    // Single numbers, with what they are before ("pols 71") or after
    // ("71 bpm", "7,8 mmol", "38,2 graden").
    final numbers = RegExp('(?<![\\d/.,:])$_num(?![\\d/]|[.,]\\d)');
    final bodyTemperature = !_notBody.hasMatch(unit);
    final temperatureWords =
        bodyTemperature && _temperatureContext.hasMatch(unit);
    for (final n in numbers.allMatches(unit)) {
      if (!free(n.start, n.end) || !measured(n.start)) continue;
      final raw = n.group(1)!;
      final value = _parse(raw);
      final decimals = raw.contains(RegExp('[.,]'))
          ? raw.split(RegExp('[.,]')).last.length
          : 0;
      final before = _contextBefore(unit.substring(0, n.start));
      final after = unit.substring(n.end);
      final kind = _pulseAfter.hasMatch(after)
          ? ReadingKind.pulse
          : _glucoseAfter.hasMatch(after)
          ? ReadingKind.glucose
          : _temperatureAfter.hasMatch(after)
          ? (bodyTemperature ? ReadingKind.temperature : null)
          : !plainNumber(n.end)
          ? null
          : before?.kind ??
                // "Koorts vannacht, vanochtend nog 37,9."
                (temperatureWords && decimals == 1
                    ? ReadingKind.temperature
                    : null) ??
                // "Pols 128 als ik rechtsta, liggend 72": the second pulse
                // of a standing and lying pair.
                (out.any((o) => o.$2.kind == ReadingKind.pulse) &&
                        (_positionBefore.hasMatch(unit.substring(0, n.start)) ||
                            _positionAfter.hasMatch(after))
                    ? ReadingKind.pulse
                    : null);
      if (kind == null) continue;
      final ok = switch (kind) {
        ReadingKind.pulse =>
          decimals == 0 &&
              value >= 30 &&
              value <= 220 &&
              // Not during exercise, unless it says resting.
              (!_exercise.hasMatch(unit) ||
                  _resting.hasMatch('${before?.words}')),
        ReadingKind.glucose =>
          value >= 1.5 &&
              value <= 35 &&
              (decimals <= 1 || _glucoseAfter.hasMatch(after)),
        ReadingKind.temperature =>
          value >= 34 && value <= 43 && decimals <= 1 && bodyTemperature,
        ReadingKind.bloodPressure => false,
      };
      if (!ok) continue;
      use(n.start, n.end);
      out.add((
        offset + n.start,
        _withContext(
          Reading(
            kind,
            value,
            afterMeal: kind == ReadingKind.glucose && _afterMeal.hasMatch(unit),
          ),
          unit,
          n.start,
        ),
      ));
    }
    return out;
  }

  /// What the words right before a number say it is ("glucose" in
  /// "glucose nuchter 6,9", "resting hr" in "resting HR 48"), with the
  /// words in between; null when anything else stands between them.
  static ({ReadingKind kind, String words})? _contextBefore(String before) {
    var rest = before.trimRight();
    final skipped = <String>[];
    for (var i = 0; i < 8; i++) {
      // A time or a meal in between: "glucose om 07.15 u 6,9".
      final phrase = _fillerPhrase.allMatches(rest).lastOrNull;
      if (phrase != null && phrase.end == rest.length) {
        skipped.add(phrase.group(0)!);
        rest = rest.substring(0, phrase.start).trimRight();
        continue;
      }
      rest = rest.replaceFirst(RegExp(r'[:=\-~±"(]+$'), '').trimRight();
      for (final (kind, name) in [
        (ReadingKind.pulse, _pulseBefore),
        (ReadingKind.glucose, _glucoseBefore),
        (ReadingKind.temperature, _temperatureBefore),
      ]) {
        if (name.firstMatch(rest) case final m?) {
          return (kind: kind, words: [m.group(0)!, ...skipped].join(' '));
        }
      }
      final last = RegExp(r"[\w']+$").firstMatch(rest);
      if (last == null || !_filler.contains(last.group(0))) return null;
      skipped.add(last.group(0)!);
      rest = rest.substring(0, last.start).trimRight();
    }
    return null;
  }

  /// The readings in [entries] (all their user messages, through
  /// [textOf]), each with its entry's time, oldest first. [skip] leaves
  /// entries out (about a child: not the user's own readings).
  static List<Reading> fromEntries(
    Iterable<Chat> entries, {
    required String Function(Chat) textOf,
    bool Function(Chat)? skip,
  }) {
    final out = <Reading>[];
    for (final c in entries) {
      if (skip?.call(c) ?? false) continue;
      final seen = <Reading>{};
      // What the user took off or added on the receipt counts too.
      for (final r in EntryCorrections.readingsOf(c.id, find(textOf(c)))) {
        // The same reading written twice in one entry counts once.
        if (seen.add(r)) out.add(r.inEntry(c));
      }
    }
    out.sort((a, b) => a.at!.compareTo(b.at!));
    return out;
  }

  // ---------------------------------------------------------------- format

  /// [value] rounded the way it is shown: whole numbers for blood pressure
  /// and pulse, one decimal for glucose and temperature.
  static double rounded(ReadingKind kind, double value) => switch (kind) {
    ReadingKind.bloodPressure || ReadingKind.pulse => value.roundToDouble(),
    _ => (value * 10).round() / 10,
  };

  /// "148/92", "71", "7.8" ("7,8" in Dutch), without a unit.
  static String number(Reading r, {String languageCode = 'en'}) {
    String decimal(double v) =>
        LocalFormat.decimal(rounded(r.kind, v), locale: languageCode);

    return switch (r.kind) {
      ReadingKind.bloodPressure =>
        '${r.value.round()}/${r.lower?.round() ?? '?'}',
      ReadingKind.pulse => '${r.value.round()}',
      ReadingKind.glucose || ReadingKind.temperature => decimal(r.value),
    };
  }

  static final RegExp _diabetes = RegExp(
    r'diabet|suiker',
    caseSensitive: false,
  );

  /// The long-term condition glucose readings belong to ("Diabetes type
  /// 2"), if the user has one.
  static String? glucoseCondition(Iterable<String> conditions) =>
      conditions.where(_diabetes.hasMatch).firstOrNull;
}
