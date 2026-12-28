import 'package:advice_log/services/text_utils.dart';

/// What kind of thing an entry mentions.
enum ThingCategory {
  food,
  place,
  activity,
  weather,
  stress,
  social,
  screen,
  sleep,
  body,
  other;

  static ThingCategory? fromId(String id) =>
      values.where((c) => c.name == id).firstOrNull;
}

/// Something an entry mentions that may matter for a pattern: a food, a
/// place, a busy week, the weather. [key] is short and lowercase: an
/// English key for the ones the app knows ("coffee", "late_night"), or
/// the model's own words for the rest ("pad thai").
class Thing {
  const Thing(this.key, this.category);

  final String key;
  final ThingCategory category;

  /// "coffee|food".
  String encode() => '$key|${category.name}';

  static Thing? decode(String s) {
    final i = s.lastIndexOf('|');
    if (i <= 0) return null;
    final c = ThingCategory.fromId(s.substring(i + 1));
    return c == null ? null : Thing(s.substring(0, i), c);
  }

  @override
  bool operator ==(Object other) => other is Thing && other.key == key;

  @override
  int get hashCode => key.hashCode;

  @override
  String toString() => key;
}

/// The things the app knows by itself, in English and Dutch, as people
/// write them. Used without a model, and to merge what a model writes
/// ("espresso", "koffie") into one key ("coffee").
class BuiltInThings {
  const BuiltInThings._();

  static const _f = ThingCategory.food;
  static const _p = ThingCategory.place;
  static const _a = ThingCategory.activity;
  static const _w = ThingCategory.weather;
  static const _s = ThingCategory.stress;
  static const _so = ThingCategory.social;
  static const _sc = ThingCategory.screen;
  static const _sl = ThingCategory.sleep;
  static const _b = ThingCategory.body;

  /// Key, category and the words. Matched on normalised text (lowercase,
  /// no punctuation).
  static final List<(String, ThingCategory, RegExp)> all = [
    // Food and drink.
    (
      'coffee',
      _f,
      _r(
        r'coffees?|caffeine|espresso\w*|cappuccino\w*|latte|flat white|koffie|cafeine|cafeïne',
      ),
    ),
    ('tea', _f, _r(r'tea|black tea|green tea|thee|groene thee')),
    (
      'energy_drink',
      _f,
      _r(r'energy drinks?|red ?bull|monster energy|energiedrank\w*'),
    ),
    // Only drinks named as such: a party, a night out or "koffie
    // gedronken" is not alcohol.
    (
      'alcohol',
      _f,
      _r(
        r'alcohol\w*|alcoholic|wine|wines|beers?|pints?|lager|cider|(?<!(energy|fizzy|soft|hot|sports|sugary|cold|warm) )drinks|cocktails?|gin|vodka|whisky|whiskey|rum|tequila|prosecco|champagne|cava|got drunk|was drunk|(a )?bit drunk|so drunk|tipsy|hungover|hangover|wijn|wijntjes?|bier|biertjes?|pils(je|jes)?|kater|aangeschoten|(te ?veel|flink|stevig) gedronken|borrel\w*',
      ),
    ),
    ('chocolate', _f, _r(r'chocolate|choc|chocola\w*')),
    (
      'sweets',
      _f,
      _r(
        r'sweets|sugar|sugary|candy|cake|biscuits?|cookies?|dessert|ice cream|snoep\w*|suiker\w*|taart|koek\w*|ijs|toetje',
      ),
    ),
    ('cheese', _f, _r(r'cheese|kaas')),
    // Plant "milk" is not dairy; cheese, ice cream and a latte are.
    (
      'dairy',
      _f,
      _r(
        r'dairy|(?<!(oat|soy|soya|almond|coconut|rice|plant) )milk|milkshakes?|yogh?urt|lactose|ice ?cream|lattes?|cheese|zuivel|melk|karnemelk|kwark|vla|roomijs|slagroom|kaas',
      ),
    ),
    (
      'bread_pasta',
      _f,
      _r(
        r'bread|pasta|gluten|wheat|sandwich\w*|toast|brood|boterhamm?\w*|tarwe|spaghetti',
      ),
    ),
    ('spicy_food', _f, _r(r'spicy|curry|chilli?|hot sauce|sambal|pittig\w*')),
    (
      'fast_food',
      _f,
      _r(
        r'takeaway|take away|fast food|pizza|burgers?|fries|chips|kebab|mcdonalds|afhaal\w*|patat|friet|frites|snackbar',
      ),
    ),
    (
      'fizzy_drink',
      _f,
      _r(r'fizzy|soda|cola|coke|lemonade|frisdrank|limonade|prik'),
    ),
    ('red_meat', _f, _r(r'steak|red meat|beef|rood vlees|biefstuk|gehakt')),
    (
      'late_meal',
      _f,
      _r(
        r'ate late|late dinner|late meal|late snack|eaten late|laat gegeten|laat avondeten|laat eten',
      ),
    ),
    // "Lunch vergeten", "pas om 4 uur iets gegeten", "didn't eat till 4".
    (
      'skipped_meal',
      _f,
      _r(
        r"skipped (my )?(breakfast|lunch|dinner|a meal|meals)|missed (my )?(breakfast|lunch|dinner|a meal)|forgot (to eat|my lunch|lunch|breakfast)|no time (to eat|for (lunch|breakfast|dinner|food))|(no|without) (breakfast|lunch)|didn'?t eat (till|until|before|all day|anything)|hadn'?t eaten|not eaten (all day|since)|nothing to eat (till|until|all day)|(only|first) ate (at|around) \d+|(ontbijt|lunch|avondeten|diner|maaltijd) (overgeslagen|vergeten|geskipt)|vergeten te (eten|lunchen|ontbijten)|niet (gegeten|ontbeten|geluncht)|geen (ontbijt|lunch)( gehad)?|geen tijd (gehad )?(voor|om te) (de )?(lunch|ontbijt|eten|lunchen|ontbijten)|pas (om|rond|na) (\d+|een|twee|drie|vier|vijf)( uur)? (iets )?gegeten|(nog )?(niks|niets) gegeten",
      ),
    ),
    (
      'little_water',
      _f,
      _r(
        r'not enough water|(very )?little water|barely (drank|any water)|hardly (drank|any water)|(only|just) (had )?(like )?(one|1|a|two|2) glass(es)? of water|no water all day|water intake (was |is )?(terrible|bad|poor|low|awful|rubbish|shocking)|(didn.?t|did not) drink (much|enough|anything)(?! (alcohol|booze|coffee|caffeine|beer|wine|tea|fizzy|soda))|not drinking (much|enough)(?! (alcohol|booze|coffee|caffeine|beer|wine|tea|fizzy|soda))|drank (almost )?nothing|(bijna )?niets gedronken|nauwelijks (water )?gedronken|dehydrated|forgot to drink|te weinig gedronken|weinig (water|gedronken)|(maar|pas|slechts) (één|een|1|twee|2) glas(je|zen)? water|uitgedroogd|bijna geen water',
      ),
    ),
    ('salty_food', _f, _r(r'salty|crisps|zout\w*')),
    // Said to tell the other side: plenty to drink, a good night. They
    // count against a link as much as for it.
    (
      'plenty_water',
      _f,
      _r(
        r"(?<!(not|never|niet|nauwelijks|hardly|n't|didnt|havent|hadnt) )((plenty|lots|loads|a lot) of water|(drank|drinking|drunk) (enough|plenty of|lots of) water|(two|three|2|3) (litres?|liters?) (of )?water|veel water( gedronken)?|genoeg water( gedronken)?|flink wat water|(twee|drie|2|3) liter water)",
      ),
    ),
    // Places.
    ('office', _p, _r(r'office|kantoor')),
    (
      'work_from_home',
      _p,
      _r(
        r'worked from home|working from home|wfh|thuisgewerkt|thuis gewerkt|thuiswerk\w*',
      ),
    ),
    (
      'travel',
      _p,
      _r(
        r'flight|flew|plane|airport|long drive|road trip|train journey|travell?ed|travell?ing|jet ?lag|vlucht|gevlogen|vliegveld|lange rit|op reis|gereisd|reizen',
      ),
    ),
    (
      'shopping',
      _p,
      _r(r'shopping|supermarket|mall|winkelen|boodschappen gedaan|supermarkt'),
    ),
    (
      'school',
      _p,
      _r(
        r'school|college|university|uni|lectures?|college|hogeschool|universiteit',
      ),
    ),
    (
      'restaurant',
      _p,
      _r(r'restaurant|ate out|eating out|dinner out|uit eten'),
    ),
    // Activities.
    (
      'running',
      _a,
      _r(r'run(?! down)|ran|running|jog\w*|hardlop\w*|hardgelopen|gerend'),
    ),
    (
      'walking',
      _a,
      _r(
        r'walk|walked|walking|hike|hiked|hiking|wandel\w*|gewandeld|lopen|gelopen',
      ),
    ),
    (
      'cycling',
      _a,
      _r(r'cycl\w*|bike ride|biked|on my bike|fiets\w*|gefietst'),
    ),
    (
      'swimming',
      _a,
      _r(
        r'swim|swam|swimming|(swimming |the )pool|\d+ lengths|lengths at|aqua ?fit\w*|zwem\w*|gezwommen|baantjes',
      ),
    ),
    (
      'gym',
      _a,
      _r(
        r'gym|weights|lifting weights|strength training|crossfit|sportschool|krachttraining|fitness',
      ),
    ),
    ('yoga', _a, _r(r'yoga|pilates|stretch\w*|rek\w* oefeningen')),
    (
      'team_sport',
      _a,
      _r(
        r'football|soccer|hockey|tennis|padel|basketball|netball|rugby|match|voetbal|tennissen|wedstrijd',
      ),
    ),
    (
      'housework',
      _a,
      _r(
        r'cleaning|cleaned|hoover\w*|vacuum\w*|housework|ironing|laundry|schoonma\w*|stofgezogen|stofzuig\w*|huishouden|strijken|was gedaan',
      ),
    ),
    (
      'gardening',
      _a,
      _r(
        r'garden\w*|mow(ed|ing)? the (lawn|grass)|mowed|mowing|weed(ed|ing)|pulled weeds|hedge|digging|dug the|tuinieren|in de tuin gewerkt|tuin|gras gemaaid|grasmaaien|onkruid|heg geknipt|gespit',
      ),
    ),
    (
      'lifting',
      _a,
      _r(
        r'lifting|lifted|carrying|carried|moving house|heavy boxes|tillen|getild|sjouwen|gesjouwd|verhuizen|verhuisd',
      ),
    ),
    ('standing', _a, _r(r'standing|stood|on my feet|staan|gestaan|lang staan')),
    (
      'sitting_long',
      _a,
      _r(
        r'sat all day|sitting all day|desk all day|sat for hours|long meeting|hele dag gezeten|lang gezeten|hele dag achter mijn bureau',
      ),
    ),
    (
      'driving',
      _a,
      _r(
        r'drove|driving|drive to|long drive|in the car|car journey|hours? (in|behind) the wheel|autorijden|auto gereden|in de auto|lange rit|autorit\w*|uur gereden|achter het stuur',
      ),
    ),
    ('dancing', _a, _r(r'danc\w*|gedanst|dansen')),
    // Weather.
    (
      'heat',
      _w,
      _r(
        r'hot|heat|heatwave|warm weather|so warm|boiling|humid|hitte|warm weer|benauwd weer|tropisch|zo warm|bloedheet|broeierig',
      ),
    ),
    (
      'cold_weather',
      _w,
      _r(
        r'freezing|cold weather|so cold|frost|snow|ijskoud|koud weer|vrieskou|sneeuw|vorst',
      ),
    ),
    (
      'rain',
      _w,
      _r(
        r'rain|rainy|raining|storm\w*|wet weather|regen\w*|geregend|onweer|noodweer',
      ),
    ),
    (
      'weather_change',
      _w,
      _r(
        r'weather change|change in (the )?weather|pressure change|air pressure|weersomslag|luchtdruk|ander weer',
      ),
    ),
    ('pollen', _w, _r(r'pollen|pollen count|stuifmeel')),
    // Stress and work.
    (
      'stress',
      _s,
      _r(
        r'stress\w*|under pressure|work pressure|anxious|worried|worry|tense|overwhelmed|gestrest|spanning|zenuw\w*|piekeren|gepiekerd|onrustig|druk in mijn hoofd',
      ),
    ),
    (
      'deadline',
      _s,
      _r(
        r'deadlines?|due date|presentation|exams?|tentamens?|toets\w*|presentatie',
      ),
    ),
    (
      'long_workday',
      _s,
      _r(
        r'long day at work|overtime|worked late|working late|long shift|double shift|12 hour shift|overgewerkt|lang gewerkt|laat gewerkt|lange dienst|dubbele dienst',
      ),
    ),
    (
      'night_shift',
      _s,
      _r(r'night shift|nights at work|nightshift|nachtdienst\w*|nachtwerk'),
    ),
    (
      'argument',
      _s,
      _r(
        r'argument|argued|row with|fight with|fell out|conflict|ruzie\w*|onenigheid|conflict',
      ),
    ),
    (
      'meetings',
      _s,
      _r(r'meetings?|calls all day|back to back calls|vergader\w*'),
    ),
    (
      'money_worries',
      _s,
      _r(r'money worries|bills|debt|financial|geldzorgen|rekeningen|schulden'),
    ),
    // Social.
    (
      'friends',
      _so,
      _r(r'friends?|mates|vrienden|vriendinnen|vriendin|vriend'),
    ),
    (
      'family',
      _so,
      _r(
        r'family|parents|mum|mom|dad|grandma|grandad|in laws|familie|ouders|mama|moeder|papa|vader|oma|opa|schoonouders',
      ),
    ),
    (
      'children',
      _so,
      _r(
        r'kids|children|the baby|toddler|school run|kinderen|de kids|de baby|peuter',
      ),
    ),
    (
      'visitors',
      _so,
      _r(r'visitors|guests|people over|had people round|visite|bezoek|logees?'),
    ),
    (
      'social_event',
      _so,
      _r(
        r'party|wedding|birthday|concert|festival|night out|went out|feest\w*|bruiloft|verjaardag|concert|uitgaan|uitgeweest',
      ),
    ),
    // Screens.
    (
      'screens',
      _sc,
      _r(
        r'screens?|screen time|laptop|computer|pc|phone all day|on my phone|scrolling|beeldscherm\w*|scherm\w*|telefoon|mobiel',
      ),
    ),
    (
      'gaming',
      _sc,
      _r(r'gaming|gamed|video games?|playstation|xbox|nintendo|gamen|gegamed'),
    ),
    (
      'tv',
      _sc,
      _r(
        r'tv|television|netflix|binge\w*|series|films?|movies?|televisie|serie',
      ),
    ),
    // Sleep (a short night is counted on its own).
    (
      'late_night',
      _sl,
      _r(
        r'late night|went to bed late|stayed up|up late|bed at (1|2|3|4)|midnight|phone away at (1|2|3|half)|laat naar bed|laat opgebleven|laat geworden|na middernacht|telefoon pas om (half )?(1|2|3|een|twee|drie)\b|tot (1|2|3) uur (op|aan) (mijn |de )?telefoon|uren op insta\w*|in bed gescrold|gescrold in bed',
      ),
    ),
    (
      'early_start',
      _sl,
      _r(
        r'early start|up early|woke early|alarm at (4|5|6)|vroeg op|vroeg wakker|vroege dienst',
      ),
    ),
    ('nap', _sl, _r(r'nap|napped|snooze|dutje|middagslaapje|geslapen overdag')),
    (
      'good_night',
      _sl,
      _r(
        r"(?<!(not|never|niet|nooit|nauwelijks|n't|didnt|havent|hadnt|wasnt) )(?<!(not|niet|n't) (zo|so|very|erg|heel|really|echt) )(slept (really |very |so )?well|(a )?good night'?s sleep|slept like a (log|baby)|well rested|goed geslapen|lekker geslapen|heerlijk geslapen|prima geslapen|uitgeslapen|uitgerust wakker)",
      ),
    ),
    // Body.
    ('sauna', _b, _r(r'sauna|steam room|stoombad')),
    ('hot_bath', _b, _r(r'hot bath|bath|warm bad|in bad')),
    ('massage', _b, _r(r'massage|masseur|massages?')),
    ('cold_shower', _b, _r(r'cold shower|ice bath|koude douche|ijsbad')),
    (
      'perfume',
      _b,
      _r(r'perfume|strong smell|smoke|smoky|parfum|sterke geur|rook'),
    ),
    (
      'bright_light',
      _b,
      _r(
        r'bright light|glare|sunlight|flashing lights|fel licht|zonlicht|tl licht',
      ),
    ),
    ('loud_noise', _b, _r(r'loud|noisy|noise|lawaai\w*|harde muziek|herrie')),
  ];

  static RegExp _r(String words) => RegExp('\\b($words)\\b');

  /// "Skipped coffee", "cut out wine", "geen koffie meer": a thing named to
  /// say it didn't happen.
  static final RegExp _without = RegExp(
    r"\b(skipped|skip|cut out|cutting out|avoided|avoiding|stopped|quit|"
    r"gave up|no more|didn'?t (have|drink|eat|go|do)|did not (have|drink|eat|go|do)|"
    r"haven'?t (had|been)|laten staan|overgeslagen|gestopt met|vermeden|"
    r"zonder|niet (gedronken|gegeten|gegaan|gedaan))\s+"
    r"([^.;!?\n]*?)(?=\bbut\b|\bmaar\b|\bthough\b|\bwel\b|[.;!?\n,]|$)",
  );

  /// A meal skipped or water not drunk is itself the thing: these are
  /// read before the "no" and "skipped" parts are blanked out.
  static const _saidAsNo = {'skipped_meal', 'little_water'};

  /// The things [text] mentions, without the ones it says didn't happen
  /// ("no coffee today", "geen alcohol", "skipped the gym").
  static List<Thing> inText(String text) {
    final lower = text.toLowerCase().replaceAll('’', "'");
    final raw = TextUtils.normalize(lower);
    final kept = TextUtils.normalize(
      TextUtils.withoutNegatedLists(
        lower,
      ).replaceAllMapped(_without, (m) => ' ' * m[0]!.length),
    );
    return [
      for (final (key, category, words) in all)
        if ((_saidAsNo.contains(key) ? raw : kept).contains(words))
          Thing(key, category),
    ];
  }

  /// The app's own key for what a model called [name] ("koffie",
  /// "espresso" → "coffee"), or null for something it doesn't know.
  static String? keyOf(String name) {
    final n = TextUtils.normalize(name);
    if (n.isEmpty) return null;
    if (all.any((e) => e.$1 == n.replaceAll(' ', '_'))) {
      return n.replaceAll(' ', '_');
    }
    for (final (key, _, words) in all) {
      if (words.hasMatch(n)) return key;
    }
    return null;
  }

  /// Things only ever tapped on the Write sheet or answered to a question
  /// ([QuickThings]), never read in words: "lots of coffee", "not much
  /// screen time". A short night tapped counts as a short night
  /// ([shortNight]), not as a thing of its own.
  static const Map<String, ThingCategory> tappedOnly = {
    shortNight: _sl,
    'much_coffee': _f,
    'much_alcohol': _f,
    'little_screen': _sc,
    'exercise': _a,
  };

  /// A short night, tapped: counted with the short nights written about.
  static const String shortNight = 'short_night';

  static ThingCategory? categoryOf(String key) =>
      all.where((e) => e.$1 == key).firstOrNull?.$2 ?? tappedOnly[key];
}
