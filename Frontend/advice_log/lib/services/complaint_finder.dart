import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/local_classifier.dart';
import 'package:advice_log/services/text_utils.dart';

/// One complaint in a message: its category, the body part for pain and
/// injuries, an English label and the words it came from.
class Complaint {
  const Complaint(
    this.domain,
    this.tag, {
    this.part,
    this.situation,
    this.text = '',
  });

  final HealthDomain domain;

  /// English label, e.g. "Shoulder pain" or "Stress".
  final String tag;

  /// Grouped body part ("back", "shoulder") for pain and injuries.
  final String? part;

  /// The journal situation it matched ("stress", "fatigue"), if any.
  final String? situation;

  /// The part of the message it was found in.
  final String text;

  bool get isBody => isBodyDomain(domain);

  Topic get topic => Topic(domain, tag);

  static bool isBodyDomain(HealthDomain d) =>
      d == HealthDomain.pain || d == HealthDomain.injury;

  @override
  String toString() => '$tag${part == null ? '' : ' [$part]'}';
}

/// Splits a message into the separate complaints it describes, and decides
/// which clauses are about the same problem.
///
/// A message like "rug en schouder allebei zeer, en ik slaap slecht" holds
/// three complaints (back, shoulder, sleep), while "knee is sore, swollen
/// and stiff, worse on stairs" is one, however many clauses it has. The
/// rules:
///
/// - the message is cut into clauses at sentence ends and at words that
///   start a new thought ("but", "maar", ", and my", "daarnaast");
/// - each clause is checked on its own, so a keyword in one clause doesn't
///   colour another, and a clause with no keyword can be read by the
///   understanding model (which was trained on single complaints);
/// - pain or an injury is one complaint per body part; a clause that names
///   no part ("it's worse at night") belongs to the problem before it, and
///   pain that spreads ("shooting down my leg") stays one complaint where
///   it starts;
/// - other categories are one complaint each.
class ComplaintFinder {
  ComplaintFinder({
    JournalGuide? guide,
    LocalClassifier? classifier,
    this.conditions,
  }) : _guide = guide ?? JournalGuide(),
       _classifier = classifier ?? LocalClassifier();

  final JournalGuide _guide;
  final LocalClassifier _classifier;

  /// The user's long-term conditions: with arthritis, stiff or swollen
  /// joints are that condition, not an injury.
  final List<String> Function()? conditions;

  static final RegExp _jointCondition = RegExp(
    r'arthri|artri|artro|osteo|reuma|rheuma|jicht|gout|lupus|psoria',
    caseSensitive: false,
  );

  static const Set<String> _joints = {
    'hand',
    'finger',
    'wrist',
    'knee',
    'hip',
    'ankle',
    'toe',
    'shoulder',
    'elbow',
    'thumb',
    'knuckle',
    'foot',
  };

  bool get _hasJointCondition {
    try {
      return (conditions?.call() ?? const []).any(_jointCondition.hasMatch);
    } catch (_) {
      return false;
    }
  }

  /// Where one thought ends and the next begins.
  static final RegExp _boundary = RegExp(
    r'[.!?;:\n]+|\s[-–—]\s|,?\s+(?:but|maar|although|though|however|alleen|'
    r'plus|daarnaast|bovendien|verder|also|ook nog|on top of that|'
    r'and then|and now|and also|and still|en dan|en nu|en toen|en ook|'
    r'then|toen|nu ook|while|terwijl|whereas)\s+|'
    r',\s*|\s+(?:and|en|&|n)\s+(?=(?:my|mn|m n|mijn|i|ik|k|the|de|het|'
    r'it|its|it s|dat|that|me|now|nu|still|nog|ook|also|a|een|this|dit|'
    r'some|wat|van|everything|alles|today|vandaag|tonight|last|gisteren|'
    r'yesterday|vannacht)\b)',
    caseSensitive: false,
  );

  /// The message in clauses, as (start, end) in [text].
  static List<(int, int)> clauses(String text) {
    final spans = <(int, int)>[];
    var start = 0;
    for (final m in _boundary.allMatches(text)) {
      if (m.start > start) spans.add((start, m.start));
      start = m.end;
    }
    if (start < text.length) spans.add((start, text.length));
    return [
      for (final s in spans)
        if (text.substring(s.$1, s.$2).trim().isNotEmpty) s,
    ];
  }

  /// Words that say a body part hurts or is injured.
  static final RegExp _bodySymptom = RegExp(
    r'\b(puffy|\w*pain\w*|\w*pijn\w*|\w*ache[sd]?|aching|achy|sore|hurts?|hurting|'
    r'stiff\w*|tight|tightness|throb\w*|tender|swollen|swelling|swells|'
    r'bruised?|sprain\w*|twist\w*|strain\w*|pulled|tweak\w*|niggle\w*|'
    r'twinge\w*|killing|murder\w*|playing up|acting up|giving me (grief|gyp|'
    r'jip)|protest\w*|locked|clicks?|clicking|crunch\w*|burning|stabbing|'
    r'shooting|spasm\w*|injur\w*|broke|broken|fractur\w*|rolled|fell|'
    r'landed|banged|knocked|bumped|splints|knots?|like (a )?rocks?|seized|'
    r'zeer|zeert|zere|stijf|stijve|stram|beurs|gekneusd|verstuikt|verrekt|'
    r'verzwikt|gezwollen|dik|opgezet|ontstoken|ontsteking|blessure|'
    r'geblesseerd|zeurt|zeurend|zeuren|steekt|stekend|knakt|knapt|klem|'
    r'last van|klachten|naar de klote|op slot|(zit|zitten|zat|zaten) (\w+ ){0,2}vast|vastzitten|'
    r'strak|strakke|gevallen|gestoten|omgeslagen|omgeklapt|overbelast\w*|speelt op|'
    r'spelen op|opspelen|gevoelig|geschraapt|geschaafd|schaafwond|bloed|bloedt|'
    r'bleeding|bled|scraped|grazed|gashed|cut (it|my|open)|snee|gesneden|trekt|flared up|flare up|flaring|'
    r'arthritis|artrose|reuma\w*|jicht|gout|tennis elbow|golfers? elbow|'
    r'frozen shoulder|runners? knee|jumpers? knee|plantar fasciitis|'
    r'sciatica|ischias|hernia|tendinitis|tendonitis|peesontsteking|'
    r'muisarm|rsi|carpal tunnel)\b',
  );

  /// A wound or scrape is an injury.
  static final RegExp _injuryWords = RegExp(
    r'\b(geschraapt|geschaafd|schaafwond\w*|bloed|bloedt|bloedde|bleeding|bled|'
    r'scraped|grazed|gashed|cut (it|my|open)|snee|gesneden|opengehaald)\b',
  );

  /// What happened to a body part: an incident or damage makes it an
  /// injury, even without a word for the pain ("broke my wrist", "hand
  /// verbrand aan de oven", "subluxed my shoulder").
  static final RegExp _incident = RegExp(
    r'\b(pulled|tweaked|twisted|rolled|went over( on)?|turned my ankle|'
    r'sprain\w*|strain(ed)?|banged|bumped|knocked|'
    r'stubbed|jammed|trapped|slipped|tripped|fell|fallen|crashed|'
    r'rear[- ]ended|whiplash|dislocat\w*|sublux\w*|popped out|out of (its |the )?socket|'
    r'broke|broken|fractur\w*|torn|tore|ruptur\w*|sliced|cut (it|my|open)|'
    r'burn(ed|t) (my|it)|scald\w*|blister\w*|something went|went in my|'
    r'felt a (ping|pop|snap)|shin splints|tennis elbow|golfers? elbow|'
    r'runners? knee|jumpers? knee|it band|plantar fasciitis|stress fracture|'
    r'uit de kom|ontwricht\w*|gebroken|breuk|gescheurd|scheur|klap gevoeld|'
    r'verbrand|blaar|blaren|vast in de deur|tussen de deur|gekneusd|gestoten|'
    r'verdraaid|verzwik\w*|verstuik\w*|verrekt|uitgegleden|gestruikeld|gevallen|'
    r'vallen|val (van|op|met)|aanrijding|ongeluk|scheenbeenvlies\w*|'
    r'scheenbeenirritatie|tennisarm|golfarm|hielspoor|zweepslag)\b',
  );

  /// A chronic condition flaring: its aches are pain, not an injury, unless
  /// something happened ("RA is flaring, wrists swollen" is pain).
  static final RegExp _chronicFlare = RegExp(
    r'\b(flar\w*|flare|my usual|the usual|as usual|as always|zoals altijd|'
    r'zoals gewoonlijk|mijn gebruikelijke|speelt op|spelen op|opspelen|'
    r'opspeelt|ra|reuma\w*|artritis|arthritis|artrose|osteoarthritis|fibro\w*|'
    r'eds|hypermob\w*|lupus|ms|pots|endo|endometrios\w*|crohn\w*|ibs|'
    r'me ?cfs|me ?cvs|long covid|chronic\w*|chronisch\w*)\b',
  );

  /// Whether [text] describes something that happened to the body (a
  /// fall, a twist, a cut): then a body complaint is an injury.
  static bool describesIncident(String text) =>
      _incident.hasMatch(TextUtils.normalize(text.replaceAll("'", ' ')));

  /// Something happened just now (rolled, fell, pulled), not an overuse
  /// injury that builds up ("shin splints", "tennis elbow"): the first
  /// days are for rest.
  static bool describesSuddenInjury(String text) => _incident.hasMatch(
    TextUtils.normalize(text.replaceAll("'", ' ')).replaceAll(_overuse, ' '),
  );

  static final RegExp _overuse = RegExp(
    r'\b(shin splints|tennis elbow|golfers? elbow|runners? knee|jumpers? knee|'
    r'it band|plantar fasciitis|stress fracture|scheenbeenvlies\w*|'
    r'scheenbeenirritatie|tennisarm|golfarm|hielspoor)\b',
  );

  /// Whether [text] says a long-term condition is flaring ("my usual",
  /// "RA is flaring"): then an ache is part of it, not an injury.
  static bool describesFlare(String text) =>
      _chronicFlare.hasMatch(TextUtils.normalize(text.replaceAll("'", ' ')));

  /// "Hamstring went", "felt a ping", "knee gave way" (not "back's gone
  /// again", which is how a bad back is described).
  static final RegExp _gaveWay = RegExp(
    r'\b(went|ping|pinged|popped|gave way|gave out|gaf mee|knapte|schoot)\b',
  );

  /// "Hand went numb", "arm went dead", "werd doof": a feeling, not an
  /// injury or a part that gave way.
  static final RegExp _wentNumb = RegExp(
    r'\b(went|gone|go|goes|going|ging|gaat|werd|wordt)( all| a bit| really| kind of| a little| helemaal| een beetje)? '
    r'(numb\w*|tingl\w*|dead|weak|floppy|doof|slap|krachteloos|wit|white|'
    r'blue|blauw|cold|koud|pale|bleek)\b',
  );

  /// Swollen ankles, feet or legs without pain: "Ankle swelling".
  static const Map<String, String> _swells = {
    'ankle': 'Ankle swelling',
    'foot': 'Foot swelling',
    'leg': 'Leg swelling',
  };

  static final RegExp _rated = RegExp(
    r'\b(10|[1-9]) ?(/|out of|op de|van de) ?10\b',
  );

  static final RegExp _swelling = RegExp(
    r'\b(swollen|swelling|swells|puffy|gezwollen|zwelling|opgezet|dik)\b',
    caseSensitive: false,
  );

  /// "Hamstring went", "felt a ping": an injury when a body part is named.
  static final RegExp _partGave = RegExp(
    r'\b(went|gone|ging|schoot|shot|ping|pinged|popped|gave way|gave out|'
    r'gaf mee|knapte|schoot het)\b',
  );

  /// Words that name a side effect on their own, and a medicine with a
  /// cause ("since they upped the amitriptyline", "van de codeïne").
  static final RegExp _sideEffectSymptom = RegExp(
    r'\b(dry mouth|mouth is (bone |so |really )?dry|droge mond|kurkdroge mond|'
    r'metaalsmaak|metallic taste|vieze smaak|bad taste in my mouth)\b',
  );
  static final RegExp _fromMedicine = RegExp(
    r'\b(since|sinds|ever since|from the|van de|van die|door de|because of|'
    r'on|op|after starting|na het starten met|upped|verhoogd)\b[^.]{0,40}?'
    r'\b(codein\w*|codeïne|amitriptyline|prednison\w*|steroid\w*|antibiotic\w*|'
    r'antibiotica\w*|statin\w*|metformin\w*|antidepress\w*|ssris?|sertraline|'
    r'citalopram|fluoxetine|propranolol|metoprolol|amlodipine|ramipril|'
    r'lisinopril|omeprazol\w*|pantoprazol\w*|tramadol|morphine|morfine|'
    r'oxycodon\w*|iron tablets|ijzertabletten|the pill|de pil|meds|medicatie|'
    r'medication|nieuwe pillen|new pills|new tablets)\b',
  );

  /// Pain that spreads from one place to another is one complaint.
  static final RegExp _spreads = RegExp(
    r'\b(shoot\w*|radiat\w*|spread\w*|travel\w*|goes|going|runs|running|'
    r'down (my|the|into)|into my|all the way|straal\w*|uitstral\w*|trekt|'
    r'trekken|schiet\w*|loopt door|tot in|tot aan|naar (mijn|mn|m n|de) '
    r'\w+ (toe|uit))\b',
  );

  /// "My back is fine now": the part is mentioned but doesn't hurt.
  static final RegExp _partFine = RegExp(
    r'\b(fine|ok|okay|good|great|all right|alright|healed|sorted|prima|'
    r'goed|in orde|hersteld|geen last|geen probleem|nothing|niks|niets)\b',
  );

  /// "When I lift my arm": a part named for when it hurts, not where.
  static final RegExp _when = RegExp(
    r'\b(when|whenever|while|if|als|wanneer|bij het|tijdens)\b',
  );

  /// A part that only says where when a more precise one is named.
  static const Map<String, Set<String>> _generic = {
    'leg': {
      'shin',
      'calf',
      'knee',
      'thigh',
      'achilles',
      'hamstring',
      'ankle',
      'foot',
      'heel',
      'hip',
    },
    'arm': {'wrist', 'elbow', 'hand', 'finger', 'shoulder'},
    // The hamstring is the back of the thigh.
    'thigh': {'hamstring'},
  };

  static final RegExp _nausea = RegExp(
    r'\b(nause\w*|sick|misselijk\w*|vomit\w*|overgeven|cramps?|krampen)\b',
  );
  static final RegExp _heartItself = RegExp(
    r'\b(heart|hart\w*|palpitation\w*|racing|pounding|fluttery|flutter\w*|'
    r'bonst|bonkt|blood pressure|bloeddruk|pulse)\b',
  );
  static final RegExp _panic = RegExp(
    r'\b(panic\w*|paniek\w*|anxiety attack|angstaanval)\b',
  );
  static final RegExp _reflux = RegExp(
    r'\b(heartburn|reflux|acid|indigestion|maagzuur|zuurbranden|brandend maagzuur)\b',
  );
  static final RegExp _tensionHeadache = RegExp(
    r'\b(tension headache|tension type headache|spanningshoofdpijn|'
    r'spanningshoofdpijnen)\b',
    caseSensitive: false,
  );
  static final RegExp _palpitations = RegExp(
    r'\b(racing|races|raced|going|pounding|thumping|hammering|fluttery|'
    r'flutter\w*|palpitat\w*|heart ?rate|like mad|'
    r'skipping|bonst|bonkt|tekeer|hartklop\w*|overslaan|slaat over|'
    r'going mad|going crazy|banging)\b',
  );

  /// A sentence, for spotting questions.
  static final RegExp _questionSentence = RegExp(r'[^.!?\n]+[.!?]?');
  static final RegExp _asks = RegExp(
    r"^(can|could|should|would|will|is|are|do|does|did|am|what|how|why|when|"
    r"which|kan|kun|kunnen|moet|mag|zou|is|zijn|wat|hoe|waarom|wanneer|"
    r"welke|heeft|hebben|any idea|wonder|vraag)\b",
    caseSensitive: false,
  );
  static final RegExp _eyes = RegExp(r'\b(eyes?|ogen|oog)\b');
  static final RegExp _hayFever = RegExp(
    r'\b(hay ?fever|hooikoorts|allerg\w*)\b',
  );

  /// A side effect is a complaint; taking a medicine is not.
  static final RegExp _sideEffect = RegExp(
    r'\b(side effects?|bijwerking\w*|reaction to|reactie op)\b|'
    r'\b(meds?|medication|medicine|pills?|tablets?|statins?|pil|pillen|'
    r'medicijn\w*|tabletten)\b[^.]{0,20}\b(giving|gives|gave|caus\w*|geeft|'
    r'gaf|bezorgt|makes? me|made me|maken me|maakt me|maakten me)\b',
  );

  /// Categories the keyword rules can name besides the situations; pain,
  /// injuries, headaches and sleep come from the situations, which are more
  /// precise ("sore throat" is a cold, not pain).
  static const Set<HealthDomain> _fromKeywords = {
    HealthDomain.skin,
    HealthDomain.heart,
    HealthDomain.respiratory,
    HealthDomain.digestive,
    HealthDomain.mental,
  };

  /// The complaints in [text], in the order they are first mentioned.
  /// [understood] reads a clause no keyword matched (the on-device
  /// understanding model) and returns a situation id or null.
  ///
  /// [context] is what the user wrote earlier in the same entry: symptoms
  /// that belong to a complaint named there stay with it ("pain behind my
  /// eye" after a migraine). With [skipQuestions] (a later message in an
  /// entry), a question names nothing to log ("kan het door mn rug komen
  /// dat ik zo slecht slaap?").
  Future<List<Complaint>> find(
    String text, {
    Future<String?> Function(String clause)? understood,
    String context = '',
    bool skipQuestions = false,
  }) async {
    var masked = TextUtils.withoutNonComplaints(text);
    if (skipQuestions) {
      // Blank the questions out, keeping positions.
      masked = masked.replaceAllMapped(
        _questionSentence,
        (m) => m[0]!.contains('?') || _asks.hasMatch(m[0]!.trimLeft())
            ? ' ' * m[0]!.length
            : m[0]!,
      );
    }
    final found = <Complaint>[];
    // Body parts mentioned without a symptom ("rug en schouder,") wait for
    // the next clause that says they hurt.
    var waiting = <String>[];
    Complaint? lastBody;
    var previousEnd = 0;
    var sentence = 0;
    // The sentence each complaint was first found in, and the sentences
    // with a side effect or a panic attack.
    final sentenceOf = <Complaint, int>{};
    final sideEffectIn = <int>{};
    // "A bit of a headache, and the tablets make me dizzy": only what comes
    // after the side effect is named belongs to it.
    final sideEffectFrom = <int, int>{};
    final clauseOf = <Complaint, int>{};
    var clauseIndex = 0;
    // Whether the clause before was about pain or an injury ("pijn in mn
    // heup, en mn onderrug als ik sta": the back too).
    var afterBody = false;
    // The sentence the last pain or injury was in.
    var lastBodyAt = 0;
    // Parts the clause before said were fine.
    var fine = const <String>[];

    void addBody(HealthDomain domain, String? part, String clause) {
      final i = found.indexWhere(
        (c) => c.isBody && (c.part == part || (c.part == null && part != null)),
      );
      final tag = _bodyTag(domain, part, clause);
      final complaint = Complaint(domain, tag, part: part, text: clause);
      if (i < 0) {
        found.add(complaint);
        sentenceOf[complaint] = sentence;
        clauseOf[complaint] = clauseIndex;
        lastBody = complaint;
        lastBodyAt = sentence;
        return;
      }
      final old = found[i];
      // The same problem: an injury stays an injury, and a part named
      // later fills one that was missing ("pain is bad, it's my back").
      final injury =
          old.domain == HealthDomain.injury || domain == HealthDomain.injury;
      final merged = Complaint(
        injury ? HealthDomain.injury : HealthDomain.pain,
        old.part == null || (injury && old.domain != HealthDomain.injury)
            ? _bodyTag(
                injury ? HealthDomain.injury : HealthDomain.pain,
                old.part ?? part,
                old.part == null ? clause : old.text,
              )
            : old.tag,
        part: old.part ?? part,
        text: old.text,
      );
      sentenceOf[merged] = sentenceOf.remove(old) ?? sentence;
      clauseOf[merged] = clauseOf.remove(old) ?? clauseIndex;
      found[i] = merged;
      lastBody = merged;
      lastBodyAt = sentence;
    }

    void add(Complaint c) {
      // One per kind of complaint: worrying and low mood are two, stress
      // and anxiety one.
      final key = ComplaintCounts.keyOf(c.topic);
      if (found.any(
        (f) => !f.isBody && ComplaintCounts.keyOf(f.topic) == key,
      )) {
        return;
      }
      found.add(c);
      sentenceOf[c] = sentence;
      clauseOf[c] = clauseIndex;
    }

    final sentenceEnd = RegExp(r'[.!?\n]');
    final jointCondition = _hasJointCondition;
    // The sentence an incident was in, and the sentences that name a body
    // part ("Uitgegleden in de badkamer. Elleboog is blauw en dik.").
    int? incidentSentence;
    final partsIn = <int>{};
    for (final (start, end) in clauses(masked)) {
      // A new sentence: parts waiting in the last one are dropped.
      if (sentenceEnd.hasMatch(masked.substring(previousEnd, start))) {
        waiting = [];
        afterBody = false;
        sentence++;
      }
      previousEnd = end;
      clauseIndex++;
      final clause = masked.substring(start, end);
      final original = text.substring(start, end);
      final normalized = TextUtils.normalize(clause.replaceAll("'", ' '));
      if (normalized.isEmpty) continue;
      final situations = _guide.detect(clause);
      final others = [
        for (final s in situations)
          if (!const {'pain', 'injury', 'exercise'}.contains(s.id)) s,
      ];
      final keywordDomains = {
        for (final d in _classifier.domainsIn(clause))
          if (_fromKeywords.contains(d)) d,
      };
      // The medicine itself is blanked out as "not a complaint", so the
      // side effect is read from the words as written.
      final sideEffect =
          _sideEffect.hasMatch(TextUtils.normalize(original)) ||
          _sideEffectSymptom.hasMatch(normalized);
      final sentenceText = _sentenceAround(masked, start);
      if (_fromMedicine.hasMatch(TextUtils.normalize(sentenceText)) &&
          !_sideEffect.hasMatch(normalized)) {
        // "Sinds de antibioticakuur heb ik een metaalsmaak": the medicine
        // caused it.
        sideEffectIn.add(sentence);
        sideEffectFrom.putIfAbsent(sentence, () => 0);
      }
      // Symptom words that belong to another complaint ("sore throat",
      // "hoofdpijn", "krampen") don't count as pain.
      final hurts = _bodySymptom.hasMatch(
        _guide.withoutOtherSituations(clause),
      );
      final namesPart = LocalClassifier.bodyPartsIn(clause).isNotEmpty;
      final incidentHere =
          _incident.hasMatch(normalized) ||
          namesPart && _gaveWay.hasMatch(normalized.replaceAll(_wentNumb, ' '));
      // An incident that names its own part ("kuit verrekt") doesn't make
      // the other parts of the sentence injuries ("knie doet ook pijn").
      if (incidentHere && !namesPart) incidentSentence = sentence;
      if (namesPart) partsIn.add(sentence);
      // An incident earlier in this sentence, or in the sentence before
      // when that one named no body part.
      final incidentNear =
          !incidentHere &&
          incidentSentence != null &&
          (incidentSentence == sentence ||
              incidentSentence == sentence - 1 &&
                  !partsIn.contains(incidentSentence));
      // With arthritis, a joint that is stiff or swollen is the arthritis
      // ("hands are bad today, fingers swollen at the knuckles").
      final flare =
          _chronicFlare.hasMatch(
            TextUtils.normalize(_sentenceAround(masked, start)),
          ) ||
          jointCondition &&
              LocalClassifier.bodyPartsIn(clause).any(_joints.contains);
      // "A burning feeling" is not a burn; a swollen or puffy knee is not
      // an injury without something that happened to it.
      final injurySituation = _guide
          .detect(clause.replaceAll(_swelling, ' '))
          .any((s) => s.id == 'injury');
      final injury =
          incidentHere ||
          !flare &&
              (incidentNear ||
                  injurySituation ||
                  _classifier
                          .domainsIn(_guide.withoutOtherSituations(clause))
                          .contains(HealthDomain.injury) &&
                      !RegExp(r'\b(burning|brandend)\b').hasMatch(normalized) ||
                  _injuryWords.hasMatch(normalized));
      final pain =
          hurts ||
          LocalClassifier.bodyPartsIn(clause).isNotEmpty &&
              RegExp(
                r'\b(10|[1-9]) ?(/|out of|op de|van de) ?10\b',
              ).hasMatch(normalized) ||
          situations.any((s) => s.id == 'pain') ||
          LocalClassifier.bodyPartsIn(clause).isNotEmpty &&
              _partGave.hasMatch(normalized.replaceAll(_wentNumb, ' '));
      final skin = keywordDomains.contains(HealthDomain.skin);
      if (skin) {
        // "Hives on my arms and stomach": where the rash is.
        keywordDomains
          ..remove(HealthDomain.digestive)
          ..remove(HealthDomain.heart);
        others.removeWhere(
          (s) => s.id == 'stomach' && !_nausea.hasMatch(normalized),
        );
      }
      if (keywordDomains.contains(HealthDomain.heart) &&
          (keywordDomains.contains(HealthDomain.respiratory) ||
              others.any((s) => s.id == 'cold')) &&
          !_heartItself.hasMatch(normalized)) {
        // "Chesty cough", "chest tight and wheezy": the airways.
        keywordDomains.remove(HealthDomain.heart);
      }
      if (sideEffect) {
        sideEffectIn.add(sentence);
        sideEffectFrom.putIfAbsent(sentence, () => clauseIndex);
      }
      var parts = LocalClassifier.bodyPartsInOrder(clause);
      // "Shin splints on the left leg", "aches deep in the joint": the leg,
      // a joint or a muscle only says where when a part is already named.
      final recent = lastBody != null && sentence - lastBodyAt <= 1;
      final specific = {...parts, if (recent) ?lastBody?.part};
      parts = [
        for (final p in parts)
          if (!(_generic[p]?.any(specific.contains) ?? false) &&
              !(const {'joint', 'muscle'}.contains(p) && specific.length > 1))
            p,
      ];
      // "Clicks when I lift my arm": the shoulder, not the arm.
      if (lastBody != null || parts.length > 1) {
        final whenAt = _when.firstMatch(normalized)?.start;
        if (whenAt != null) {
          final before = LocalClassifier.bodyPartsInOrder(
            normalized.substring(0, whenAt),
          );
          if (before.isNotEmpty || lastBody != null) parts = before;
        }
      }
      var bodyHere = false;
      final wasFine = fine;
      fine = const [];

      // Chest pain that spreads to the arm or jaw is the chest complaint.
      final heartSpreads =
          (keywordDomains.contains(HealthDomain.heart) ||
              found.any((c) => c.domain == HealthDomain.heart)) &&
          _spreads.hasMatch(normalized);
      // Pain and injuries, one per body part. A rash on the elbows or a
      // side effect is not pain in that part.
      if (sideEffect || (skin && !injury) || heartSpreads) {
        // Handled below.
      } else if (parts.isNotEmpty && !hurts && _partFine.hasMatch(normalized)) {
        // "Knee is fine now." But "shin was fine at first, but now it's a
        // niggle": a symptom with no part right after is about it.
        fine = parts;
      } else if (recent &&
          !injury &&
          _spreads.hasMatch(normalized) &&
          LocalClassifier.bodyPartsInOrder(
            normalized.substring(0, _spreads.firstMatch(normalized)!.start),
          ).isEmpty) {
        // "Neck is stiff, and the pain goes down into my shoulder": where it
        // spreads to, the same complaint.
        bodyHere = true;
      } else if (parts.isNotEmpty &&
          parts.every(_swells.containsKey) &&
          !incidentHere &&
          !incidentNear &&
          !_injuryWords.hasMatch(normalized) &&
          !_classifier
              .domainsIn(clause.replaceAll(_swelling, ' '))
              .contains(HealthDomain.injury) &&
          !injurySituation &&
          _swelling.hasMatch(normalized) &&
          !_bodySymptom.hasMatch(normalized.replaceAll(_swelling, ' ')) &&
          !situations.any((s) => s.id == 'pain') &&
          !_rated.hasMatch(normalized)) {
        // "Enkels zijn dik", "ankles are puffy": swelling, not pain, when no
        // pain is said. A complaint of its own.
        add(
          Complaint(HealthDomain.heart, _swells[parts.first]!, text: original),
        );
        waiting = [];
      } else if (parts.isNotEmpty && (pain || injury)) {
        final named = [...waiting, ...parts];
        final where = named.length > 1 && _spreads.hasMatch(normalized)
            ? [named.first]
            : named;
        for (final p in where) {
          addBody(injury ? HealthDomain.injury : HealthDomain.pain, p, clause);
        }
        waiting = [];
        bodyHere = true;
      } else if (parts.isNotEmpty && afterBody && lastBody != null) {
        // "Pijn in mn heup, en mn onderrug": the same kind of complaint.
        for (final p in parts) {
          addBody(lastBody!.domain, p, clause);
        }
        bodyHere = true;
      } else if (parts.isNotEmpty) {
        waiting = [...waiting, ...parts];
      } else if ((pain || injury) &&
          (injury ||
              others.isEmpty &&
                  keywordDomains.isEmpty &&
                  // "Heb er de hele dag last van" after a headache.
                  (lastBody != null || found.isEmpty))) {
        // Pain with no part, unless another complaint explains it.
        final domain = injury ? HealthDomain.injury : HealthDomain.pain;
        if (waiting.isNotEmpty) {
          for (final p in waiting) {
            addBody(domain, p, clause);
          }
          waiting = [];
        } else if (wasFine.isNotEmpty && !recent) {
          for (final p in wasFine) {
            addBody(domain, p, clause);
          }
        } else {
          // "It's worse at night": the problem before it.
          addBody(domain, lastBody?.part, clause);
        }
        bodyHere = true;
      }
      afterBody = bodyHere;

      if (sideEffect) {
        // "Side effects are dizziness and a dry mouth": one complaint.
        add(Complaint(HealthDomain.medication, 'Side effects', text: original));
        continue;
      }
      // Everything else, one per category.
      for (final s in others) {
        final topic = JournalGuide.topicOf(s);
        add(
          Complaint(
            topic.domain,
            _specific(topic, clause),
            situation: s.id,
            text: original,
          ),
        );
      }
      for (final d in keywordDomains) {
        final palpitations =
            d == HealthDomain.heart && _palpitations.hasMatch(normalized);
        add(
          Complaint(
            d,
            palpitations ? 'Palpitations' : _classifier.tagFor(d, clause),
            text: original,
          ),
        );
      }
    }
    final sentences = masked.split(sentenceEnd);
    var sideEffectFound = found.any((c) => c.domain == HealthDomain.medication);
    found.removeWhere((c) {
      final at = sentenceOf[c];
      if (at == null || c.isBody) return false;
      // "Side effects are dizziness and a dry mouth": the side effect.
      if (sideEffectIn.contains(at) &&
          c.domain != HealthDomain.medication &&
          (clauseOf[c] ?? 0) >= (sideEffectFrom[at] ?? 0)) {
        sideEffectFound = true;
        return true;
      }
      final words = at < sentences.length ? sentences[at] : '';
      // A racing heart and short breath in a panic attack are the panic,
      // also when it is named in another sentence of the entry.
      if ((c.domain == HealthDomain.heart ||
              c.domain == HealthDomain.respiratory) &&
          (_panic.hasMatch(masked) ||
              _panic.hasMatch(TextUtils.withoutNonComplaints(context)))) {
        return true;
      }
      // "A burning feeling in my chest" with heartburn is the heartburn.
      if (c.domain == HealthDomain.heart &&
          _reflux.hasMatch(words) &&
          !_heartItself.hasMatch(c.text.toLowerCase())) {
        return true;
      }
      // Itchy eyes with hay fever are the hay fever.
      if (c.domain == HealthDomain.skin &&
          _eyes.hasMatch(c.text.toLowerCase()) &&
          _hayFever.hasMatch(masked)) {
        return true;
      }
      return false;
    });
    // No keyword anywhere: the understanding model may still recognise
    // the message ("voel me als een leeggelopen ballon"). It reads the
    // whole message, never single clauses: measured on 290 labelled
    // messages, reading clauses added 86 wrong complaints for 1 right one,
    // since everyday clauses ("had a salad for lunch") are not what it
    // learned from.
    if (found.isEmpty &&
        understood != null &&
        !text.contains('?') &&
        // "Slept 5 hours straight", "voel me nie slecht": what is fine.
        masked == text.toLowerCase().replaceAll('’', "'") &&
        !_notBad.hasMatch(TextUtils.normalize(text))) {
      final s = JournalGuide.byId(await understood(text));
      if (s != null && s.id != 'exercise') {
        final topic = JournalGuide.topicOf(s);
        final part = LocalClassifier.bodyPartsInOrder(masked).firstOrNull;
        found.add(
          Complaint(
            topic.domain,
            Complaint.isBodyDomain(topic.domain)
                ? _bodyTag(topic.domain, part, masked)
                : topic.tag,
            part: Complaint.isBodyDomain(topic.domain) ? part : null,
            situation: s.id,
            text: text,
          ),
        );
      }
    }
    if (sideEffectFound &&
        !found.any((c) => c.domain == HealthDomain.medication)) {
      found.add(const Complaint(HealthDomain.medication, 'Side effects'));
    }
    // Pain behind the eye with a headache is the headache; a tight neck and
    // shoulders are part of a tension headache.
    final headache =
        found.any((c) => c.domain == HealthDomain.headache) ||
        _guide.detect(context).any((s) => s.id == 'headache');
    if (headache) {
      // And a pain with no body part of its own is the headache's.
      found.removeWhere((c) => c.isBody && (c.part == 'eye' || c.part == null));
    }
    // Only what is told after the tension headache describes it; "neck is
    // screaming after the drive, and a tension headache creeping up" is
    // the neck first.
    final tensionAt =
        _tensionHeadache.hasMatch(TextUtils.withoutNonComplaints(context))
        ? -1
        : _tensionHeadache.firstMatch(masked)?.start;
    if (tensionAt != null) {
      found.removeWhere(
        (c) =>
            c.isBody &&
            (c.part == 'neck' || c.part == 'shoulder') &&
            masked.indexOf(c.text) > tensionAt,
      );
    }
    // A pain with no body part is the same as one with a part.
    if (found.any((c) => c.isBody && c.part != null)) {
      found.removeWhere((c) => c.isBody && c.part == null);
    }
    return found;
  }

  /// "Nie slecht", "niks bijzonders", "all good": nothing to log.
  static final RegExp _notBad = RegExp(
    r'\b(nie|niet|not|never) (slecht|bad|too bad|so bad)\b|\bniks bijzonders\b|'
    r'\bnothing (special|much|new)\b|\ball good\b|\bgaat goed\b|\bprima\b|'
    r'\bfeel(ing)? (fine|good|great|better)\b|\bvoel me (goed|prima|beter)\b',
  );

  /// The sentence of [text] that [at] is in.
  static String _sentenceAround(String text, int at) {
    final ends = RegExp(r'[.!?\n]');
    var start = 0;
    for (final m in ends.allMatches(text)) {
      if (m.end <= at) start = m.end;
    }
    final end = text.indexOf(ends, at);
    return text.substring(start, end < 0 ? text.length : end);
  }

  /// "Shoulder pain", "Lower back pain", "Knee injury", or "Pain".
  String _bodyTag(HealthDomain domain, String? part, String clause) {
    final kind = domain == HealthDomain.injury ? 'injury' : 'pain';
    if (part == null) {
      final own = _classifier.tagFor(domain, clause);
      return LocalClassifier.bodyPartsIn(own).isEmpty
          ? (domain == HealthDomain.injury ? 'Injury' : 'Pain')
          : own;
    }
    if (part == 'back' &&
        RegExp(r'\b(lower back|onderrug|lage rug)\b').hasMatch(clause)) {
      return 'Lower back $kind';
    }
    return '${part[0].toUpperCase()}${part.substring(1)} $kind';
  }

  /// The app's most specific label for [topic] in [clause] ("Migraine"
  /// rather than "Headache").
  String _specific(Topic topic, String clause) {
    final own = _classifier.tagFor(topic.domain, clause);
    return own == 'General note' ||
            LocalClassifier.bodyPartsIn(own).isNotEmpty ||
            own == 'Pain' ||
            own == 'Mood'
        ? topic.tag
        : own;
  }
}
