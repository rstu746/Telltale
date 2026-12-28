import 'package:advice_log/models/classification.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/services/levels.dart';
import 'package:advice_log/services/text_utils.dart';

/// Rule-based, fully offline classifier.
///
/// Used when no language model is configured, or as a fallback when the model
/// returns something unusable.
class LocalClassifier {
  /// When two domains score equally, the more specific one wins.
  static const List<HealthDomain> _priority = [
    HealthDomain.heart,
    HealthDomain.injury,
    HealthDomain.headache,
    HealthDomain.respiratory,
    HealthDomain.digestive,
    HealthDomain.skin,
    HealthDomain.sleep,
    HealthDomain.mental,
    HealthDomain.medication,
    HealthDomain.pain,
    HealthDomain.nutrition,
    HealthDomain.fitness,
    HealthDomain.general,
  ];

  static const Map<String, String> _bodyParts = {
    'lower back': 'Lower back',
    'upper back': 'Upper back',
    'onderrug': 'Lower back',
    'back': 'Back',
    'rug': 'Back',
    'neck': 'Neck',
    'nek': 'Neck',
    'shoulder': 'Shoulder',
    'schouder': 'Shoulder',
    'knee': 'Knee',
    'knie': 'Knee',
    'shin': 'Shin',
    'shins': 'Shin',
    'scheen': 'Shin',
    'scheenbeen': 'Shin',
    'achilles': 'Achilles',
    'achillespees': 'Achilles',
    'calf': 'Calf',
    'calves': 'Calf',
    'kuit': 'Calf',
    'kuiten': 'Calf',
    'hamstring': 'Hamstring',
    'thigh': 'Thigh',
    'bovenbeen': 'Thigh',
    'heel': 'Heel',
    'hiel': 'Heel',
    'rechterknie': 'Knee',
    'linkerknie': 'Knee',
    'rechterenkel': 'Ankle',
    'linkerenkel': 'Ankle',
    'rechterschouder': 'Shoulder',
    'linkerschouder': 'Shoulder',
    'rechterpols': 'Wrist',
    'linkerpols': 'Wrist',
    'rechterarm': 'Arm',
    'linkerarm': 'Arm',
    'rechterheup': 'Hip',
    'linkerheup': 'Hip',
    'ankle': 'Ankle',
    'enkel': 'Ankle',
    'wrist': 'Wrist',
    'pols': 'Wrist',
    'hip': 'Hip',
    'heup': 'Hip',
    'elbow': 'Elbow',
    'elbows': 'Elbow',
    'elleboog': 'Elbow',
    'ellebogen': 'Elbow',
    'foot': 'Foot',
    'feet': 'Foot',
    'voeten': 'Foot',
    'voet': 'Foot',
    'hand': 'Hand',
    'finger': 'Finger',
    'fingers': 'Finger',
    'vinger': 'Finger',
    'vingers': 'Finger',
    'thumb': 'Finger',
    'duim': 'Finger',
    'toe': 'Foot',
    'toes': 'Foot',
    'teen': 'Foot',
    'tenen': 'Foot',
    'arm': 'Arm',
    'leg': 'Leg',
    'benen': 'Leg',
    'mijn been': 'Leg',
    'jaw': 'Jaw',
    'tooth': 'Tooth',
    'teeth': 'Tooth',
    'kies': 'Tooth',
    'ear': 'Ear',
    'oor': 'Ear',
    'eye': 'Eye',
    'oog': 'Eye',
    'groin': 'Groin',
    'liezen': 'Groin',
    'liesstreek': 'Groin',
    'joint': 'Joint',
    'muscle': 'Muscle',
    'spier': 'Muscle',
  };

  /// Friendlier labels for matched keywords.
  static const Map<String, String> _tagLabels = {
    'sleep': 'Poor sleep',
    'slept': 'Poor sleep',
    'woke': 'Poor sleep',
    'waking': 'Poor sleep',
    'awake': 'Poor sleep',
    'restless': 'Poor sleep',
    'sleepless': 'Poor sleep',
    'slapen': 'Poor sleep',
    'slaap': 'Poor sleep',
    'sliep': 'Poor sleep',
    'geslapen': 'Poor sleep',
    'wakker': 'Poor sleep',
    'insomnia': 'Insomnia',
    'nightmare': 'Nightmares',
    'nap': 'Napping',
    'head hurts': 'Headache',
    'head is hurting': 'Headache',
    'head is pounding': 'Headache',
    'head pounding': 'Headache',
    'pounding head': 'Headache',
    'head is banging': 'Headache',
    'head banging': 'Headache',
    'banging head': 'Headache',
    'head is thumping': 'Headache',
    'thumping head': 'Headache',
    'head is aching': 'Headache',
    'head aching': 'Headache',
    'aching head': 'Headache',
    'head is throbbing': 'Headache',
    'throbbing head': 'Headache',
    'side of my head': 'Headache',
    'band around my head': 'Headache',
    'sore head': 'Headache',
    'splitting head': 'Headache',
    'head is killing': 'Headache',
    'head is sore': 'Headache',
    'hoofd bonkt': 'Headache',
    'bonzend hoofd': 'Headache',
    'pijn in mijn hoofd': 'Headache',
    'hoofd doet pijn': 'Headache',
    'wiped out': 'Fatigue',
    'knackered': 'Fatigue',
    'worn out': 'Fatigue',
    'no energy': 'Fatigue',
    'zero energy': 'Fatigue',
    'run down': 'Fatigue',
    'geen energie': 'Fatigue',
    'doodmoe': 'Fatigue',
    'uitgeput': 'Fatigue',
    'feverish': 'Fever',
    'shivering': 'Fever',
    'shivers': 'Fever',
    'shivery': 'Fever',
    'chills': 'Fever',
    'high temperature': 'Fever',
    'a temperature': 'Fever',
    'my temperature': 'Fever',
    'temperature was': 'Fever',
    'rillerig': 'Fever',
    'rillingen': 'Fever',
    'verhoging': 'Fever',
    'tired': 'Fatigue',
    'fatigue': 'Fatigue',
    'exhausted': 'Fatigue',
    'drowsy': 'Fatigue',
    'moe': 'Fatigue',
    'vermoeid': 'Fatigue',
    'anxious': 'Anxiety',
    'anxiety': 'Anxiety',
    'nervous': 'Anxiety',
    'worried': 'Anxiety',
    'scared': 'Anxiety',
    'afraid': 'Anxiety',
    'angst': 'Anxiety',
    'panic': 'Panic',
    'paniek': 'Panic',
    'stress': 'Stress',
    'stressed': 'Stress',
    'overwhelmed': 'Stress',
    'burnout': 'Burnout',
    'gestrest': 'Stress',
    'sad': 'Low mood',
    'nergens zin in': 'Low mood',
    'humeur': 'Low mood',
    'triestig': 'Low mood',
    'wenen': 'Low mood',
    'huilen': 'Low mood',
    'no interest': 'Low mood',
    'weepy': 'Low mood',
    'really down': 'Low mood',
    'so down': 'Low mood',
    'zo down': 'Low mood',
    'echt down': 'Low mood',
    'feeling low': 'Low mood',
    'really low': 'Low mood',
    'teary': 'Low mood',
    'tearful': 'Low mood',
    'huilerig': 'Low mood',
    'in een dip': 'Low mood',
    'gespannen': 'Stress',
    'gestresst': 'Stress',
    'piekeren': 'Worrying',
    'worrying': 'Worrying',
    'hay fever': 'Hay fever',
    'hayfever': 'Hay fever',
    'hooikoorts': 'Hay fever',
    'blocked nose': 'Cold / flu',
    'neus zit dicht': 'Cold / flu',
    'neus loopt': 'Cold / flu',
    'sneezing': 'Cold / flu',
    'niezen': 'Cold / flu',
    'wheezy': 'Wheezing',
    'depressed': 'Low mood',
    'depression': 'Low mood',
    'feeling down': 'Low mood',
    'feel down': 'Low mood',
    'low mood': 'Low mood',
    'crying': 'Low mood',
    'cried': 'Low mood',
    'somber': 'Low mood',
    'verdrietig': 'Low mood',
    'neerslachtig': 'Low mood',
    'lonely': 'Loneliness',
    'irritable': 'Irritability',
    'mood': 'Mood',
    'headache': 'Headache',
    'hoofdpijn': 'Headache',
    'migraine': 'Migraine',
    'migraineaanval': 'Migraine',
    'migraines': 'Migraine',
    'dizzy': 'Dizziness',
    'dizziness': 'Dizziness',
    'vertigo': 'Dizziness',
    'duizelig': 'Dizziness',
    'numb': 'Numbness',
    'numbness': 'Numbness',
    'tingling': 'Tingling',
    'tingly': 'Tingling',
    'pins and needles': 'Tingling',
    'gevoelloos': 'Numbness',
    'doof gevoel': 'Numbness',
    'werd doof': 'Numbness',
    'voelt doof': 'Numbness',
    'voelde doof': 'Numbness',
    'tintel': 'Tingling',
    'tintelingen': 'Tingling',
    'tintelend': 'Tingling',
    'chest': 'Chest discomfort',
    'borst': 'Chest discomfort',
    'palpitations': 'Palpitations',
    'racing heart': 'Palpitations',
    'hartkloppingen': 'Palpitations',
    'blood pressure': 'Blood pressure',
    'bloeddruk': 'Blood pressure',
    'nausea': 'Nausea',
    'nauseous': 'Nausea',
    'misselijk': 'Nausea',
    'vomit': 'Vomiting',
    'vomiting': 'Vomiting',
    'threw up': 'Vomiting',
    'overgeven': 'Vomiting',
    'diarrhea': 'Diarrhoea',
    'diarrhoea': 'Diarrhoea',
    'diarree': 'Diarrhoea',
    'straight through me': 'Diarrhoea',
    'right through me': 'Diarrhoea',
    'blood when i wipe': 'Blood in stool',
    'blood when wiping': 'Blood in stool',
    'blood on the toilet paper': 'Blood in stool',
    'blood on the paper': 'Blood in stool',
    'blood on the tissue': 'Blood in stool',
    'blood in my poo': 'Blood in stool',
    'blood in my stool': 'Blood in stool',
    'blood in the toilet': 'Blood in stool',
    'blood in the pan': 'Blood in stool',
    'bloody poo': 'Blood in stool',
    'bloody stool': 'Blood in stool',
    'rectal bleeding': 'Blood in stool',
    'bleeding from my bum': 'Blood in stool',
    'bleeding from my bottom': 'Blood in stool',
    'bloed bij het afvegen': 'Blood in stool',
    'bloed op het wc papier': 'Blood in stool',
    'bloed op het toiletpapier': 'Blood in stool',
    'bloed bij de ontlasting': 'Blood in stool',
    'bloed in mijn ontlasting': 'Blood in stool',
    'bloed in de ontlasting': 'Blood in stool',
    'bloed in mijn poep': 'Blood in stool',
    'bloed in de wc': 'Blood in stool',
    'bloed in de pot': 'Blood in stool',
    'bloated': 'Bloating',
    'bloating': 'Bloating',
    'heartburn': 'Heartburn',
    'reflux': 'Heartburn',
    'stomach': 'Stomach ache',
    'buik': 'Stomach ache',
    'maag': 'Stomach ache',
    'cough': 'Cough',
    'coughing': 'Cough',
    'hoest': 'Cough',
    'fever': 'Fever',
    'koorts': 'Fever',
    'throat': 'Sore throat',
    'keel': 'Sore throat',
    'cold': 'Cold / flu',
    'flu': 'Cold / flu',
    'verkouden': 'Cold / flu',
    'asthma': 'Asthma',
    'wheeze': 'Wheezing',
    'rash': 'Rash',
    'uitslag': 'Rash',
    'itch': 'Itching',
    'itchy': 'Itching',
    'jeuk': 'Itching',
    'eczema': 'Eczema',
    'acne': 'Acne',
    'hives': 'Hives',
    'sunburn': 'Sunburn',
    'exercise': 'Workout',
    'workout': 'Workout',
    'gym': 'Workout',
    'training': 'Workout',
    'sporten': 'Workout',
    'sport': 'Workout',
    'run': 'Running',
    'running': 'Running',
    'hardlopen': 'Running',
    'walk': 'Walking',
    'walking': 'Walking',
    'wandelen': 'Walking',
    'steps': 'Walking',
    'cycling': 'Cycling',
    'swim': 'Swimming',
    'weight': 'Weight',
    'gewicht': 'Weight',
    'diet': 'Diet',
    'dieet': 'Diet',
    'eating': 'Eating habits',
    'eten': 'Eating habits',
    'food': 'Eating habits',
    'appetite': 'Appetite',
    'craving': 'Cravings',
    'water': 'Hydration',
    'hydration': 'Hydration',
    'side effect': 'Side effects',
    'bijwerking': 'Side effects',
  };

  /// Words that rate how bad something is. Vague words ("a bit", "licht",
  /// "erg", "bad") are not ratings: "a bit of a headache", "licht in het
  /// hoofd", "niet erg", "a bad night" gave entries a severity nobody gave.
  static const Map<String, int> _severityWords = {
    'unbearable': 5,
    'excruciating': 5,
    'worst': 5,
    'severe': 5,
    'terrible': 5,
    'ondraaglijk': 5,
    'hevig': 5,
    'very bad': 4,
    'awful': 4,
    'horrible': 4,
    'agony': 5,
    'killing me': 4,
    'proper bad': 4,
    'really painful': 4,
    'really sore': 4,
    'vreselijk': 4,
    'verschrikkelijk': 4,
    'heel erg': 4,
    'veel pijn': 4,
    'really bad': 4,
    'intense': 4,
    'moderate': 3,
    'mild': 2,
    'slight': 2,
  };

  /// Every category the entry names by keyword, ignoring symptoms the user
  /// says they don't have.
  Set<HealthDomain> domainsIn(String text, {bool skipNonComplaints = true}) {
    final normalized = TextUtils.normalize(
      skipNonComplaints ? TextUtils.withoutNonComplaints(text) : text,
    );
    final tokens = normalized.isEmpty ? <String>[] : normalized.split(' ');
    return {
      for (final domain in HealthDomain.values)
        if (domain != HealthDomain.general &&
            domain.keywords.any(
              (k) => TextUtils.containsKeyword(normalized, tokens, k),
            ))
          domain,
    };
  }

  /// Body parts named in [text] or in a label, grouped ("rug" and "lower
  /// back" are both the back).
  static Set<String> bodyPartsIn(String text) {
    final normalized = TextUtils.normalize(text);
    final tokens = [
      // "Linkerscheen" is the shin; "voetbal" is not the foot.
      for (final t in normalized.isEmpty ? <String>[] : normalized.split(' '))
        if (!_notParts.hasMatch(t))
          t.replaceFirst(RegExp(r'^(linker|rechter)(?=\w{3})'), ''),
    ];
    String group(String label) =>
        label.toLowerCase().contains('back') ? 'back' : label.toLowerCase();
    return {
      for (final e in _bodyParts.entries)
        if (e.key.contains(' ')
            ? ' $normalized '.contains(' ${e.key} ')
            : tokens.any(
                (t) =>
                    t == e.key ||
                    (t.startsWith(e.key) &&
                        e.key.length >= 3 &&
                        !_exactOnly.contains(e.key) &&
                        t.length - e.key.length <= 5),
              ))
          group(e.value),
      ..._dutchPartsIn(tokens),
    };
  }

  /// Short part words that only count as the whole word ("toetsen" is not
  /// a toe, "teenager" not a teen, "duimen" a gesture).
  static const Set<String> _exactOnly = {
    'toe',
    'toes',
    'teen',
    'tenen',
    'duim',
  };

  /// Words that start like a body part but aren't one.
  static final RegExp _notParts = RegExp(
    r'^(voetbal\w*|rugzak\w*|rugby|enkele|enkeltje\w*|handig\w*|handdoek\w*|'
    r'handel\w*|handtas\w*|armband\w*|armoede|oordop\w*|oorlog\w*|kniesoor|'
    r'heelal|heels|backs|backed|backing|armchair|armour|earl\w*|eyeball|'
    r'footage|football|handle\w*|handy|handful|hipster|shoulda)$',
  );

  /// Body parts in [text] in the order they are mentioned, grouped as in
  /// [bodyPartsIn] ("my back and then my shoulder" -> back, shoulder).
  static List<String> bodyPartsInOrder(String text) {
    final normalized = TextUtils.normalize(text);
    final tokens = normalized.isEmpty ? <String>[] : normalized.split(' ');
    final first = <String, int>{};
    void note(String part, int at) {
      if (!first.containsKey(part) || at < first[part]!) first[part] = at;
    }

    for (final (i, t) in tokens.indexed) {
      for (final part in bodyPartsIn(t)) {
        note(part, i);
      }
    }
    // "Lower back", "mijn been": phrases that a single word doesn't give.
    for (final part in bodyPartsIn(normalized)) {
      if (!first.containsKey(part)) {
        final key = _bodyParts.entries
            .firstWhere(
              (e) =>
                  e.key.contains(' ') &&
                  e.value.toLowerCase().contains(part) &&
                  ' $normalized '.contains(' ${e.key} '),
              orElse: () => const MapEntry('', ''),
            )
            .key;
        final at = key.isEmpty ? -1 : ' $normalized '.indexOf(' $key ');
        note(
          part,
          at < 0
              ? tokens.length
              : normalized.substring(0, at).split(' ').length,
        );
      }
    }
    return [
      for (final e
          in first.entries.toList()..sort((a, b) => a.value.compareTo(b.value)))
        e.key,
    ];
  }

  /// Dutch compounds in labels like "Kniepijn" or "Enkelblessure".
  static Iterable<String> _dutchPartsIn(List<String> tokens) sync* {
    const nl = {
      'knie': 'knee',
      'enkel': 'ankle',
      'pols': 'wrist',
      'nek': 'neck',
      'schouder': 'shoulder',
      'heup': 'hip',
      'rug': 'back',
      'onderrug': 'back',
      'voet': 'foot',
      'elleboog': 'elbow',
      'kaak': 'jaw',
      'oor': 'ear',
      'oog': 'eye',
      'vinger': 'finger',
      'kuit': 'leg',
      'scheen': 'leg',
      'been': 'leg',
      'benen': 'leg',
      'arm': 'arm',
      'lies': 'groin',
    };
    for (final t in tokens) {
      for (final e in nl.entries) {
        if (t.startsWith(e.key) && t.length > e.key.length + 2) yield e.value;
      }
    }
  }

  Classification classify(String text) {
    final normalized = TextUtils.normalize(
      TextUtils.withoutNonComplaints(text),
    );
    final tokens = normalized.isEmpty ? <String>[] : normalized.split(' ');

    final scores = <HealthDomain, int>{};
    final matchedByDomain = <HealthDomain, List<String>>{};
    for (final domain in HealthDomain.values) {
      for (final keyword in domain.keywords) {
        if (TextUtils.containsKeyword(normalized, tokens, keyword)) {
          scores[domain] = (scores[domain] ?? 0) + 1;
          (matchedByDomain[domain] ??= []).add(keyword);
        }
      }
    }

    var best = HealthDomain.general;
    var bestScore = 0;
    for (final domain in _priority) {
      final score = scores[domain] ?? 0;
      if (score > bestScore) {
        best = domain;
        bestScore = score;
      }
    }

    final symptoms = <String>{
      for (final domain in _priority) ...?matchedByDomain[domain],
    }.take(6).toList();

    return Classification(
      domain: best,
      tag: _tagFor(best, matchedByDomain[best] ?? const [], normalized, tokens),
      severity: estimateSeverity(text),
      symptoms: symptoms,
      title: TextUtils.shortTitle(text),
    );
  }

  /// The app's own specific label for [domain] in [text] ("Knee pain").
  String tagFor(HealthDomain domain, String text) {
    final normalized = TextUtils.normalize(
      TextUtils.withoutNonComplaints(text),
    );
    final tokens = normalized.isEmpty ? <String>[] : normalized.split(' ');
    final matched = [
      for (final k in domain.keywords)
        if (TextUtils.containsKeyword(normalized, tokens, k)) k,
    ];
    return _tagFor(domain, matched, normalized, tokens);
  }

  String _tagFor(
    HealthDomain domain,
    List<String> matched,
    String normalized,
    List<String> tokens,
  ) {
    if (domain == HealthDomain.general) return 'General note';

    if (domain == HealthDomain.pain || domain == HealthDomain.injury) {
      for (final entry in _bodyParts.entries) {
        if (TextUtils.containsKeyword(normalized, tokens, entry.key)) {
          return '${entry.value} ${domain == HealthDomain.pain ? 'pain' : 'injury'}';
        }
      }
    }
    if (matched.isEmpty) return 'General note';
    return _tagLabels[matched.first] ?? TextUtils.capitalize(matched.first);
  }

  /// The 0–10 severity from a number the user gave ("7/10", or "about a 6"
  /// after the app asked for one), as typed, or null.
  int? ratedSeverity(String text, {bool askedScale = false}) {
    final words = estimateSeverity(text, askedScale: askedScale);
    final fromWords = estimateSeverity(text.replaceAll(RegExp(r'\d'), ' '));
    // Without digits the number is gone; if the result changes, a number
    // gave it.
    return words != fromWords ? words : null;
  }

  /// Severity from 0 to 10 (10 worst): an "x/10" rating as typed (the
  /// highest when there are several), or else the wording ("unbearable"
  /// 10, "mild" 4). Null if unknown. [askedScale]: the app just asked for a
  /// number from 1 to 10, so "about a 6" counts too. Energy, mood and sleep
  /// ratings ("energie 1/10") are levels, not severities, and are skipped.
  int? estimateSeverity(String text, {bool askedScale = false}) {
    final normalized = TextUtils.normalize(
      Levels.strip(TextUtils.normalize(text)),
    );
    int? rating;
    for (final m in RegExp(
      r'\b(10|[0-9])\s*(?:/|out of|op de|op|van de|van)\s*10\b',
    ).allMatches(normalized)) {
      final v = int.parse(m.group(1)!);
      if (rating == null || v > rating) rating = v;
    }
    if (rating == null && askedScale) {
      final bare = RegExp(
        r'^(?:(?:about|around|maybe|roughly|like|ongeveer|zo n|rond de|een|'
        r'ja|yes|yeah|um|uh|eh|nou) )*(?:a )?(10|[1-9])(?: (?:i think|denk ik|'
        r'or so|ofzo|maybe|misschien))?$|'
        r'\b(?:about|around|roughly|ongeveer|zo n|rond de) (?:a )?(10|[1-9])\b'
        r'(?! ?(?:mile|miles|km|k|uur|hours?|min|minutes|kilo|kg|times|keer|'
        r'days|dagen|weeks|weken|am|pm))',
      ).firstMatch(normalized);
      if (bare != null) rating = int.parse(bare.group(1) ?? bare.group(2)!);
    }
    if (rating != null) return rating.clamp(0, 10);

    final tokens = normalized.split(' ');
    int? best;
    for (final entry in _severityWords.entries) {
      if (TextUtils.containsKeyword(normalized, tokens, entry.key)) {
        if (best == null || entry.value > best) best = entry.value;
      }
    }
    // The words are rated on five steps; the scale is ten.
    return best == null ? null : best * 2;
  }
}
