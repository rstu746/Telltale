import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/mood_support.dart';
import 'package:advice_log/services/local_classifier.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:advice_log/services/translator.dart';

/// A common journal situation: an acknowledgement, one clarifying
/// question and when it is worth seeing a GP or physio. The app never gives
/// treatment or self-care advice; the texts live in the translation files
/// under `guide.<id>`, so they can be reviewed.
class Situation {
  const Situation(
    this.id, {
    required this.keywords,
    required this.answeredBy,
    this.cause = false,
    this.physio = false,
  });

  final String id;

  /// Words or phrases (English and Dutch) that point to this situation.
  final List<String> keywords;

  /// Matches when the user already gave what the question asks for.
  final String answeredBy;

  /// Often comes with other complaints (a blocked nose and sore throat
  /// with poor sleep, tiredness or dizziness): an entry about those later
  /// the same day is noted alongside it. A reply never says one complaint
  /// is caused by another.
  final bool cause;

  /// Muscles, joints and injuries: a physio can help as well as the GP.
  final bool physio;
}

/// [ask]: the first reply asks one question. [advise]: the reply notes
/// what was said and, where it fits, when to see a GP or physio (never
/// treatment advice). [followUp]: a later message, noted.
enum GuideStep { ask, advise, followUp }

class GuideDecision {
  final GuideStep step;
  final Situation primary;

  /// Opening line, e.g. "Sorry to hear you slept badly."
  final String ack;

  /// When the entry follows a cold-like entry from earlier today: "I've
  /// noted this alongside what you logged earlier today." Never what it
  /// is or what caused it. [earlierText] is the earlier text.
  final String? link;
  final String? earlierText;
  final String? question;

  /// When it is worth seeing a GP or physio, and that the notes for the
  /// appointment are on the Visit tab.
  final String? gpNote;

  /// Shown first and word for word when an injury may need checking today
  /// (e.g. they can't walk on it). The model never words this reply.
  final String? urgentNote;

  const GuideDecision({
    required this.step,
    required this.primary,
    required this.ack,
    this.link,
    this.earlierText,
    this.question,
    this.gpNote,
    this.urgentNote,
  });
}

/// Picks the direction of a reply from the curated situations: quick,
/// predictable and the same every time. The language model (if any) only
/// words the result.
class JournalGuide {
  JournalGuide({Translate? translate}) : _t = translate ?? defaultTranslate;

  final Translate _t;

  /// The translations this guide uses, for notes built next to it.
  Translate get translate => _t;

  /// Order matters only for ties; otherwise the situation mentioned first
  /// in the entry is the main one.
  /// Period pain: never "your stomach" or general pain wording. Not in
  /// [situations], so it never tags an entry; only a reply's subject when
  /// the entry is about period pain.
  static const Situation periodPainSituation = Situation(
    'period_pain',
    keywords: [],
    answeredBy:
        r'usual|normal|worse than|different|gewone|normaal|erger dan|anders dan',
  );

  static const List<Situation> situations = [
    Situation(
      'sleep',
      keywords: [
        'up half the night',
        'half the night',
        'half the night awake',
        'awake until',
        'was awake',
        'lay awake',
        'lag wakker tot',
        'waking up at',
        'woke at 2',
        'woke at 2am',
        'woke up at 2',
        'woke up at 2am',
        'awake at 2',
        'awake at 2am',
        'wakker om 2 uur',
        'om 2 uur wakker',
        'woke at 3',
        'woke at 3am',
        'woke up at 3',
        'woke up at 3am',
        'awake at 3',
        'awake at 3am',
        'wakker om 3 uur',
        'om 3 uur wakker',
        'woke at 4',
        'woke at 4am',
        'woke up at 4',
        'woke up at 4am',
        'awake at 4',
        'awake at 4am',
        'wakker om 4 uur',
        'om 4 uur wakker',
        'keep waking',
        'kept waking',
        'wakker word',
        'wakker worden',
        'wakker van',
        'ben wakker',
        'up at 4',
        'up at four',
        'sleeping like rubbish',
        'sleeping badly',
        'sleeping terribly',
        'barely slept',
        'hardly slept',
        'kept me up',
        'up all night',
        'up at 3',
        'up at three',
        'cant sleep',
        'can t sleep',
        'slaap slecht',
        'slaap bijna niet',
        'slecht slapen',
        'word wakker',
        'werd wakker',
        'keer wakker',
        'wakker gelegen',
        'lag wakker',
        'slept badly',
        'slept poorly',
        "didn't sleep",
        'didnt sleep',
        'did not sleep',
        "couldn't sleep",
        'couldnt sleep',
        'bad night',
        'rough night',
        'sleep',
        'slept',
        'insomnia',
        'slecht geslapen',
        'niet geslapen',
        'slapen',
        'slaap',
        'geslapen',
      ],
      answeredBy:
          r'woke|waking|wake up|awake|slept through|tossing|turning|'
          r'fall asleep|falling asleep|wakker|doorgeslapen|in slaap',
    ),
    // Hay fever before a cold: sneezing with hay fever is the hay fever.
    Situation(
      'hay_fever',
      keywords: [
        'hay fever',
        'hayfever',
        'hooikoorts',
        'pollen',
        'pollenallergie',
      ],
      answeredBy:
          r'sneez|itch|eyes|nose|wheez|chest|niez|jeuk|ogen|neus|piep|benauwd',
    ),
    Situation(
      'cold',
      keywords: [
        'temperature',
        'a temp',
        'high temp',
        'verhoging',
        'koorts',
        'neus zit dicht',
        'neus loopt',
        'loopneus',
        'niezen',
        'sneezing',
        'snotteren',
        'wheezy',
        'piepende ademhaling',
        'a cold',
        'my cold',
        'the cold',
        'cold ',
        'flu',
        'sore throat',
        'blocked nose',
        'stuffy nose',
        'runny nose',
        'congested',
        'cough',
        'coughing',
        'sniffles',
        'under the weather',
        'swollen glands',
        'verkouden',
        'verkoudheid',
        'griep',
        'grieperig',
        'keelpijn',
        'verstopte neus',
        'snotneus',
        'hoest',
        'hoesten',
      ],
      answeredBy:
          r'fever|temperature|temp |no temp|koorts|verhoging|'
          r'blocked|stuffy|sore throat|cough|verstopt|keelpijn|hoest',
      cause: true,
    ),
    Situation(
      'headache',
      keywords: [
        'voel mn hoofd',
        'voel ik mn hoofd',
        'voel ik mijn hoofd',
        'mijn hoofd voelt',
        'mn hoofd voelt',
        'pressure round my forehead',
        'pressure in my head',
        'pressure behind my eyes',
        'dull pressure',
        'thumping head',
        'head is thumping',
        'head thumping',
        'druk op mn hoofd',
        'druk op mijn hoofd',
        'aan mn slaap',
        'aan mijn slaap',
        'aan m n slaap',
        'aan de slaap',
        'bij mn slaap',
        'bij mijn slaap',
        'bij m n slaap',
        'bij de slaap',
        'achter mn slaap',
        'achter mijn slaap',
        'achter m n slaap',
        'achter de slaap',
        'op mn slaap',
        'op mijn slaap',
        'op m n slaap',
        'op de slaap',
        'head has been pounding',
        'head banging',
        'head is aching',
        'head aching',
        'aching head',
        'head is throbbing',
        'throbbing head',
        'head is thumping',
        'thumping head',
        'side of my head',
        'band around my head',
        'band round my head',
        'sore head',
        'splitting head',
        'head is sore',
        'head is hurting',
        'pijn in mijn hoofd',
        'hoofd doet pijn',
        'bonzend hoofd',
        'head pounding',
        'pounding head',
        'head s pounding',
        'my head is killing me',
        'head is banging',
        'banging head',
        'hoofd bonst',
        'hoofd bonkt',
        'hoofd klopt',
        'bonkend hoofd',
        'hoofd barst',
        'hoofd ontploft',
        'koppijn',
        // "Kop" alone is also a cup ("kop koffie"): only with what it does.
        'kop doet zeer',
        'kop doet pijn',
        'kop doet zo zeer',
        'kop doet echt zeer',
        'pijn in mn kop',
        'pijn in mijn kop',
        'pijn in m n kop',
        'zere kop',
        'bonkende kop',
        'bonzende kop',
        'kloppende kop',
        'kop bonkt',
        'kop bonst',
        'kop klopt',
        'kop barst',
        'bonkende hoofd',
        'bonzende hoofd',
        'hoofd doet zeer',
        // Slang and typos read in the trial: "head is killing me tbh",
        // "hedache again behind my eyes".
        'head is killing me',
        'head s killing me',
        'head killing me',
        'head was killing me',
        'head has been killing me',
        'head is splitting',
        'hedache',
        'hedaches',
        'headach',
        'headace',
        'haedache',
        'headahce',
        'hoofpijn',
        'hoofdpyn',
        'headache',
        'headaches',
        'migraine',
        'head hurts',
        'head is pounding',
        'eye strain',
        'hoofdpijn',
        // "Slapen" are also the temples ("druk bij m'n slapen").
        'bij mijn slapen',
        'bij m n slapen',
        'bij de slapen',
        'op mijn slapen',
        'op m n slapen',
        'slapen en voorhoofd',
        'migraine',
        'migraineaanval',
        'migraine aanval',
        'migraines',
      ],
      answeredBy:
          r'temple|forehead|behind (my|the|my left|my right) eyes?|'
          r'back of (my|the) head|one side|left side|right side|'
          r'throbbing|pounding|pressure|dull|sharp|band|'
          r'voorhoofd|bonzend|bonkend|bonkt|bonst|kloppend|klopt|drukkend|'
          r'druk|zeurend|scherp|aan (een|één|1|de linker|de rechter) ?kant|'
          r'links|rechts|achter (mijn|mn|m n|de) (linker|rechter)?ogen?|'
          r'achter (mijn|mn|m n|de) (linker|rechter)?oog|slaap|slapen|'
          r'achterhoofd|nek',
    ),
    Situation(
      'dizziness',
      keywords: [
        'dizzy',
        'dizziness',
        'light headed',
        'lightheaded',
        'woozy',
        'spinning',
        'cotton wool',
        'duizelig',
        'licht in het hoofd',
        'licht in mijn hoofd',
        'licht in mn hoofd',
        'licht in m n hoofd',
        // Read in the trial: "zwart voor mn ogen bij opstaan", "even
        // draaierig".
        'draaierig',
        'duizelingen',
        'duizeligheid',
        'zwart voor mn ogen',
        'zwart voor m n ogen',
        'zwart voor mijn ogen',
        'zwart voor de ogen',
        'zwart voor ogen',
        'sterretjes voor mn ogen',
        'sterretjes voor mijn ogen',
        'head rush',
        'head rushes',
        'went black for a second',
      ],
      answeredBy:
          r'light headed|lightheaded|faint|spinning|room spins|cotton wool|'
          r'foggy|flauw|draait',
    ),
    Situation(
      'stomach',
      keywords: [
        'gurgling',
        'gurgles',
        'rumbling',
        'rommelt',
        'rommelende',
        'gerommel',
        'borrelt',
        'was sick',
        'been sick',
        'being sick',
        'sick twice',
        'vomited',
        'feel a bit sick',
        'feeling a bit sick',
        'bit sick',
        'dunne ontlasting',
        'diarree',
        'the runs',
        'threw up',
        'throwing up',
        'feel sick to my stomach',
        'obstipatie',
        'constipated',
        'constipation',
        'maagzuur',
        'brandend maagzuur',
        'zuurbranden',
        'reflux',
        'feel really sick',
        'feel so sick',
        'feeling sick',
        'feeling really sick',
        'going to be sick',
        'gonna be sick',
        'voel me misselijk',
        'overgeven',
        'spugen',
        'kotsen',
        'stomach',
        'tummy',
        'nausea',
        'nauseous',
        'feel sick',
        'bloated',
        'bloating',
        'diarrhoea',
        'diarrhea',
        'cramps',
        'indigestion',
        'heartburn',
        'buikpijn',
        'maagpijn',
        'misselijk',
        'opgeblazen',
        'diarree',
        'buikkramp',
        'straight through me',
        'right through me',
        'ibs is',
        'ibs flare',
        // Read in the trial: "belly pain and gassy lol".
        'belly pain',
        'belly ache',
        'bellyache',
        'belly cramps',
        'sore belly',
        'gassy',
        'trapped wind',
        'farty',
        'flatulence',
        'stomach cramps',
        'crampy stomach',
        'winderig',
        'buikkrampen',
        'darmkrampen',
        'krampen in mijn buik',
        'krampen in mn buik',
        'pijn in mijn buik',
        'pijn in mn buik',
        'last van mijn buik',
        'last van mn buik',
      ],
      answeredBy:
          r'after eating|after (lunch|dinner|breakfast)|ate|cramp|bloat|'
          r'sick|nause|na het eten|kramp|opgeblazen|misselijk',
    ),
    // A cut or graze: clean and cover, not rest, ice and compression.
    Situation(
      'wound',
      keywords: [
        'grazed',
        'graze',
        'scraped my',
        'scraped it',
        'cut my',
        'cut myself',
        'cut it open',
        'gashed',
        'sliced my',
        'schaafwond',
        'geschaafd',
        'geschraapt',
        'snee',
        'gesneden',
        'opengehaald',
      ],
      // Where it is matters little for cleaning it: no question first.
      answeredBy: r'.',
    ),
    Situation(
      'injury',
      keywords: [
        'sprained',
        'sprain',
        'twisted my',
        'twisted ankle',
        'rolled my ankle',
        'rolled ankle',
        'swollen ankle',
        'swollen knee',
        'swollen',
        'swelling',
        'inflamed',
        'inflammation',
        'pulled a muscle',
        'pulled muscle',
        'strained',
        'strain',
        'injured',
        'injury',
        'tendon',
        'tendonitis',
        'tendinitis',
        'bruised',
        'pain after gym',
        'pain after the gym',
        'pain after training',
        'pain after my workout',
        'hurt at the gym',
        'hurt it at the gym',
        'hurt myself at the gym',
        'hurt my wrist',
        'hurt my ankle',
        'hurt my knee',
        'hurt my shoulder',
        'went over on',
        'went over my',
        'gone over on',
        'puffy',
        'opgezet',
        // A wrist or ankle on its own is not an injury: "my wrist hurts
        // from carrying the baby" is pain; "sprained", "rolled", "fell" are.
        'verstuikt',
        'verzwikt',
        'gezwollen',
        'zwelling',
        'ontstoken',
        'ontsteking',
        'verrekt',
        'blessure',
        'geblesseerd',
        'peesontsteking',
        'gekneusd',
        'pijn na het sporten',
        'pijn na de sportschool',
        // Something snapping or popping can be a torn muscle or tendon.
        'felt something snap',
        'something snapped',
        'something popped',
        'felt a pop',
        'iets knappen',
        'voelde knappen',
        'knapte',
        'omgeslagen',
        'gestoten',
        'tussen de deur',
      ],
      answeredBy:
          r'weight|walk|limp|stand on|swollen|swelling|bruis|move|use it|lift|'
          r'lopen|staan|steunen|gezwollen|blauw|bewegen|gebruiken|tillen',
      physio: true,
    ),
    Situation(
      'pain',
      keywords: [
        'back pain',
        'my back',
        'knee',
        'shoulder',
        'neck',
        'hip',
        'joint',
        'muscle',
        'hurts',
        'aching',
        'ache',
        'sore',
        'pain',
        'rugpijn',
        'mijn rug',
        'rug',
        'knie',
        'schouder',
        'nek',
        'heup',
        'spier',
        'pijn',
      ],
      answeredBy:
          r'sharp|dull|stiff|stabbing|burning|throbbing|shooting|'
          r'scherp|zeurend|stijf|stekend|brandend|kloppend|schietend',
      physio: true,
    ),
    Situation(
      'fatigue',
      keywords: [
        'running on fumes',
        'on fumes',
        'i m wrecked',
        'im wrecked',
        'so wrecked',
        'feel wrecked',
        'totally wrecked',
        'ben kapot',
        'echt kapot',
        'zo kapot',
        'kapot moe',
        'gesloopt',
        'groggy',
        'suf',
        'zo moe',
        'constant moe',
        'knackered',
        'zombie',
        'tired',
        'exhausted',
        'no energy',
        'low energy',
        'drained',
        'fatigue',
        'fatigued',
        'worn out',
        'run down',
        'sluggish',
        'knackered',
        'shattered',
        'wiped out',
        'done in',
        'moe',
        'uitgeput',
        'geen energie',
        'futloos',
        'doodmoe',
        'doodop',
        'bekaf',
        // A crash after doing too much (ME/CFS, long covid), and the
        // brain fog that comes with it.
        'crash',
        'crashed out',
        'crashing',
        'crashdag',
        'crashdagen',
        'crash day',
        'crash days',
        'pem',
        'post exertional malaise',
        'post-exertional malaise',
        'brain fog',
        'brainfog',
        'foggy',
        'hersenmist',
        'hoofd vol watten',
      ],
      answeredBy: r'sleepy|drowsy|heavy|drained|even after|slaperig|zwaar|leeg',
    ),
    Situation(
      'stress',
      keywords: [
        'k kan niet meer',
        'ik kan niet meer',
        // Low mood, also in Flemish ("triestig", "wenen").
        'triestig',
        'verdrietig',
        'voel me leeg',
        'voel mij leeg',
        'beetje leeg',
        'zitten wenen',
        'zitten huilen',
        'wenen',
        'feel empty',
        'feeling empty',
        'crying for no reason',
        'keep crying',
        'kan het niet meer aan',
        'can t cope',
        'cant cope',
        'cannot cope',
        'humeur is nog laag',
        'humeur is wat laag',
        'humeur is nog wat laag',
        'stemming is laag',
        'stemming is nog wat laag',
        'freaking out',
        'burnt out',
        'burned out',
        'ongerust',
        'knot in my stomach',
        'knot in my tummy',
        'knoop in mn maag',
        'knoop in mijn maag',
        'butterflies',
        'cant switch my brain off',
        'can t switch my brain off',
        'can t switch off',
        'cant switch off',
        'catastrophising',
        'catastrophizing',
        'wound up',
        'sinking feeling',
        'overthinking',
        'spiralling',
        'spiraling',
        'kan mn hoofd niet uitzetten',
        'weepy',
        'feeling flat',
        'so flat',
        'nergens zin in',
        'zit er doorheen',
        'zit er mentaal doorheen',
        'really down',
        'so down',
        'feeling really down',
        'zo down',
        'echt down',
        'down van',
        'voel me down',
        'really low',
        'so low',
        'feel low',
        'feeling really low',
        'in een dip',
        'dip',
        'teary',
        'tearful',
        'huilerig',
        'gespannen',
        'gestresst',
        'worrying',
        'worry about',
        'worried about',
        'piekeren',
        'pieker',
        'zit te piekeren',
        'schrik dat',
        'bang dat',
        'cried',
        'crying',
        'huilen',
        'gehuild',
        'nothing feels fun',
        'alles voelt zwaar',
        'burn out',
        'burnout',
        'burn-out',
        'on edge',
        'panicky',
        'paniekerig',
        'stressed',
        'stress',
        'anxious',
        'anxiety',
        'overwhelmed',
        'worried',
        'on edge',
        'feeling low',
        'feeling down',
        'down today',
        'gestrest',
        'stress',
        'angstig',
        'onrustig',
        'somber',
        'humeur is laag',
        'humeur laag',
        'slecht humeur',
        'overweldigd',
        'zorgen',
      ],
      answeredBy:
          r'work|deadline|family|money|relationship|exam|because|about|'
          r'werk|familie|geld|relatie|tentamen|omdat|over',
    ),
    Situation(
      'exercise',
      keywords: [
        'workout',
        'work out',
        'worked out',
        'went for a run',
        'running',
        'gym',
        'training',
        'trained',
        'cycling',
        'went for a walk',
        'swim',
        'yoga',
        'hardlopen',
        'gesport',
        'sporten',
        'getraind',
        'fietsen',
        'gezwommen',
        'wandeling',
      ],
      answeredBy:
          r'felt (good|great|fine|ok|hard|tough)|easy|hard|pain|sore|'
          r'tired|voelde|zwaar|makkelijk|pijn',
    ),
  ];

  /// Can't walk or put weight on it: get it checked today.
  static final RegExp _cannotBearWeight = RegExp(
    r'\b((can ?t|cannot|can not|unable to|couldn ?t|could not|barely|hardly) '
    r'(walk|stand|put (any )?weight|bear weight|move it|move my)|'
    r'kan (ik |je |hij |ze )?(er )?(niet|nauwelijks|amper|bijna niet|haast niet) '
    r'(lopen|staan|steunen|op staan)|'
    r'kan er niet op (staan|steunen|lopen)|niet (be)?lasten)',
  );

  static final RegExp _alsoWord = RegExp(
    r'\b(also|too|as well|plus|ook|eveneens|daarnaast|bovendien)\b',
  );

  static final RegExp _lowMood = RegExp(
    r'\b(triest\w*|verdrietig|somber\w*|leeg|wenen|huil\w*|gehuild|down|low|'
    r'sad|empty|crying|cried|weepy|flat|nergens zin)\b',
  );

  static const Set<String> _morePrecise = {'injury', 'headache', 'stomach'};

  static final RegExp _periodPain = RegExp(
    // Pain from a period, not a period mentioned ("ongesteld over 2
    // dagen, dus weer migraine").
    r'\b(period pains?|period cramps?|cramps? from my period|'
    r'menstrual (pain|cramps?)|menstruatiepijn|menstruatiekramp\w*|'
    r'(period|ongesteld|menstruatie)\W+(\w+\W+){0,4}(pain|cramps?|pijn|'
    r'buikpijn|buikkramp\w*|kramp\w*)|(pain|cramps?|pijn|buikpijn|buikkramp\w*|kramp\w*)\W+(\w+\W+){0,4}'
    r'(period|ongesteld|menstruatie))\b',
  );

  /// Legs and feet: questions and warnings are about walking on it.
  static final RegExp _leg = RegExp(
    r'\b(ankle|knee|foot|feet|leg|hip|calf|shin|toe|toes|hamstring|achilles|'
    r'enkel|knie|voet|voeten|been|benen|heup|kuit|scheen|teen|tenen)\b',
  );

  /// Situations where not being able to walk on it is a red flag.
  static const Set<String> _weightBearing = {'injury', 'pain'};

  /// Complaints that often come with an earlier cold-like entry: noted
  /// alongside it (never said to be the cause).
  static const Set<String> _explainedByCause = {
    'sleep',
    'fatigue',
    'dizziness',
    'headache',
    'cold',
    'stomach',
  };

  static final RegExp _needsChecking = RegExp(
    // "Erger dan gisteren", not "rug is erger dan schouder".
    r'\b(worse than (yesterday|before|last)|(slechter|erger) dan (gisteren|'
    r'gister|eergisteren|vanochtend|eerst|voorheen|vorige week|vorige keer)|'
    r'unstable|'
    r'instabiel|gives way|giving way|gave way|gaf mee|zakt door|zakte door|'
    r'zwikt|locks|locking|locked|op slot|blokkeert|more swollen|dikker '
    r'geworden|dikker dan)\b',
  );

  static final RegExp _limb = RegExp(
    r'\b(ankle|knee|foot|feet|leg|hip|calf|shin|toe|toes|hamstring|achilles|'
    r'wrist|arm|hand|elbow|shoulder|finger|thumb|enkel|knie|voet|voeten|been|'
    r'benen|heup|kuit|scheen|teen|tenen|pols|elleboog|schouder|vinger|duim)\b',
  );

  /// The same complaint in another recent entry ([recent]): what the
  /// question asks was said there, or the earlier reply asked it. For pain
  /// and injuries, the same part of the body ("knee" yesterday, "knee"
  /// today; not the back).
  bool _toldBefore(Situation s, String text, List<String> recent) {
    if (recent.isEmpty) return false;
    final parts = LocalClassifier.bodyPartsIn(text);
    for (final r in recent) {
      if (!detect(r).any((x) => x.id == s.id)) continue;
      if (s.id == 'pain' || s.id == 'injury') {
        if (parts.isEmpty ||
            LocalClassifier.bodyPartsIn(r).intersection(parts).isEmpty) {
          continue;
        }
      }
      return true;
    }
    return false;
  }

  /// The question for [s], without the part [text] already answers: what
  /// set a pain off, when they said ("sore from deadlifts", "na het
  /// tillen van dozen").
  String _question(Situation s, String text) =>
      s.id == 'pain' && Clarifier.saysCause(text)
      ? _t('guide.pain.question_kind')
      : _t('guide.${s.id}.question');

  /// Running: a long run, miles, a race ("18 miles this morning").
  static final RegExp _running = RegExp(
    r'\b(run|runs|running|ran|jog\w*|parkrun|marathon|long run|miles?|'
    r'tempo|hardlo\w*|duurloop|duurlopen|gelopen)\b',
  );

  /// "Happens most long runs": a running complaint that keeps coming back.
  static final RegExp _recurringRun = RegExp(
    r'\b(most (long )?runs|every (long )?run|each (long )?run|'
    r'all my long runs|(on|in) (most|every|all) (my )?(long )?runs|'
    r'(bij|na) (elke|iedere|de meeste) (lange )?(duurloop|duurlopen|loop|'
    r'run|training)|elke keer als ik (hard)?loop)\b',
  );

  static final RegExp _persistent = RegExp(
    r'\b(weeks?|for days|few days|several days|\d+ days|getting worse|'
    r'worse and worse|not improving|keeps coming back|weken|al dagen|'
    r'steeds erger|wordt erger|blijft terugkomen)\b',
  );

  /// Every keyword with its situation, longest first, so "sore throat"
  /// (a cold) wins over "sore" (pain) and "slept badly" over "slept".
  static final List<(RegExp, Situation)> _keywords = () {
    final all = [
      for (final s in situations)
        for (final k in s.keywords)
          (TextUtils.normalize(k.replaceAll("'", ' ')), s),
    ]..sort((a, b) => b.$1.length.compareTo(a.$1.length));
    return [
      for (final (k, s) in all)
        if (k.isNotEmpty) (RegExp('\\b${RegExp.escape(k)}\\b'), s),
    ];
  }();

  /// [text], normalized, with the keywords of situations other than [keep]
  /// blanked out, so "sore throat" or "hoofdpijn" don't read as pain.
  String withoutOtherSituations(
    String text, {
    Set<String> keep = const {'pain', 'injury'},
  }) {
    var masked =
        ' ${TextUtils.normalize(TextUtils.withoutNonComplaints(text).replaceAll("'", ' '))} ';
    for (final (pattern, s) in _keywords) {
      if (keep.contains(s.id)) continue;
      masked = masked.replaceAllMapped(pattern, (m) => '#' * m[0]!.length);
    }
    return masked;
  }

  /// Situations in [text], ordered by where they are first mentioned.
  /// The journal category and an English label for a situation, used to
  /// tag entries (labels are in English, like the model's).
  static Topic topicOf(Situation s) => switch (s.id) {
    'sleep' => const Topic(HealthDomain.sleep, 'Poor sleep'),
    'fatigue' => const Topic(HealthDomain.sleep, 'Fatigue'),
    'cold' => const Topic(HealthDomain.respiratory, 'Cold / flu'),
    'hay_fever' => const Topic(HealthDomain.respiratory, 'Hay fever'),
    'headache' => const Topic(HealthDomain.headache, 'Headache'),
    'dizziness' => const Topic(HealthDomain.headache, 'Dizziness'),
    'stomach' => const Topic(HealthDomain.digestive, 'Stomach upset'),
    'injury' => const Topic(HealthDomain.injury, 'Injury'),
    'wound' => const Topic(HealthDomain.injury, 'Injury'),
    'pain' => const Topic(HealthDomain.pain, 'Pain'),
    'period_pain' => const Topic(HealthDomain.pain, 'Period cramps'),
    'stress' => const Topic(HealthDomain.mental, 'Stress'),
    'exercise' => const Topic(HealthDomain.fitness, 'Workout'),
    _ => const Topic(HealthDomain.general, 'General note'),
  };

  /// When to see a GP about [s], as the guide says it.
  String gpFor(Situation s) => _t('guide.${s.id}.gp');

  /// Topics named in [text] by keyword, the main one first. An activity is
  /// not an extra topic next to a complaint ("rolled my ankle running").
  /// A medicine taken or asked about is a topic of its own.
  List<Topic> topicsIn(String text) {
    final found = detect(text);
    final normalized = TextUtils.normalize(text.replaceAll("'", ' '));
    // A medicine taken ("ibuprofen genomen"), not one asked about ("is it
    // all right to take ibuprofen?").
    final medicine =
        _medicine.hasMatch(normalized) &&
        (_tookMedicine.hasMatch(normalized) ||
            !_asksToTake.hasMatch(normalized));
    // Food, coffee, alcohol and smoking, for finding triggers.
    final lifestyle = [
      if (_food.hasMatch(normalized)) 'Food',
      if (_caffeine.hasMatch(normalized) && !_noCaffeine.hasMatch(normalized))
        'Caffeine',
      if (_alcohol.hasMatch(normalized)) 'Alcohol',
      if (_smoking.hasMatch(normalized)) 'Smoking',
    ];
    return [
      for (final (i, s) in found.indexed)
        if (i == 0 || s.id != 'exercise') topicOf(s),
      if (medicine) const Topic(HealthDomain.medication, 'Medicine'),
      if (lifestyle.isNotEmpty)
        Topic(HealthDomain.nutrition, lifestyle.join(' & ')),
    ];
  }

  static final RegExp _tookMedicine = RegExp(
    r'\b(took|taken|taking|have taken|had (a|some|two|my)|popped|i m on|'
    r'i am on|on (my )?(meds|medication|tablets)|genomen|ingenomen|geslikt|'
    r'slik|gebruik|neem (al|elke|iedere))\b',
  );
  static final RegExp _asksToTake = RegExp(
    r'\b((can|could|should|may|shall) i (take|have|use)|is it (ok|okay|all '
    r'right|alright|safe|fine) to (take|use|have)|is \w+ (all right|ok|okay|'
    r'safe|fine)|mag ik|kan ik|moet ik|zal ik)\b',
  );
  static final RegExp _food = RegExp(
    r'\b(ate|eaten|eating|curry|pizza|takeaway|take away|kebab|burger|'
    r'sandwich|porridge|crisps|chips|chocolate|sweets|spicy|gluten|lactose|'
    r'dairy|skipped (lunch|breakfast|dinner|a meal|meals)|lunch|breakfast|'
    r'dinner|gegeten|ontbijt|avondeten|pittig|zuivel|patat|friet|snoep|'
    r'(lunch|ontbijt|avondeten) overgeslagen)\b',
  );
  static final RegExp _caffeine = RegExp(
    r'\b(coffee|coffees|koffie|koffies|caffeine|cafeine|cafeïne|espresso|'
    r'cappuccino|latte|energy drinks?|red bull|monster)\b',
  );
  static final RegExp _noCaffeine = RegExp(
    r'\b(no|geen|zonder|without|skipped (my )?|voor de|voor mijn|voor mn|'
    r'before (my |the |any )?|cut out|gestopt met|stopped)\s+(\w+\s+)?(coffee|'
    r'koffie|caffeine|cafeine|cafeïne)\b',
  );
  static final RegExp _alcohol = RegExp(
    r'\b(alcohol|beers?|biertjes?|bier|pints?|wine|wijn|wijntjes?|drunk|'
    r'dronken|hungover|hangover|kater|borrel\w*|cocktails?|vodka|gin|'
    r'whisky|prosecco|shots)\b',
  );
  static final RegExp _smoking = RegExp(
    r'\b(smok\w*|cigarettes?|cigs|fags?|vape|vaping|vapes|gerookt|roken|'
    r'rook|sigaret\w*|peuken|shag)\b',
  );

  /// Common medicines by name, and taking tablets, in English and Dutch.
  static final RegExp _medicine = RegExp(
    r'\b(paracetamol|panadol|calpol|ibuprofen|nurofen|advil|naproxen|'
    r'aspirin|aspirine|codeine|co ?codamol|diclofenac|voltaren|loratadine|'
    r'cetirizine|antihistamines?|piriton|gaviscon|rennie|omeprazole|'
    r'imodium|loperamide|antibiotics?|antibiotica|amoxicillin|metformin|'
    r'amlodipine|sertraline|citalopram|inhaler|puffer|pufje|oramorph|'
    r'tramadol|naproxen|neusspray|nasal spray|sumatriptan|triptan|'
    r'took (a |some |my |two )?(tablets?|pills?|painkillers?|meds|medicine)|'
    r'pijnstiller(s)? genomen|tablet(ten)? genomen|pil(len)? genomen|'
    r'mijn medicijnen|my meds|my medication)\b',
  );

  /// Whether [s] is part of [main] rather than a complaint of its own:
  /// feeling sick with a headache (a migraine).
  static bool belongsTo(Situation main, Situation s) =>
      main.id == 'headache' && s.id == 'stomach';

  static Situation? byId(String? id) =>
      situations.where((s) => s.id == id).firstOrNull;

  List<Situation> detect(String text) {
    var masked =
        ' ${TextUtils.normalize(TextUtils.withoutNonComplaints(text).replaceAll("'", ' '))} ';
    final first = <Situation, int>{};
    for (final (pattern, s) in _keywords) {
      for (final m in pattern.allMatches(masked).toList()) {
        if (!first.containsKey(s) || m.start < first[s]!) first[s] = m.start;
        // Blank out the match so shorter keywords inside it don't count.
        masked = masked.replaceRange(m.start, m.end, '#' * (m.end - m.start));
      }
    }
    final found = [
      for (final e
          in first.entries.toList()..sort((a, b) => a.value.compareTo(b.value)))
        e.key,
    ];
    // Injuries, headaches and stomach complaints are more specific than
    // general pain ("knee is inflamed", "light hurts my eyes"), whose
    // "keep moving" tip would contradict theirs.
    if (found.any((s) => _morePrecise.contains(s.id))) {
      found.removeWhere((s) => s.id == 'pain');
    }
    // Sneezing and a runny nose with hay fever are the hay fever.
    if (found.any((s) => s.id == 'hay_fever')) {
      found.removeWhere((s) => s.id == 'cold');
    }
    return found;
  }

  /// The direction of the next reply, or null when no situation matches
  /// (the model then replies freely).
  ///
  /// [turns] is this entry as (isUser, text), ending with the user's latest
  /// message. [earlier] are other entries from the last 24 hours, newest
  /// first. [understood] is the situation the on-device classifier
  /// recognised in the entry; it is used only when no keyword matches.
  /// [recent] are what the user wrote in other entries of the last few
  /// days: what was said there isn't asked again. With [painNotInjury] the
  /// entry was logged as pain, not an injury (a swollen joint with
  /// arthritis).
  GuideDecision? decide({
    required List<(bool, String)> turns,
    List<String> earlier = const [],
    int? severity,
    String? understood,
    List<String> recent = const [],
    bool painNotInjury = false,
  }) {
    final userTexts = [
      for (final (isUser, text) in turns)
        if (isUser) text,
    ];
    if (userTexts.isEmpty) return null;
    final allText = userTexts.join('\n');
    final everything = detect(allText);
    final assistantTurns = [
      for (final (isUser, text) in turns)
        if (!isUser) text,
    ];
    bool isQuestion(String t) =>
        t.contains('?') ||
        situations.any((s) => t.contains(_t('guide.${s.id}.question'))) ||
        t.contains(_t('guide.period_pain.question')) ||
        t.contains(_t('guide.injury.question_arm'));
    // A note that only says what was logged ("I've noted the soreness
    // from your workout") is not advice: advice can still come.
    final notes = [
      for (final k in const [
        'soreness_good',
        'soreness_noted',
        'soreness_usual',
        'soreness_unsure',
      ])
        _t('guided.$k'),
    ];
    final advised = assistantTurns.any(
      (t) => !isQuestion(t) && !notes.any(t.startsWith),
    );
    // A later message about something else ("dizzy for 10 seconds, sat
    // in the car" after a headache), once the app replied: the reply is
    // about that, not the headache again. An answer
    // to the app's first question ("also sick and light hurts", after
    // "where is the headache?") belongs with the first message.
    final inLatest = userTexts.length > 1 && advised
        ? detect(userTexts.last)
        : const <Situation>[];
    // "It hurts" after a sprain is still about the sprain, and feeling sick
    // after a headache is still about the headache (a migraine).
    final earlierMain = everything.firstOrNull;
    final detected =
        inLatest.any((s) => s.id != 'pain') &&
            !(earlierMain != null &&
                inLatest.every(
                  (s) => s == earlierMain || belongsTo(earlierMain, s),
                ))
        ? inLatest
        : everything;
    var found = detected.isNotEmpty ? detected : [?byId(understood)];
    // Asked about the headache, answered about the dizziness ("dizzy for
    // 10 seconds, sat in the car with water"): the reply is about the
    // dizziness, not the headache.
    if (!advised &&
        userTexts.length > 1 &&
        assistantTurns.any(isQuestion) &&
        found.isNotEmpty) {
      final answered = detect(userTexts.last);
      // "Ik word ook misselijk": added to the headache, which it belongs
      // to (a migraine), not instead of it.
      final adds = _alsoWord.hasMatch(TextUtils.normalize(userTexts.last));
      final partOf =
          found.first.id == 'headache' &&
          answered.any((s) => s.id == 'stomach');
      if (!adds &&
          !partOf &&
          answered.isNotEmpty &&
          !answered.contains(found.first) &&
          answered.every(found.contains) &&
          !_answered(found.first, userTexts.last)) {
        found = answered;
      }
    }

    // Does this continue something from earlier today?
    Situation? cause;
    String? earlierText;
    for (final text in earlier) {
      final before = detect(text);
      final c = before.where((s) => s.cause).firstOrNull;
      if (c != null &&
          (found.isEmpty ||
              found.any((s) => _explainedByCause.contains(s.id)))) {
        cause = c;
        earlierText = text;
        break;
      }
      if (found.isNotEmpty && before.any((s) => s.id == found.first.id)) {
        earlierText = text;
        break;
      }
    }
    // A cause mentioned in this same entry ("because of my cold").
    cause ??= found.where((s) => s.cause).firstOrNull;

    // Period cramps get their own reply, never "your stomach is playing
    // up".
    if (_periodPain.hasMatch(TextUtils.normalize(allText)) &&
        found.any((s) => s.id == 'stomach' || s.id == 'pain')) {
      found = [
        periodPainSituation,
        for (final s in found)
          if (s.id != 'stomach' && s.id != 'pain') s,
      ];
    }

    final first = found.firstOrNull ?? cause;
    if (first == null) return null;
    // Logged as pain (a swollen joint with arthritis): pain advice, no RICE.
    final primary = painNotInjury && first.id == 'injury'
        ? JournalGuide.situations.firstWhere((x) => x.id == 'pain')
        : first;

    final asked = assistantTurns.any(isQuestion);
    final latest = userTexts.last;
    final continues = earlierText != null;

    final urgent =
        found.any((s) => _weightBearing.contains(s.id)) &&
        _cannotBearWeight.hasMatch(
          TextUtils.normalize(allText.replaceAll("'", ' ')),
        );

    // Low mood: how long, unless that is known; then no question at all.
    final lowMood = MoodSupport.saysLowMood(allText);
    final moodKnown =
        lowMood &&
        (MoodSupport.saysDuration(allText) ||
            recent.any(MoodSupport.saysLowMood));
    final GuideStep step;
    if (urgent) {
      // No questions first: get it checked.
      step = GuideStep.advise;
    } else if (latest.contains('?')) {
      step = GuideStep.advise;
    } else if (advised) {
      step = GuideStep.followUp;
    } else if (!asked &&
        !continues &&
        (!_answered(primary, allText) || (lowMood && !moodKnown)) &&
        !(lowMood && moodKnown) &&
        // The same complaint in a recent entry ("knee" yesterday): told
        // already, so advice rather than the same question again.
        !_toldBefore(primary, allText, recent) &&
        assistantTurns.isEmpty) {
      step = GuideStep.ask;
    } else {
      step = GuideStep.advise;
    }

    final normalizedAll = TextUtils.normalize(allText);
    final normalizedLatest = TextUtils.normalize(latest);
    bool given(String text) => assistantTurns.any((t) => t.contains(text));
    final lastWasQuestion =
        assistantTurns.isNotEmpty && isQuestion(assistantTurns.last);
    final leg = _leg.hasMatch(normalizedAll);
    // Worse than yesterday, swelling or giving way in a joint or limb:
    // "have it checked" ("nek erger dan eergisteren" is not a swollen
    // knee).
    final checking =
        _needsChecking.hasMatch(normalizedAll) && _limb.hasMatch(normalizedAll);
    // Also later in the entry: "7 out of 10" or "two weeks now" told
    // after the first reply still brings the GP (once).
    final needsGp =
        step != GuideStep.ask &&
        ((severity != null && severity >= 7) ||
            _persistent.hasMatch(normalizedAll) ||
            checking);
    final gpFor = cause ?? primary;
    final gp = checking ? _t('guide.check_joint') : _t('guide.${gpFor.id}.gp');
    final runRecurring = _t('guide.run_recurring');
    final recurringRun =
        _running.hasMatch(normalizedAll) &&
        _recurringRun.hasMatch(normalizedLatest) &&
        !given(runRecurring);
    // Once per entry: when it is worth seeing the GP (or a physio), or
    // else that the notes are ready for when they do; and that the notes
    // for the appointment are ready.
    final settle = _t(gpFor.physio ? 'guide.settle_physio' : 'guide.settle');
    final referred = given(gp) || given(settle) || given(runRecurring);
    final gpNotes = [
      if (recurringRun) runRecurring,
      if (needsGp && !given(gp))
        gp
      else if (step == GuideStep.advise && !referred && !recurringRun)
        settle,
    ];
    final visit = _t('guide.visit');
    // "Your notes are ready on the Visit tab for when you see your GP"
    // already says where the notes are.
    if (gpNotes.isNotEmpty && !given(visit) && !gpNotes.contains(settle)) {
      gpNotes.add(visit);
    }

    return GuideDecision(
      step: step,
      primary: primary,
      ack: switch (step) {
        GuideStep.followUp => _t('guide.noted'),
        _ when cause != null && earlierText != null => _t('guide.link'),
        // They just answered our question.
        GuideStep.advise when lastWasQuestion && !latest.contains('?') => _t(
          'guide.thanks',
        ),
        GuideStep.advise when advised => _t('guide.noted'),
        _ => _t('guide.${primary.id}.ack'),
      },
      link: cause != null && earlierText != null ? _t('guide.link') : null,
      earlierText: earlierText,
      question: step != GuideStep.ask
          ? null
          : primary.id == 'injury' && !leg
          ? _t('guide.injury.question_arm')
          // Low mood: how long, never what they did to feel this way, even
          // when the entry is about sleep or tiredness too ("al weken moe
          // en nergens zin in").
          : (primary.id == 'stress' && _lowMood.hasMatch(normalizedAll)) ||
                lowMood
          ? _t('guide.stress.question_mood')
          : _question(primary, allText),
      gpNote: urgent || gpNotes.isEmpty ? null : gpNotes.join(' '),
      urgentNote: urgent
          ? _t(leg ? 'guide.injury.urgent' : 'guide.injury.urgent_arm')
          : null,
    );
  }

  /// The situation a classified entry's category points to.
  static Situation? forDomain(HealthDomain domain) {
    final id = switch (domain) {
      HealthDomain.headache => 'headache',
      HealthDomain.sleep => 'sleep',
      HealthDomain.respiratory => 'cold',
      HealthDomain.digestive => 'stomach',
      HealthDomain.pain => 'pain',
      HealthDomain.injury => 'injury',
      HealthDomain.mental => 'stress',
      HealthDomain.fitness => 'exercise',
      _ => null,
    };
    return situations.where((s) => s.id == id).firstOrNull;
  }

  /// Reply without a language model. [brief] (the direct tone) leaves out
  /// the sympathetic opening line, but keeps a link to an earlier entry.
  String compose(GuideDecision d, {bool brief = false}) {
    final body = [?d.urgentNote, ?d.question, ?d.gpNote];
    // The opening line is all there is when nothing new is added ("Got it,
    // I've added that"), so even the direct tone keeps it then.
    return [
      if (!brief || d.link != null || body.isEmpty) d.ack,
      ...body,
    ].join(' ');
  }

  static bool _answered(Situation s, String text) => RegExp(
    '\\b(${s.answeredBy})',
  ).hasMatch(TextUtils.normalize(text.replaceAll("'", ' ')));
}
