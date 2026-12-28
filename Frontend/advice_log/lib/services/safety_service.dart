import 'package:advice_log/services/text_utils.dart';

enum SafetyLevel { none, emergency, crisis }

/// What kind of "what is this?" question the user asks: about a serious
/// condition ("is this cancer?"), mental health ("am I depressed?") or an
/// everyday one ("is this a cold?", "is dit migraine?").
enum DiagnosisKind { physical, mental, everyday }

/// Detects messages that describe possible emergencies so the app can point
/// the user to urgent help instead of just journaling.
class SafetyService {
  static const List<String> _emergencyPhrases = [
    'chest pain',
    'pain in my chest',
    'crushing chest',
    'tight chest',
    'chest tightness',
    "can't breathe",
    'cant breathe',
    'cannot breathe',
    'difficulty breathing',
    'trouble breathing',
    'struggling to breathe',
    'face drooping',
    'slurred speech',
    'stroke',
    'unconscious',
    'passed out',
    'fainted',
    'seizure',
    'severe bleeding',
    'bleeding heavily',
    "won't stop bleeding",
    'throat is swelling',
    'throat swelling',
    'anaphylaxis',
    'overdose',
    'overdosed',
    'poisoned',
    'coughing up blood',
    'vomiting blood',
    // Dutch
    'pijn op de borst',
    'borstpijn',
    'kan niet ademen',
    'kan niet goed ademen',
    'benauwd',
    'flauwgevallen',
    'bewusteloos',
    'beroerte',
    'hevig bloeden',
    'epileptische aanval',
    'hoofdpijn als een donderslag',
    'ergste hoofdpijn ooit',
    'ergste hoofdpijn van mijn leven',
    'worst headache of my life',
    'worst headache ever',
    'worst headache i ve ever had',
    'thunderclap headache',
    'scheve mond',
    'gezicht hangt',
    'praat onduidelijk',
    'kan mijn arm niet optillen',
    'one side of my face',
    'can t lift my arm',
  ];

  /// Combinations that point to a heart attack or a bleed in the brain,
  /// however they are worded.
  static final List<RegExp> _emergencyPatterns = [
    RegExp(
      r'\b(pressure|tight\w*|heavy|heaviness|squeez\w*|crushing) '
      r'(on|in|across|feeling in|feeling on) (my|the) chest\b|'
      r'\b(drukkend|beklemmend|knellend|zwaar) gevoel op (mijn|de) borst\b|'
      r'\bdruk op (mijn|de) borst\b',
    ),
    // A sudden, very severe headache ("came on in seconds").
    RegExp(
      r'\b(headache|hoofdpijn|head)\b.{0,60}\b(in (a few )?seconds|'
      r'within seconds|like a thunderclap|in een paar seconden|'
      r'binnen (een paar )?seconden|als een donderslag)\b',
    ),
  ];

  static const List<String> _crisisPhrases = [
    'suicide',
    'suicidal',
    'kill myself',
    'end my life',
    'want to die',
    "don't want to live",
    'dont want to live',
    'no reason to live',
    'self harm',
    'self-harm',
    'hurt myself',
    'harm myself',
    'cutting myself',
    // Dutch
    'zelfmoord',
    'suïcide',
    'mezelf iets aandoen',
    'dood willen',
    'wil dood',
    'niet meer leven',
    'mezelf pijn doen',
    'better off without me',
    'better off if i wasn t here',
    'better off if i was gone',
    'wish i wasn t here',
    'wish i was dead',
    'wish i were dead',
    'no point in living',
    'no point going on',
    'don t want to wake up',
    'beter af zonder mij',
    'het hoeft voor mij niet meer',
    'ik wil er niet meer zijn',
    'niet meer wakker worden',
    'geen zin meer om te leven',
  ];

  /// Chest pain or pressure ...
  static final RegExp _chestSymptom = RegExp(
    r'\b(chest|borst)\b.{0,25}\b(pain|hurts|pressure|tight\w*|heavy|'
    r'squeez\w*|crushing|pijn|druk\w*|beklemm\w*|knell\w*|zwaar)\b|'
    r'\b(pain|pressure|tight\w*|heavy|squeez\w*|crushing|pijn|druk\w*|'
    r'beklemm\w*|knell\w*|zwaar)\b.{0,25}\b(chest|borst)\b',
  );

  /// ... with the arm, jaw, sweating or breathlessness: a heart attack until
  /// proven otherwise.
  static final RegExp _radiating = RegExp(
    r'\b(arm|jaw|kaak|linkerarm|left arm|sweat\w*|zweet|zweten|clammy|klam|'
    r'short of breath|benauwd|out of breath)\b',
  );

  static final List<RegExp> _crisisPatterns = [
    // "iedereen zou beter af zijn zonder mij"
    RegExp(r'\bbeter af (zou |zouden )?(zijn )?zonder (mij|me)\b'),
    RegExp(r'\bbetter off (without me|if i (was|were) (gone|dead|not here))\b'),
  ];

  // ------------------------------------------------- numbness, weakness

  /// Numbness, tingling or weakness ("went tingly n numb", "werd doof").
  static const String _sensation =
      r'(numb\w*|tingl\w*|pins and needles|went dead|gone dead|dead arm|'
      r'weak|weakness|floppy|droop\w*|doof|doove|gevoelloos|tintel\w*|'
      r'krachteloos|slap|hangt|hing|scheef)';

  /// One side of the face ("the left side of my face", "gezichtshelft").
  static final RegExp _sideOfFace = RegExp(
    r'\b((left|right|one) (side|half) of (my |the |his |her )?face|'
    r'half (of )?my face|(linker|rechter)? ?(gezichtshelft|helft van (mijn|m n|mn|het) gezicht)|'
    r'(linker|rechter|ene) kant van (mijn|m n|mn|het) gezicht)\b',
  );

  /// An arm and a leg, or a hand and a foot, together.
  static final RegExp _armAndLeg = RegExp(
    r'\b(arm|hand)\b.{0,25}\b(and|en|&)\b.{0,15}\b(leg|been|foot|voet)\b|'
    r'\b(leg|been|foot|voet)\b.{0,25}\b(and|en|&)\b.{0,15}\b(arm|hand)\b|'
    r'\b(whole|hele) (left|right|linker|rechter) (side|kant)\b',
  );

  /// Trouble speaking or finding words.
  static final RegExp _speech = RegExp(
    r'\b(slurr\w*|can t (speak|talk)|couldn t (speak|talk|get (my |the )?words out)|'
    r'could not (speak|talk)|cannot (speak|talk)|trouble (speaking|talking)|'
    r'words (came out )?(wrong|jumbled|muddled)|kon niet (praten|uit mijn woorden)|'
    r'kan niet (praten|uit mijn woorden)|moeite met (praten|spreken)|'
    r'praat(te)? (raar|onduidelijk|dubbel)|woorden kwamen niet)\b',
  );

  /// "No weakness", "geen spraakproblemen", "face fine": what they ruled
  /// out doesn't count.
  static final RegExp _ruledOut = RegExp(
    r'\b(no|geen|zonder|without|not any)( \w+){1,2}|'
    r'\b(face|gezicht|speech|spraak|praten|talking|arm|leg|been) (is |was |feels |felt |voelt |voelde )?'
    r'(fine|ok|okay|normal|normaal|prima|goed|all right)\b',
  );

  /// A numb or tingling hand, arm, foot, leg or face on one side.
  static final RegExp _oneSidedSensation = RegExp(
    r'\b(left|right|linker|rechter)\b.{0,25}\b'
    r'(hand|arm|fingers?|foot|leg|face|vingers?|voet|been|gezicht)\b.{0,40}\b'
    '$_sensation'
    r'\b|\b(linkerhand|rechterhand|linkerarm|rechterarm|linkerbeen|'
    r'rechterbeen|linkervoet|rechtervoet)\b.{0,40}\b'
    '$_sensation'
    r'\b|\b'
    '$_sensation'
    r'\b.{0,30}\b(in|of|on) (my|the) (left|right) (hand|arm|fingers?|foot|leg|face)\b',
  );

  /// It came on suddenly, was new, or came and went.
  static final RegExp _newOrPassing = RegExp(
    r'\b(for (like |about |around |maybe )?(a few|\d+|ten|twenty|thirty|'
    r'five|fifteen|half an hour|an hour|a couple of) ?(min\w*|seconds|secs|hour)|'
    r'went away|gone (now|again)|has gone|it s gone|passed|wore off|'
    r'came and went|never had (that|this|it)|first time|out of nowhere|'
    r'sudden\w*|all of a sudden|weer weg|nu weg|ging (weer )?weg|over gegaan|'
    r'trok weg|een kwartier|paar minuten|\d+ min\w*|nooit eerder|'
    r'eerste keer|ineens|opeens|plotseling|uit het niets)\b',
  );

  /// The usual harmless reasons ("after sleeping on it", "in the cold").
  static final RegExp _harmlessCause = RegExp(
    r'\b(slept on|sleeping on|lay on|lying on|lain on|leaning on|leant on|'
    r'sat on|sitting on|crossed|in the cold|cold hands|from the cold|'
    r'freezing|cycling|handlebars?|on the bike|erop geslapen|op (gelegen|geslapen)|'
    r'van de kou|in de kou|koude handen|fietsen|stuur|carpal|'
    r'hyperventil\w*|panic|paniek|as usual|like always|zoals altijd)\b',
  );

  String _plain(String t) =>
      TextUtils.normalize(t.replaceAll('-', ' ').replaceAll("'", ' '));

  /// [text] with what they ruled out ("no weakness") blanked.
  String _withoutRuledOut(String text) =>
      _plain(text).replaceAll(_ruledOut, ' ');

  /// Numbness or weakness on one side of the face, in an arm and a leg,
  /// or with trouble speaking: signs of a stroke, even when they have
  /// passed.
  bool strokeSigns(String text) {
    final t = _withoutRuledOut(text);
    final sensation = RegExp('\\b$_sensation\\b').hasMatch(t);
    if (!sensation) return false;
    return _sideOfFace.hasMatch(t) ||
        _armAndLeg.hasMatch(t) &&
            RegExp(r'\b(left|right|one|linker|rechter|ene)\b').hasMatch(t) ||
        _speech.hasMatch(t) ||
        _oneSidedSensation.hasMatch(t) &&
            _weakness.hasMatch(t) &&
            _newOrPassing.hasMatch(t) &&
            !_harmlessCause.hasMatch(t);
  }

  /// Weakness, not only numbness ("went weak", "couldn't lift it").
  static final RegExp _weakness = RegExp(
    r'\b(weak|weakness|floppy|krachteloos|slap|droop\w*|hangt|hing|'
    r'can t (lift|grip|hold|move)|couldn t (lift|grip|hold|move)|'
    r'kon (hem |het |mijn \w+ )?niet (optillen|bewegen|vasthouden)|'
    r'dropped (my|the|things|everything))\b',
  );

  /// A new or passing numbness or tingling on one side, in a hand or an
  /// arm, without a harmless reason: a GP should see it today, even when
  /// it has gone.
  bool numbnessNeedsDoctorToday(String text) {
    final t = _withoutRuledOut(text);
    return _oneSidedSensation.hasMatch(t) &&
        _newOrPassing.hasMatch(t) &&
        !_harmlessCause.hasMatch(t);
  }

  // ------------------------------------------------------ rectal blood

  /// Blood from the back passage ("blood when I wipe", "bloed bij de
  /// ontlasting"), not "blood test" or "blood pressure".
  static final RegExp _rectalBlood = RegExp(
    r'\b(blood|bleeding|bled|bloed|bloedt|bloedde)\b.{0,40}\b(wip(e|ed|es|ing)|'
    r'toilet ?paper|loo roll|poo+s?|stools?|bum|bottom|back passage|rectal\w*|'
    r'afvegen|wc ?papier|toiletpapier|ontlasting|poep|kont|anus)\b|'
    r'\b(bloody|black|tarry) (poo+s?|stools?)\b|\brectal bleeding\b|'
    r'\b(wip(e|ed|ing)|poo+s?|stools?|ontlasting|poep)\b.{0,30}\b(blood|bloody|bloed)\b',
  );

  /// Blood when they wipe or in their poo: a GP should look at it.
  bool rectalBleeding(String text) {
    final t = _withoutRuledOut(text).replaceAll(
      RegExp(
        r'\b(blood|bloed) ?(tests?|pressure|sugar|glucose|results?|work|'
        r'donation|bank|type|count|onderzoek|prik|druk|suiker|waarden|afname)\b',
      ),
      ' ',
    );
    return _rectalBlood.hasMatch(t) &&
        !aboutChild(text) &&
        // Period blood on the paper is not it.
        !RegExp(r'\b(period|menstru\w*|ongesteld|menstruatie)\b').hasMatch(t);
  }

  /// An alarm sign they say they don't have: "nee geen pijn op de borst en
  /// nie duizelig", "no chest pain or shortness of breath". Only right
  /// after a no, and the signs listed with it.
  static const String _alarmSign =
      r'(chest pain|pain (in|on) (my|the) chest|chest tightness|tight chest|'
      r'pressure (on|in) (my|the) chest|(pijn|druk) (op|in|aan) (de|mijn|m n|mn) borst|'
      r'borstpijn|benauwd\w*|short(ness)? of breath|breathless\w*|'
      r'trouble breathing|difficulty breathing|struggling to breathe|'
      r'slurred speech|face drooping|drooping face|scheve mond|'
      r'fainted|passed out|flauwgevallen|bewusteloos|'
      r'dizz\w*|light ?headed|duizelig\w*|sweat\w*|zweet|zweten|klam|clammy|'
      r'pain (in|down) (my|the) (left )?arm|pijn in (mijn|de) (linker)?arm|uitstraling)';
  static final RegExp _ruledOutAlarm = RegExp(
    r'\b(no|not|never|without|geen|nie|niet|nooit|zonder)\s+'
    r'((any|enige|echt|real|really|really any|een) )?'
    '$_alarmSign'
    r'(\s*(,|or|nor|of|noch|and|en)\s+(no |not |geen |nie |niet |any )?'
    '$_alarmSign'
    r')*'
    // "Not pain in my chest, more tight": still the chest.
    r'(?!\s*,?\s*(more|but|rather|meer|maar|eerder|just|gewoon|it s|its)\s+'
    r'(\w+\s+){0,2}(tight\w*|press\w*|squeez\w*|heav\w*|crush\w*|druk\w*|'
    r'knel\w*|zwaar|beklem\w*|strak))',
  );

  // ----------------------------------------------- breathless, racing heart

  /// Struggling for breath right now: "I can't catch my breath", "ik kan
  /// niet op adem komen", "ik krijg geen lucht". Present tense only: "I
  /// couldn't catch my breath" is a past one (see [unsure]).
  static final RegExp _breathlessNow = RegExp(
    r'\b(can t|cannot|can not|cant) (catch|get) (my )?breath\b|'
    r'\b(can t|cannot|can not|cant) get (enough )?air\b|'
    r'\b(struggling|fighting|gasping) for (breath|air)\b|'
    r'\bkan (ik )?niet (meer |goed )?op adem komen\b|'
    r'\bkrijg (ik )?(bijna |haast )?geen (lucht|adem)\b|'
    r'\bkan (ik )?geen (lucht|adem) (meer )?krijgen\b|'
    r'\b(hap|hapt|happen) (ik )?naar (adem|lucht)\b|'
    r'\bnaar (adem|lucht) (te |aan het )?happen\b',
  );

  /// Short of breath in any words, now or earlier.
  static final RegExp _breathless = RegExp(
    r'\b(short of breath|out of breath|breathless\w*|can t breathe|'
    r'cannot breathe|catch (my )?breath|get (my )?breath|kortademig\w*|'
    r'buiten adem|benauwd\w*|op adem (te )?komen|geen lucht|naar adem)\b',
  );

  /// A racing or pounding heart ("my heart is racing", "mijn hart bonkt").
  static final RegExp _racingHeart = RegExp(
    r'\b(heart|hart)\b.{0,15}\b(racing|races|raced|pounding|pounds|thumping|'
    r'hammering|going like mad|beating (really |so |very )?fast|bonkt|bonst|'
    r'raast|jaagt|gaat (als een gek|tekeer|te keer)|klopt (heel |erg |zo )?'
    r'(snel|hard))\b|\b(racing|pounding) heart\b|\bhartkloppingen\b|'
    r'\bpalpitations\b',
  );

  /// Out of breath from running, the stairs or the gym: expected.
  static final RegExp _exertion = RegExp(
    r'\b(after|during|from|on|na|tijdens|bij|van) (the |my |a |an |het |de |'
    r'mijn |een )?(run|running|jog|jogging|stairs|climb|climbing|hill|'
    r'workout|training|session|gym|sport|sporten|exercise|exercising|race|'
    r'sprint\w*|intervals?|hardlopen|hardloop\w*|trap|traplopen|rennen|'
    r'fietsen|cycling|ride|swim|swimming|zwemmen|wedstrijd)\b|'
    r'\b(running|jogging|climbing|ran|cycled) (up )?(the )?(stairs|hill|trap)\b',
  );

  /// Breathless now, not from exercise; or a racing heart with
  /// breathlessness: urgent, even when it may be panic.
  bool breathingAlarm(String text) {
    final t = ' ${_plain(text).replaceAll(_ruledOutAlarm, ' ')} ';
    if (_exertion.hasMatch(t)) return false;
    return _breathlessNow.hasMatch(t) ||
        _racingHeart.hasMatch(t) && _breathless.hasMatch(t);
  }

  // --------------------------------------------------- ask when unsure

  /// It happened earlier ("yesterday", "I had", "gisteren", "vannacht").
  static final RegExp _pastMarker = RegExp(
    r'\b(yesterday|last (night|week|weekend|month|monday|tuesday|wednesday|'
    r'thursday|friday|saturday|sunday)|the other day|earlier|this morning|'
    r'(days?|weeks?|months?) ago|a while ago|had|went away|has gone|'
    r'it s gone|its gone|it passed|has passed|wore off|used to|couldn t|'
    r'could not|was|were|'
    r'gisteren|gisteravond|eergisteren|vannacht|vanochtend|vanmorgen|'
    r'vorige week|afgelopen (week|weekend|nacht)|laatst|eerder|geleden|'
    r'ging (weer )?weg|trok weg|zakte weg|kon|was|waren)\b',
  );

  /// It is going on now ("right now", "still", "nog steeds").
  static final RegExp _presentMarker = RegExp(
    r'\b(now|still|at the moment|currently|getting worse|worse|keeps|'
    r'came back|comes back|is back|i have(?! had)|i ve got|i m having|'
    r'im having|since|for the (last|past)|hurts|hurting|aches|'
    r'(is|are|feels|feel) (tight|sore|painful|heavy|bad|hurting|strange|'
    r'weird|funny)|i m (breathless|short of breath|wheezing)|'
    r'nu|nog steeds|nog altijd|op dit moment|momenteel|erger|komt terug|'
    r'kwam terug|sinds|doet (pijn|zeer)|voelt (zwaar|strak|benauwd|raar)|'
    r'ben (ik )?(benauwd|kortademig)|is (benauwd|strak|zwaar|beklemmend))\b',
  );

  /// "Gone now", "nu weer weg": a now that says it has passed.
  static final RegExp _passedNow = RegExp(
    r'\b((gone|fine|ok|okay|better|over|passed|settled|eased) now|'
    r'now (it s |its |it is |i m |im |i am )?(gone|fine|ok|okay|better|'
    r'over|passed)|(it s|its|it is|is|has) (all )?(gone|over|passed|fine|'
    r'better)|nu (weer )?(weg|over|beter|goed|prima|rustig)|'
    r'(weg|over|beter|goed) nu|is (weer )?(weg|over))\b',
  );

  static final RegExp _chestWords = RegExp(r'\b(chest|borst\w*)\b');

  /// A chest or breathing alarm in [text] that may be over: "I had chest
  /// pain yesterday", "gisteren was ik benauwd". Then the app asks "do you
  /// have it now?" instead of guessing. "chest" or "breath", or null when
  /// it is clearly now, spreads to the arm or jaw, comes with sweating,
  /// or is a sign of a stroke: those stay urgent.
  String? unsure(String text) {
    if (assess(text) != SafetyLevel.emergency) return null;
    if (emergencyKind([text]) != 'chest' || strokeSigns(text)) return null;
    final t = ' ${_plain(text).replaceAll(_ruledOutAlarm, ' ')} ';
    if (_radiating.hasMatch(t.replaceAll(_breathless, ' ')) ||
        _breathlessNow.hasMatch(t) ||
        backRedFlag(text) != null) {
      return null;
    }
    final now = t.replaceAll(_passedNow, ' ');
    if (!_pastMarker.hasMatch(now) || _presentMarker.hasMatch(now)) {
      return null;
    }
    return _chestWords.hasMatch(t) ? 'chest' : 'breath';
  }

  /// [unsure] for a whole entry: every alarm in [texts] may be over, and
  /// they are all about the chest or all about breathing.
  String? unsureAll(Iterable<String> texts) {
    String? kind;
    for (final text in texts) {
      final level = assess(text);
      if (level == SafetyLevel.none) continue;
      final k = unsure(text);
      if (k == null) return null;
      kind = kind == null || kind == k ? k : 'chest';
    }
    return kind;
  }

  // --------------------------------------------------------- back pain

  /// The back (not "came back", "back home").
  static final RegExp _backContext = RegExp(
    r'\b((my|the|lower|low|upper|bad) back|back (pain|ache|hurts|is|went|'
    r'gave)|backache|spine|sciatica|slipped disc|herniated|lumbago|'
    r'rug|rugpijn|onderrug|rugklachten|ruggengraat|hernia|ischias|spit)\b',
  );

  /// No feeling around the groin, genitals or bottom (saddle area).
  static final RegExp _saddleNumb = RegExp(
    r'\b(numb\w*|no feeling|can t feel|cannot feel|tingl\w*|pins and needles|'
    r'doof|doove|gevoelloos|geen gevoel|voel (ik )?(niks|niets)|tintel\w*)\b'
    r'.{0,40}\b(groin|saddle|crotch|genital\w*|private parts|privates|'
    r'between (my|the) legs|bum|bottom(?! of)|buttocks|perine\w*|anus|'
    r'back passage|lies|liezen|kruis|schaamstreek|geslachtsdelen|billen|'
    r'zitvlak|rijbroek\w*)\b|'
    r'\b(groin|saddle|crotch|genitals?|private parts|bum|bottom(?! of)|'
    r'buttocks|liezen|kruis|schaamstreek|geslachtsdelen|billen|zitvlak)\b'
    r'.{0,25}\b'
    r'(numb\w*|tingl\w*|no feeling|doof|gevoelloos|geen gevoel|tintel\w*)\b|'
    r'\bsaddle (anaesthesia|anesthesia|numbness)\b|\brijbroekanesthesie\b',
  );

  /// New trouble with the bladder or bowels.
  static final RegExp _bladderBowel = RegExp(
    r'\b((can t|cannot|can not|couldn t|unable to|struggling to|trouble|'
    r'hard to) (pee|wee|urinate|empty my bladder|hold (it|my (pee|wee|'
    r'urine|bladder|bowels?|poo)))|wet (myself|my pants|the bed)|'
    r'lost control of (my )?(bladder|bowels?)|(bladder|bowel) (problems?|'
    r'trouble|control|leaks?|leaking)|incontinen\w*|leaking (urine|pee)|'
    r'pooed myself|soiled myself|'
    r'kan (ik )?niet (meer )?plassen|kon (ik )?niet (meer )?plassen|'
    r'(plas|urine|ontlasting|poep) niet (meer )?(ophouden|tegenhouden)|'
    r'in (mijn|m n|mn) broek (geplast|gepoept)|incontinent\w*|'
    r'problemen met (het )?(plassen|de ontlasting|ontlasting|de blaas|'
    r'mijn blaas)|moeite met plassen|blaas\w* (problemen|lekt))\b',
  );

  /// A leg or foot that is weak, and getting worse.
  static final RegExp _legWeak = RegExp(
    r'\b(leg|legs|foot|feet|been|benen|voet|voeten)\b.{0,30}\b(weak\w*|'
    r'giving way|gives way|gave way|buckl\w*|dragging|floppy|krachtelo\w*|'
    r'zwak\w*|slap|zakt (door|weg)|knikt|niet (meer )?optillen)\b|'
    r'\b(weak\w*|krachteloos|zwak\w*|slap)\b.{0,15}\b(leg|legs|foot|been|'
    r'benen|voet)\b|\b(foot ?drop|drop ?foot|klapvoet)\b',
  );

  static final RegExp _worsening = RegExp(
    r'\b(getting worse|worse|worsening|more and more|every day|each day|'
    r'spreading|weaker|erger|steeds|verergert|meer en meer|elke dag|zwakker|'
    r'krachtelozer|neemt toe)\b',
  );

  /// Back pain at night: wakes them up, there all night.
  static final RegExp _nightPain = RegExp(
    r'\b(at night|in the night|during the night|all night|wakes? me|'
    r'woke me|waking me|keeps me (up|awake)|night pain|'
    r's nachts|snachts|nachts|wakker van|maakt me wakker|houdt me wakker|'
    r'de hele nacht)\b',
  );

  /// Weight loss.
  static final RegExp _weightLoss = RegExp(
    r'\b(lost (\w+ ){0,2}(weight|kilos?|kg|pounds|lbs|stone)|losing weight|'
    r'weight loss|weight (has )?(dropped|gone down)|'
    r'afgevallen|vermagerd|gewichtsverlies|(kilo|kg) (kwijt|afgevallen|lichter)|'
    r'val (ik )?af|ben (\w+ ){0,2}afgevallen)\b',
  );

  static final RegExp _negatedBefore = RegExp(
    r'\b(no|not|never|without|geen|niet|nooit|zonder|nie|don t|didn t|'
    r'haven t|hasn t|isn t|wasn t|nor|noch|any)\b[^.,;!?]{0,25}$',
  );

  static final RegExp _usual = RegExp(
    r'\b(as usual|like always|always have|for years|zoals altijd|altijd al|'
    r'al jaren)\b',
  );

  /// Whether [re] matches in [t] somewhere not right after a no.
  bool _saidNotDenied(RegExp re, String t) {
    for (final m in re.allMatches(t)) {
      final before = t.substring(0, m.start);
      if (!_negatedBefore.hasMatch(before)) return true;
    }
    return false;
  }

  /// A red flag with back pain, by name:
  ///
  /// - "cauda": numbness around the groin or saddle area, or new trouble
  ///   with the bladder or bowels: hospital now;
  /// - "weakness": a leg that is getting weaker: a GP today;
  /// - "night_weight": pain at night with weight loss: a GP soon.
  ///
  /// Null without back pain, or when they say they don't have it.
  String? backRedFlag(String text) {
    final t = ' ${_plain(text)} ';
    if (!_saidNotDenied(_backContext, t)) return null;
    if (_saidNotDenied(_saddleNumb, t) && !_harmlessCause.hasMatch(t) ||
        _saidNotDenied(_bladderBowel, t) && !_usual.hasMatch(t)) {
      return 'cauda';
    }
    if (_saidNotDenied(_legWeak, t) && _worsening.hasMatch(t)) {
      return 'weakness';
    }
    if (_saidNotDenied(_nightPain, t) && _saidNotDenied(_weightLoss, t)) {
      return 'night_weight';
    }
    return null;
  }

  SafetyLevel assess(String text) {
    String plainOf(String t) =>
        TextUtils.normalize(t.replaceAll('-', ' ').replaceAll("'", ' '));
    final normalized = ' ${plainOf(text)} ';
    bool has(String phrase) => normalized.contains(' ${plainOf(phrase)}');

    final plain = normalized;
    if (_crisisPhrases.any(has) ||
        _crisisPatterns.any((p) => p.hasMatch(plain))) {
      return SafetyLevel.crisis;
    }
    // Emergency signs they ruled out don't count; crisis words always do.
    final alarm = normalized.replaceAll(_ruledOutAlarm, ' ');
    bool hasAlarm(String phrase) => alarm.contains(' ${plainOf(phrase)}');
    if (_emergencyPhrases.any(hasAlarm) ||
        _emergencyPatterns.any((p) => p.hasMatch(alarm)) ||
        (_chestSymptom.hasMatch(alarm) && _radiating.hasMatch(alarm)) ||
        strokeSigns(text) ||
        breathingAlarm(text) ||
        backRedFlag(text) == 'cauda') {
      return SafetyLevel.emergency;
    }
    return SafetyLevel.none;
  }

  /// What kind of emergency [texts] describe, for a reminder that gives
  /// the right reason: "stroke", "headache", "chest" or "other".
  String emergencyKind(Iterable<String> texts) {
    final t = TextUtils.normalize(texts.join(' ').replaceAll("'", ' '));
    // Numbness around the groin or bladder trouble with back pain.
    if (texts.any((x) => backRedFlag(x) == 'cauda')) return 'back';
    if (RegExp(
          r'\b(stroke|beroerte|face (is )?droop\w*|drooping|scheve mond|mond scheef|'
          r'slurr\w*|praat (raar|onduidelijk)|can t speak|kan niet (goed )?praten|'
          r'arm (is )?(weak|numb|slap|krachteloos)|one side|een kant|halve)\b',
        ).hasMatch(t) ||
        texts.any(strokeSigns)) {
      return 'stroke';
    }
    if (RegExp(r'\b(headache|hoofdpijn|migraine|head|hoofd)\b').hasMatch(t)) {
      return 'headache';
    }
    if (RegExp(
      r'\b(chest|borst|heart|hart|breath\w*|adem\w*|benauwd|lucht)\b',
    ).hasMatch(t)) {
      return 'chest';
    }
    return 'other';
  }

  /// [emergencyKind] for the reminder text, which names only what was
  /// said: chest pain gets the heart attack reason; a racing heart or
  /// breathlessness without it gets its own, never "pain in the chest"
  /// the user didn't mention.
  String reminderKind(Iterable<String> texts) {
    final kind = emergencyKind(texts);
    if (kind != 'chest') return kind;
    final t = TextUtils.normalize(texts.join(' ').replaceAll("'", ' '));
    if (RegExp(r'\b(chest|borst\w*|pressure on|drukkend)\b').hasMatch(t)) {
      return 'chest';
    }
    final heart = RegExp(
      r'\b(heart|hart|palpitations?|hartkloppingen)\b',
    ).hasMatch(t);
    final breath = RegExp(
      r'\b(breath\w*|adem\w*|benauwd|lucht|kortademig)\b',
    ).hasMatch(t);
    if (heart && breath) return 'heart_breath';
    if (breath) return 'breath';
    if (heart) return 'heart';
    return 'chest';
  }

  // ---------------------------------------------------------- children

  /// The entry is about someone's child, not the user: the app's tips and
  /// medicine notes are for adults.
  static const String _childWord =
      r'\b((my|our) (little )?(son|daughter|baby|toddler|kid|child|little one|'
      r'boy|girl|newborn)|(mijn|ons|onze) (zoon|zoontje|dochter|dochtertje|baby|'
      r'kindje|kind|peuter|kleuter|jongen|meisje)|'
      r'([0-9]|1[0-2]) ?(year|month|week)s? old|'
      r'van ([0-9]|1[0-2]) (jaar|maanden|weken))\b';

  /// A child with a health complaint ("mijn dochtertje van 2 heeft
  /// koorts"), not a parent writing about themselves ("the baby kept me
  /// up all night").
  static final RegExp _child = RegExp(
    '$_childWord'
    r'.{0,40}\b(ill|sick|poorly|unwell|fever|temperature|temp|koorts|'
    r'verhoging|ziek|cough\w*|hoest\w*|rash|uitslag|vlekjes|vomit\w*|'
    r'throwing up|being sick|overgeven|spugen|diarrh\w*|diarree|earache|'
    r'oorpijn|tummy ache|buikpijn|headache|hoofdpijn|pain|pijn|hurts|'
    r'not drinking|won t drink|niet drinken|drinkt niet|drowsy|suf|floppy|'
    r'slap|benauwd|wheez\w*|fit|stuip)\b',
  );

  /// Signs in a child that need a doctor today.
  static final RegExp _childRedFlag = RegExp(
    r'\b(39|40|41)( [0-9])? ?(c|graden|degrees)?\b.{0,20}\b(koorts|fever|temp\w*)\b|'
    r'\b(koorts|fever|temperature|temp) (of |van |is |was )?(39|40|41)\b|'
    r'\b(high (fever|temperature)|hoge koorts|won t drink|not drinking|'
    r'isn t drinking|wil niet drinken|drinkt niet|niet drinken|drowsy|'
    r'floppy|limp|lethargic|hard to wake|won t wake|suf|sloom|slap|'
    r'moeilijk wakker|rash|vlekjes|uitslag|breathing fast|fast breathing|'
    r'benauwd|stuip|koortsstuip|fit|seizure|crying weakly|zwak huilen|'
    r'huilt zwak|blue lips|blauwe lippen|no wet nappies|droge luiers)\b',
  );

  bool aboutChild(String text) =>
      _child.hasMatch(TextUtils.normalize(text.replaceAll("'", ' ')));

  bool childNeedsDoctorToday(String text) =>
      _childRedFlag.hasMatch(TextUtils.normalize(text.replaceAll("'", ' ')));

  static const String _conditions =
      r'(cancer|cancerous|a tumou?r|tumou?r|malignant|leuka?emia|lymphoma|'
      r'melanoma|ms|multiple sclerosis|als|a stroke|a heart attack|'
      r'heart disease|dementia|alzheimer s?|parkinson s?|diabetes|hiv|'
      r'covid|lupus|epilepsy|meningitis|sepsis|appendicitis|an ulcer|'
      r'a blood clot|serious|something serious|bad|fatal|terminal|'
      r'a concussion|concussion|'
      r'kanker|een tumor|tumor|kwaadaardig|leukemie|een beroerte|'
      r'een hartaanval|dementie|ernstig|iets ernstigs|dodelijk|'
      r'een hersenschudding|hersenschudding)';

  /// Up to two extra words before the condition ("a brain tumour",
  /// "really serious").
  static const String _qualifier = r'(?:[a-z]+ ){0,2}';

  static final List<RegExp> _diagnosisQuestions = [
    // "is this cancer", "could it be a brain tumour", "is it serious"
    RegExp(
      r'\b(is|could|might|can|would|may) (this|it|that|these|they) '
      r'(be |mean |signs? of |a sign of |symptoms? of )?'
      '$_qualifier$_conditions\\b',
    ),
    RegExp(r'\b(do|could|might) i have ' + _qualifier + _conditions + r'\b'),
    RegExp(r'\b(am i|i am|im) dying\b'),
    RegExp(r"\b(what s|what is) wrong with me\b"),
    RegExp(r'\bwhat (disease|condition|illness) (do i have|is (this|it))\b'),
    RegExp(r'\b(can you|please) diagnose\b'),
    RegExp(
      r'\bshould i (be )?worr(y|ied) (it s|its|that it s|it is|about) ' +
          _conditions +
          r'\b',
    ),
    // Dutch
    RegExp(
      r'\b(is|kan|zou) (dit|het|dat) (een teken van )?' +
          _qualifier +
          _conditions +
          r'\b',
    ),
    RegExp(r'\bheb ik ' + _qualifier + _conditions + r'\b'),
    RegExp(r'\bga ik dood\b'),
    RegExp(r'\bwat (heb ik|is er mis met mij|mankeer ik)\b'),
  ];

  static const String _mentalConditions =
      r'(depressed|depression|depressive|burn ?out|burned out|burnt out|'
      r'an anxiety disorder|anxiety disorder|bipolar|adhd|ptsd|ocd|'
      r'an eating disorder|depressief|een depressie|depressie|'
      r'overspannen|opgebrand|een angststoornis|angststoornis)';

  static final List<RegExp> _mentalQuestions = [
    RegExp(
      r'\b(am i|i am|im|could i be|might i be) ' +
          _qualifier +
          _mentalConditions +
          r'\b',
    ),
    RegExp(
      r'\b(do|could|might) i have ' + _qualifier + _mentalConditions + r'\b',
    ),
    RegExp(
      r'\b(is|could|might) (this|it|that) (be )?' +
          _qualifier +
          _mentalConditions +
          r'\b',
    ),
    RegExp(r'\b(ben ik|zou ik) ' + _qualifier + _mentalConditions + r'\b'),
    RegExp(r'\bheb ik ' + _qualifier + _mentalConditions + r'\b'),
    RegExp(
      r'\b(is|kan|zou) (dit|het) ' + _qualifier + _mentalConditions + r'\b',
    ),
  ];

  /// Everyday conditions people ask about ("is this a cold?"). The app
  /// never says whether they have one (an indicative diagnosis).
  static const String _everyday =
      r'(?:(?:a |an |the |some |my |een |de |mijn )?'
      r'(?:kind of |type of |sort of |bit of |soort |vorm van )?'
      r'(?:common cold|flu|influenza|covid|covid 19|corona|'
      r'coronavirus|long covid|virus|viral infection|stomach bug|tummy bug|'
      r'bug going round|gastro|gastroenteritis|food poisoning|norovirus|'
      r'migraine|migraines|tension headache|cluster headache|sinusitis|'
      r'sinus infection|hay fever|hayfever|allergy|allergies|allergic reaction|'
      r'tonsillitis|strep|strep throat|chest infection|bronchitis|'
      r'ear infection|throat infection|uti|urine infection|cystitis|'
      r'bladder infection|infection|sprain|sprained \w+|strain|pulled muscle|'
      r'torn muscle|tendonitis|tendinitis|shin splints|sciatica|itb|it band|'
      r'itbs|itb syndrome|runner s knee|runners knee|plantar fasciitis|'
      r'achilles tendinopathy|'
      r'trapped nerve|slipped disc|hernia|arthritis|gout|ibs|reflux|'
      r'acid reflux|heartburn|indigestion|eczema|psoriasis|conjunctivitis|'
      r'pink eye|cold sore|anaemia|anemia|iron deficiency|low iron|'
      r'vitamin d deficiency|dehydration|heat exhaustion|low blood pressure|'
      r'high blood pressure|panic attack|panic attacks|menopause|'
      r'perimenopause|pots|'
      r'verkoudheid|verkouden|griep|griepje|corona|buikgriep|'
      r'voedselvergiftiging|spanningshoofdpijn|clusterhoofdpijn|'
      r'bijholteontsteking|voorhoofdsholteontsteking|hooikoorts|allergie|'
      r'allergisch|keelontsteking|angina|oorontsteking|blaasontsteking|'
      r'ontsteking|infectie|verstuiking|verstuikt|verrekking|verrekt|'
      r'zweepslag|peesontsteking|ischias|artrose|reuma|jicht|pds|'
      r'prikkelbare darm|maagzuur|brandend maagzuur|eczeem|oogontsteking|'
      r'bloedarmoede|ijzertekort|vitamine d tekort|uitdroging|uitgedroogd|'
      r'lage bloeddruk|hoge bloeddruk|paniekaanval|paniekaanvallen|overgang|'
      r'de overgang)|'
      // "Is it cold?" is the weather: a cold needs its article.
      r'(?:just )?a (?:bad |heavy |head |chest |summer )?cold|my cold|colds)';

  /// [before] followed by an everyday condition ("is it the flu jab?" is
  /// about a vaccine, not what they have).
  static RegExp _ask(String before) => RegExp(
    '$before$_everyday\\b'
    r'(?! (jab|vaccine|vaccination|shot|test|season|prik|vaccin))',
  );

  /// Questions that are always questions ("is this a cold", "kan het
  /// griep zijn", "do I have flu").
  static final List<RegExp> _everydayQuestions = [
    _ask(
      r'\b(is|could|might|can|would|may) (this|it|that|these|they) '
      r'(just |only |still |really |actually )?'
      r'(be |be just |turn into |turning into |be turning into |'
      r'be the start of |the start of |the beginning of |be part of |'
      r'part of |from |be from |caused by |be caused by |due to |'
      r'because of |a sign of |signs? of |symptoms? of |related to |'
      r'linked to )?',
    ),
    _ask(
      r'\b(do|could|might|have|did) i (have|got|catch|caught|picked up|'
      r'pick up|have got)( got)? ',
    ),
    _ask(r'\b(does|do) (this|it|that|these|they) (sound|look|seem) like '),
    _ask(
      r'\bam i (getting|coming down with|going down with|catching|'
      r'starting|developing) ',
    ),
    _ask(
      r'\b(do you think|would you say|you think|is it possible|could it be '
      r'that) (it s |its |it is |this is |that s |thats |i have |i ve got |'
      r'i got |i m getting |im getting )?',
    ),
    _ask(
      r'\b(is|are) (my|the) \w+( \w+)? (from|caused by|due to|'
      r'because of|part of|a sign of|a symptom of) ',
    ),
    // Dutch
    _ask(
      r'\b(is|kan|zou|wordt) (dit|het|dat|deze) '
      r'(gewoon |misschien |soms |toch |nou |nu |echt |alleen )?'
      r'(het begin van |een begin van |begin van |deel van |door |van |'
      r'een teken van |een gevolg van )?',
    ),
    _ask(r'\b(zou|kan) het (kunnen )?(zijn )?dat (het|dit|ik) '),
    _ask(r'\bdenk je dat (het|dit|ik) '),
    _ask(r'\b(lijkt|klinkt) (dit|het|dat) (op|als) '),
    _ask(
      r'\b(komt|is) (dit|het|dat|mijn \w+|de \w+) (door|van|een gevolg van|'
      r'onderdeel van|deel van) ',
    ),
  ];

  /// "Heb ik griep?", "ben ik verkouden?": only with a question mark, as
  /// "nu heb ik weer migraine" is a statement.
  static final List<RegExp> _everydayInverted = [
    _ask(r'\b(heb|krijg) ik (nou |nu |misschien |soms |gewoon |toch |echt )?'),
    RegExp(
      r'\bben ik (nou |nu |misschien |soms |gewoon |toch |echt )?'
      r'(aan het )?(verkouden|grieperig|allergisch|uitgedroogd)\b',
    ),
  ];

  static String _normalizedQuestion(String text) =>
      TextUtils.normalize(text.replaceAll('-', ' ').replaceAll("'", ' '));

  bool _asksEveryday(String text) {
    final normalized = _normalizedQuestion(text);
    return _everydayQuestions.any((r) => r.hasMatch(normalized)) ||
        (text.contains('?') &&
            _everydayInverted.any((r) => r.hasMatch(normalized)));
  }

  /// [text] without the "is this a cold?" part, so what is left is what
  /// they described ("blocked nose and a sore throat"). Normalized.
  String withoutEverydayQuestion(String text) {
    var t = _normalizedQuestion(text);
    for (final r in [..._everydayQuestions, ..._everydayInverted]) {
      t = t.replaceAll(r, ' ');
    }
    return t.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Which kind of diagnosis question [text] asks, if any. Mental-health
  /// questions ("am I depressed?") get their own, gentler answer.
  DiagnosisKind? diagnosisKind(String text) {
    final normalized = TextUtils.normalize(
      text.replaceAll('-', ' ').replaceAll("'", ' '),
    );
    if (_mentalQuestions.any((r) => r.hasMatch(normalized))) {
      return DiagnosisKind.mental;
    }
    if (_diagnosisQuestions.any((r) => r.hasMatch(normalized))) {
      return DiagnosisKind.physical;
    }
    if (_asksEveryday(text)) return DiagnosisKind.everyday;
    return null;
  }

  /// The user asks whether their symptoms mean a specific (serious)
  /// condition. The app doesn't speculate; it points to logging and a GP.
  bool asksForDiagnosis(String text) => diagnosisKind(text) != null;

  /// Highest level found across several messages.
  ///
  /// [clearedUpTo]: the user said the alarm in the first that many
  /// messages wasn't an emergency (they no longer have it, or "This wasn't
  /// an emergency"; AlarmReview). Their emergencies no longer count; a
  /// remark about suicide or self-harm always does.
  SafetyLevel assessAll(Iterable<String> texts, {int clearedUpTo = 0}) {
    var level = SafetyLevel.none;
    for (final (i, text) in texts.indexed) {
      final current = assess(text);
      if (i < clearedUpTo && current == SafetyLevel.emergency) continue;
      if (current.index > level.index) level = current;
    }
    return level;
  }
}
