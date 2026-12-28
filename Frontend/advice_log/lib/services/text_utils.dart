/// Small text helpers shared by the on-device classifier and search.
class TextUtils {
  static final RegExp _nonWord = RegExp(r"[^\p{L}\p{N}/' ]+", unicode: true);
  static final RegExp _spaces = RegExp(r'\s+');

  static const Set<String> stopWords = {
    // English
    'a', 'an', 'the', 'and', 'or', 'but', 'i', 'im', "i'm", 'me', 'my',
    'is', 'am', 'are', 'was', 'were', 'be', 'been', 'it', 'its', "it's",
    'to', 'of', 'in', 'on', 'at', 'for', 'with', 'this', 'that', 'have',
    'has', 'had', 'do', 'did', 'so', 'very', 'really', 'just', 'feel',
    'feeling', 'today', 'got', 'get', 'bit', 'little', 'since', 'from',
    'about', 'after', 'when', 'what', 'some', 'again', 'also', 'not', 'no',
    'yes', 'you', 'your', 'can', 'cant', "can't", 'will', 'would', 'there',
    // Dutch
    'ik', 'een', 'de', 'het', 'en', 'maar', 'mijn', 'ben',
    'heb', 'van', 'op', 'aan', 'met', 'voor', 'dat',
    'die', 'dit', 'niet', 'wel', 'erg', 'heel', 'vandaag', 'sinds', 'al',
  };

  /// Lower-case text with punctuation removed and whitespace collapsed.
  static String normalize(String text) => text
      .toLowerCase()
      .replaceAll('’', "'")
      .replaceAll(_nonWord, ' ')
      .replaceAll(_spaces, ' ')
      .trim();

  // ------------------------------------------------- what isn't a complaint

  static const String _symptom =
      r'(\w*pain|\w*aches?|headaches?|migraines?|cramps?|cramping|nausea|'
      r'sickness|fever|temperature|temp|cough\w*|swelling|swollen|'
      r'(stomach|tummy|gut|buik|maag) ?(stuff|bother|upset|problems?|issues?|trouble|klachten|gedoe)|'
      r'dizz\w*|symptoms?|niggle|\w*pijn|koorts|verhoging|kramp\w*|trouble|problems?|issues?|'
      r'misselijk\w*|hoest\w*|zwelling|duizelig\w*|klachten|migraine)';

  /// "No shin pain", "geen hoofdpijn", "zonder koorts", "not a single
  /// cramp". "No sleep" or "geen energie" are complaints, so only symptoms
  /// count.
  static final RegExp _negated = RegExp(
    r'\b(no|zero|without|not a single|not any|never had|geen|zonder|'
    r'nergens|noch|nor|neither|not|niet|nie|nooit)\s+((?!but\b|maar\b|and\b|en\b|wel\b|only\b|just\b|sure\b|even\b|alleen\b)[\w-]+\s+){0,2}?'
    '$_symptom\\b'
    r'(\s+(op|in|on|around|aan|rond) (de|het|my|mijn|mn|m n|the) \w+)?',
  );

  /// "Knee isn't bad today", "not painful at all", "pain-free", "knie
  /// doet geen pijn meer": a part named to say it doesn't hurt.
  static final RegExp _notHurting = RegExp(
    "\\b((?!$_symptom\\b)\\w+ )?"
    r"(isn'?t|is not|wasn'?t|was not|aren'?t|doesn'?t|does not|"
    r"didn'?t|did not|not|never|niet|nooit)\s+(feel(ing)? |hurt(ing)? |"
    r"really |even |at all |echt |meer )*"
    r"(bad|painful|sore|hurt|hurts|hurting|achy|aching|stiff|an issue|a problem|"
    r"pijnlijk|zeer|stijf|slecht)\b(\s+(at all|anymore|any more|meer|today|now|"
    r"vandaag|nu))*|\b(\w+ )?(pain[- ]?free|pijnvrij)\b",
  );

  /// "Back is fine too", "knie voelt prima": nothing to log, unless a
  /// "but" follows ("back feels better but still sore"). A symptom that
  /// is "ok" ("the pain is ok") is still the symptom.
  static final RegExp _partIsFine = RegExp(
    "\\b(?!$_symptom\\b)(\\w+)\\s+"
    r"(is|are|was|were|feels?|felt|voelt|voelen|voelde|zit|zat)\s+"
    r"((all |also |still |pretty |totally |completely |helemaal |ook |weer |"
    r"gewoon |nu )*)"
    r"(fine|ok|okay|good|great|all right|alright|normal|prima|goed|normaal|"
    r"in orde|top)\b"
    r"(?=\s*(too|as well|again|now|today|ook|weer|nu|vandaag)?\s*([.,;!\n]|$))",
  );

  /// "My manager is a pain in the neck", "een blok aan mijn been",
  /// "het hangt me de keel uit": about a person or a situation, not the
  /// body.
  static final RegExp _bodyIdiom = RegExp(
    // "Back to back meetings" is a busy day, not the back.
    r"\bback[ -]to[ -]back\b|"
    r"\b(is|was|are|were|being|been|s|zijn|what|wat|echt|such)\s+"
    r"((a|an|een|such a|real|right|total|absolute|proper|royal|echte?|"
    r"really|bit of a|beetje)\s+){0,3}"
    r"pain in (the|de|my|mn|mijn|m n) (neck|ass|arse|butt|backside|behind|"
    r"nek|kont|reet)\b|"
    r"\b(een )?blok aan (mijn|mn|m n|het|ons|zijn|haar) been\b|"
    r"\b(hangt|hing|hangen) (me|mij|ons|hem|haar) (de|m n) keel uit\b",
  );

  /// "Not swollen", "niet dik", "not bruised".
  static final RegExp _notSwollen = RegExp(
    r'\b(not|isn t|isnt|wasn t|niet)\s+(very |too |that |really |erg |heel )?'
    r'(swollen|swelling|bruised|inflamed|dik|gezwollen|blauw|ontstoken)\b',
  );

  /// "Headache gone", "de pijn is weg", "cramps have eased".
  static final RegExp _gone = RegExp(
    "\\b(stomach bug|bug|griep|flu|cold|verkoudheid|$_symptom)('s)?"
    r'(\s+(?!but\b|maar\b|and\b|en\b)\w+){0,3}?\s+'
    r'((is |are |has |have |was |helemaal |nu |al )?(all )?(gone(?! (to|for|out|back|up|down))|'
    r'weg|verdwenen|went away|cleared( up)?|vanished|eased off|settled)|'
    // "Is over", not "all over my body".
    r'(is|zijn|was|al|helemaal|weer) over)\b',
  );

  /// A good night ("slept like a log", "5 uur aan een stuk geslapen, dat
  /// was zalig").
  static final RegExp _sleptWell = RegExp(
    r'\b(slept ((pretty|quite|fairly|really|very|so|reasonably) )?'
    r'(well|fine|great|good|ok|okay|alright|soundly|decently)|'
    r'slept (like a log|like a baby|through the night)|'
    r'(best|redelijk|wel) (goed )?geslapen|'
    r'(a )?good night\W?s? sleep|good night\b|decent sleep|'
    r'sleep was (good|great|fine)|(goed|lekker|heerlijk|prima|zalig) '
    r'geslapen|aan een stuk (door )?geslapen|uitgeslapen|lekker uitgerust|'
    r'goed uitgerust|well rested|'
    r'slept (like |about |around |nearly |almost |a good |a solid |a full )?'
    r'(7|8|9|10|11|12) ?(h|hrs?|hours?)|'
    r'(7|8|9|10|11|12) ?(h|hrs?|hours?|uur) (of )?(sleep|slaap|geslapen)|'
    r'slept \d+ ?(h|hrs?|hours?)\W+(which is |that s |thats )?'
    r'(decent|good|fine|great)|slept (right|straight) through|sliep (goed )?door)\b',
  );

  /// Words that look like a body part but aren't: "pols 71" is a pulse,
  /// a "back-up" is not the back, "back home" neither.
  static final RegExp _notBody = RegExp(
    r'\b(pols|hartslag|pulse|heart rate)\s*(van\s*|of\s*|is\s*|was\s*)?\d+|'
    r'\bback[- ]?ups?\b|\bback (home|then|later|to work|at work|in|on track)\b|'
    // A round trip: "walked to work and back", "there and back", "out and
    // back" (not "my neck and back").
    r'\b(to|from) (the |my )?[a-z]+ and back\b|\b(there|out) and back\b|'
    r'\bterug\s?(naar|thuis)\b|'
    // Idioms, not body parts.
    r'\bkeep(ing)? an eye on\b|\boogje in het zeil\b|\bkeep (my|me) head down\b|'
    // Breastfeeding, not the chest.
    r'\baan de borst\b|\bborstvoeding\w*\b|\bbreast ?feed\w*\b|'
    // A normal reading is not a complaint.
    r'\b(blood pressure|bloeddruk|bp|glucose|bloedsuiker|suiker|sugar|pulse|'
    r'hartslag)\b[^.,;!?]{0,30}\b(normal|fine|good|ok|okay|prima|goed|normaal)\b|'
    // A blood pressure in the normal range ("bloeddruk gemeten: 122/78").
    r'\b(blood pressure|bloeddruk|bp)\b[^.;!?]{0,30}?\b(9\d|1[0-3]\d) ?(/|over|op) ?([5-8]\d)\b|'
    // "Voor het slapen", "before bed": a time, not a sleep problem.
    r'\b(voor het slapen\w*|na het slapen|before (bed|sleeping|going to sleep))\b|'
    // "Haven't felt stressed at all."
    r"\b(haven'?t|have not|hasn'?t|not|niet|never) (felt |been |feeling |really )?"
    r"(stressed|anxious|worried|gestrest|angstig|somber)\b|"
    // "Shin splints are back", "back of the thigh", "back to work".
    r"\b(is|are|was|were|'s|'re|it'?s|comes?|came|coming|been) back\b|"
    // "My back again" is the back.
    r'\bback (of|to)\b|'
    r'(?<!\b(?:my|your|his|her|their|lower|upper|the) )\bback again\b|'
    // The weather, not a cold.
    r'\bcold (weather|air|drinks?|water|days?|mornings?|nights?|outside|'
    r'snap|spell|wind|shower|bath|beer|room|office|floor)\b|\bkoud weer\b|'
    // A cause, not a complaint.
    r'\b(from|van het|by|of) (sleeping|slapen)\b|\bslept (funny|wrong|awkward\w*|weird\w*)\b|'
    r'\bgrind\w* (my )?teeth\b|\btandenknarsen\b|'
    r'\b(maak me|maak ik me|making me) geen zorgen\b|\bgeen zorgen\b|'
    r"\b(not|not too|not that|isn'?t|i'?m not) (worried|bothered|concerned)\b|\bno worries\b|"
    // Not ill: "sick of", "call in sick".
    r"\bsick (of|leave|note|day)\b|\b(called|call|calling) in sick\b|"
    // Falling asleep is not a fall; a blood pressure tablet is a medicine.
    r"\b(fell|falling|fall) asleep\b|\bin slaap (gevallen|vallen|viel)\b|\bviel in slaap\b|"
    r"\b(blood pressure|bloeddruk) ?(tablets?|pills?|medicines?|medication|meds|"
    r"pillen|pil|tabletten|medicijnen|verlagers?)\b|\bbloeddrukpil\w*\b|"
    // A question is not a complaint: "should I be worried?"
    r"\b(should|do|must) i (be )?(worried|worry)\b|"
    // "Worried because there's blood": worry about a symptom, not anxiety.
    r"\b((kinda|kind of|a bit|bit|slightly|a little) )?worried (bc|because|cos|coz|cause|omdat)\b|"
    r"\bmoet ik me (zorgen|ongerust)\b|"
    r"\bis that normal or should i worry\b|"
    // "Not like a panic attack", "geen paniekaanval".
    r"\b(not|isn'?t|wasn'?t|geen|niet|never) (really |quite |like |echt |zoals )*(a |an |een )?"
    r"(panic attacks?|paniekaanval\w*|panic)\b|"
    // "Hardly anxious at all", "helemaal niet gestrest".
    r"\b(hardly|barely|nauwelijks|amper|not at all|helemaal niet|niet) (felt |been |feeling |at all |echt )?"
    r"(stressed|anxious|worried|gestrest|angstig|ongerust|bang)\b|"
    // What they did for it, not a complaint: "foam rolled my calves".
    r"\b(foam ?roll(ed|ing)|stretched|massaged|iced|icing) (my |the |both |mn |mijn |de )?\w+\b|"
    // "Tussen de schouderbladen" is the upper back, not the shoulder.
    r"\b(shoulder ?blades?|schouderblad\w*)\b|"
    // Where it hurts to lie, not a sleep problem.
    r"\b(can'?t|cannot|can not|kan niet) (sleep|lie|slapen|liggen) on (that|this|my|the|it)\b|"
    r"\bniet op (die|deze|mijn|mn|m'n) \w+ (liggen|slapen)\b|"
    // Idioms: "hoest me suf" is coughing a lot, not drowsiness.
    r"\b(hoest|hoesten|werk|werken|lach|zoek|pieker|denk|schrik) (ik )?(me|mij|mezelf) "
    r"(suf|rot|een ongeluk|kapot)\b|\bwound up\b|"
    // When something was taken, not a stomach complaint.
    r"\b(on|op) (an |a |een )?(empty|lege) (stomach|maag)\b|"
    r"\b(coffee (machine|maker|shop)|koffie(automaat|machine|zaak))\b|"
    // A request for the list, not a new complaint: "put the tingling on
    // the list", "zet de rugpijn maar op een rijtje voor de huisarts".
    r"\b(put|add|zet|noteer)\b[^.;!?\n]*?\b(on|to|op)\s+(the|my|een|het|de|mijn)\s+"
    r"(list|lijst|lijstje|rijtje)\b[^.;!?\n]*",
  );

  /// [text] with symptoms the user says they don't have (any more) and good
  /// nights blanked out, so keyword rules don't log them as complaints.
  /// Safety checks never use this.
  static final RegExp _burningUp = RegExp(r'\bburning up\b');
  static final RegExp _swollenTummy = RegExp(
    r'\b(swollen|distended|opgezette?) (tummy|belly|stomach|abdomen|buik)\b|'
    r'\b(tummy|belly|stomach|abdomen|buik) (feels |is |looks |voelt |is erg )?'
    r'(swollen|distended|opgezet|gezwollen)\b',
  );

  /// Punctuation said out loud when dictating ("vandaag punt hoofdpijn
  /// achter mijn ogen", "full stop", "komma") written as punctuation,
  /// positions kept. Not "op dat punt", "het punt is" or "38 punt 5".
  static String withoutDictation(String text) => text.replaceAllMapped(
    _dictated,
    (m) => (switch (m[2]!.toLowerCase()) {
      'komma' || 'comma' => ',',
      'vraagteken' || 'question mark' => '?',
      'uitroepteken' || 'exclamation mark' => '!',
      'nieuwe regel' ||
      'new line' ||
      'nieuwe alinea' ||
      'new paragraph' => '\n',
      _ => '.',
    }).padRight(m[2]!.length),
  );

  static final RegExp _dictated = RegExp(
    r'(?<![\d]\s?)(?<!\b(?:het|een|dat|dit|op|ieder|elk|elke|geen|welk|welke|'
    r'zijn|mijn|haar|ons|jouw|je|uw|dood|kook|vries|nul|beslissende|zwakke|'
    r'sterke|goed|goede|eerste|laatste|volgende|ander|andere|the|a|this|'
    r'that|no)\s)(\b(punt|komma|vraagteken|uitroepteken|nieuwe regel|'
    r'nieuwe alinea|full stop|comma|question mark|exclamation mark|new line|'
    r'new paragraph)\b)(?!\s?\d)(?! (van|voor|is|was|uit|waarop|dat|of|'
    r'gezet|gemaakt|scoren|gescoord))',
    caseSensitive: false,
  );

  static final RegExp _cryingFromPain = RegExp(
    r'\b(crying|cried|in tears|tears|huilen|huilde|janken|wenen|in tranen)'
    r' (with|from|of|because of|van|door|om) (the |de |het )?'
    r'(pain|cramps?|hurt\w*|ache|pijn|kramp\w*)\b',
  );
  static final RegExp _nearlyCrying = RegExp(
    r"\b(nearly|almost|close to|on the verge of|could have|could|want to|"
    r"wanted to|bijna|haast|zowat|kon wel|wil wel)( (be|been|start|zitten|te))?"
    r" (crying|cried|cry|in tears|huilen|janken|wenen|in tranen)\b",
  );
  static final RegExp _painSaid = RegExp(
    r"\b(pain\w*|cramp\w*|hurt\w*|aches?|aching|kramp\w*|\w*pijn\w*|"
    r"(10|[1-9]) ?(/|out of|op de|van de) ?10)\b",
  );

  static String withoutNonComplaints(String text) {
    var t = withoutDictation(text).toLowerCase().replaceAll('’', "'");
    for (final r in [
      _bodyIdiom,
      _negated,
      _notHurting,
      _partIsFine,
      _notSwollen,
      _gone,
      _sleptWell,
      _notBody,
    ]) {
      t = t.replaceAllMapped(r, (m) => ' ' * m[0]!.length);
    }
    // "Cramps 8/10 … still nearly crying", "huilen van de pijn": how bad
    // the pain is, not low mood.
    t = t.replaceAllMapped(_cryingFromPain, (m) => ' ' * m[0]!.length);
    if (_painSaid.hasMatch(t)) {
      t = t.replaceAllMapped(_nearlyCrying, (m) => ' ' * m[0]!.length);
    }
    // "Burning up" is a fever, not a burn, and a swollen tummy is bloating,
    // not an injury (same length, so positions hold).
    t = t.replaceAll(_burningUp, 'feverish  ');
    return t.replaceAllMapped(
      _swollenTummy,
      (m) => 'bloated'.padRight(m[0]!.length),
    );
  }

  static final RegExp _negationList = RegExp(
    r"\b(?:no|without|don'?t have|do not have|didn'?t have|haven'?t got|"
    r"not had|never had|geen|zonder|nor|neither)\s+"
    r"([^.;!?\n]*?)(?=\bbut\b|\bmaar\b|\bthough\b|\bjust\b|\balleen\b|"
    r"\bwel\b|[.;!?\n]|$)",
  );
  static final RegExp _listBreak = RegExp(
    r',|/|\bor\b|\bnor\b|\band\b|\bof\b|\bnoch\b|\ben\b',
  );
  static final RegExp _isSymptom = RegExp('$_symptom\\b');
  static final RegExp _leadingFiller = RegExp(
    r'^(any|a|an|the|real|actual|more|enige|echte)\s+',
  );

  /// [text] with each list of symptoms after a "no" blanked out ("no
  /// chest pain or dizziness"), positions kept.
  static String withoutNegatedLists(String text) => text
      .toLowerCase()
      .replaceAll('’', "'")
      .replaceAllMapped(_negationList, (m) => ' ' * m[0]!.length);

  /// The symptoms [text] says the user does not have, as written: "no
  /// chest pain or dizziness" gives ["chest pain", "dizziness"]. Shown on
  /// the receipt as "Not logged", so a no is visibly a no.
  static List<String> negatedSymptoms(String text) {
    final t = text.toLowerCase().replaceAll('’', "'");
    final out = <String>[];
    for (final m in _negationList.allMatches(t)) {
      for (final raw in m[1]!.split(_listBreak)) {
        final part = raw.trim().replaceFirst(_leadingFiller, '').trim();
        if (part.isEmpty || part.split(' ').length > 3) continue;
        if (!_isSymptom.hasMatch(part)) continue;
        if (!out.contains(part)) out.add(part);
      }
    }
    return out;
  }

  static final RegExp _symptomWords = RegExp(
    '\\b($_symptom|tired\\w*|exhaust\\w*|fatigue\\w*|sick|ill|unwell|sore|'
    'hurt\\w*|nauseous|vomit\\w*|diarrh\\w*|bloat\\w*|itch\\w*|rash|'
    'moe|uitgeput|ziek|pijnlijk|jeuk\\w*|overgeven|diarree|opgeblazen)\\b',
  );

  /// [text] names a symptom or feeling unwell ("headache", "tired",
  /// "buikpijn"): a complaint, never a thing to compare with.
  static bool isSymptomWords(String text) =>
      _symptomWords.hasMatch(text.toLowerCase());

  static List<String> tokens(String text) {
    final normalized = normalize(text);
    if (normalized.isEmpty) return const [];
    return normalized.split(' ');
  }

  /// Tokens without stop words, useful for similarity.
  static Set<String> keywords(String text) =>
      tokens(text).where((t) => t.length > 2 && !stopWords.contains(t)).toSet();

  /// Whether [token] is [keyword] or a simple inflection of it
  /// (e.g. "headaches" for "headache", "coughing" for "cough").
  static bool tokenMatches(String token, String keyword) {
    if (token == keyword) return true;
    return keyword.length >= 4 &&
        token.startsWith(keyword) &&
        token.length - keyword.length <= 3;
  }

  /// Whether [keyword] (single or multi-word) occurs in [normalizedText].
  static bool containsKeyword(
    String normalizedText,
    List<String> tokenList,
    String keyword,
  ) {
    if (keyword.contains(' ')) {
      return ' $normalizedText '.contains(' $keyword');
    }
    return tokenList.any((t) => tokenMatches(t, keyword));
  }

  static String capitalize(String text) =>
      text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);

  /// A complaint's label inside a sentence: "with headache", "met
  /// hoofdpijn", "onlangs rugpijn". Names that start with an abbreviation
  /// ("POTS · Dizziness", "IBS") or a person's name ("Crohn's") stay as
  /// they are.
  static String inSentence(String label) {
    if (label.length < 2) return label;
    final first = label.split(RegExp(r'[\s·/]')).first;
    if (first.length > 1 && first[1] != first[1].toLowerCase()) return label;
    if (first.contains("'") || first.contains('’')) return label;
    return label[0].toLowerCase() + label.substring(1);
  }

  /// First sentence of [text], shortened to [maxLength] characters.
  static String shortTitle(String text, {int maxLength = 48}) {
    final clean = text.trim().replaceAll(_spaces, ' ');
    final sentenceEnd = clean.indexOf(RegExp(r'[.!?\n]'));
    var title = sentenceEnd > 0 ? clean.substring(0, sentenceEnd) : clean;
    if (title.length > maxLength) {
      final cut = title.lastIndexOf(' ', maxLength);
      title = '${title.substring(0, cut > 20 ? cut : maxLength)}…';
    }
    return capitalize(title);
  }
}
