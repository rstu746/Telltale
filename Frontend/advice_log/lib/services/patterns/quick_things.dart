import 'package:advice_log/services/patterns/day_table.dart';
import 'package:advice_log/services/patterns/things.dart';
import 'package:advice_log/services/text_utils.dart';

/// One answer to tap for a day: "little water", "a short night", "a
/// skipped meal". [things] are the [Thing] keys it stands for in the
/// patterns.
class QuickChoice {
  const QuickChoice(this.id, this.things);

  /// "water_little".
  final String id;
  final List<String> things;

  /// "Little water" (a chip, and the entry's chip in History).
  String get labelKey => 'quick.c.$id';
}

/// One kind of thing to tap on the Write sheet: one choice ("Skipped
/// meal") or two ("little water" / "plenty of water").
class QuickThing {
  const QuickThing(this.id, this.choices);

  /// "water".
  final String id;
  final List<QuickChoice> choices;

  bool get single => choices.length == 1;

  /// "Water".
  String get labelKey => 'quick.t.$id';
}

/// One answer to a [DayQuestion]: "A little", "Normal", "Plenty". [choice]
/// is what is kept for the day; null keeps nothing ("Normal").
typedef DayAnswer = ({String id, String? choice});

/// A question about one thing on the day of an entry, asked when a link
/// is one day short: "How much water did you drink today?".
class DayQuestion {
  const DayQuestion(this.id, this.about, this.answers, this.inWords);

  /// The kind of thing it is about, the same as the [QuickThing] id:
  /// "water".
  final String id;

  /// The feature ids of the patterns it asks about: "th:little_water".
  final Set<String> about;

  final List<DayAnswer> answers;

  /// The [Thing] keys that say the answer in an entry's own words ("drank
  /// very little water"): then it isn't asked.
  final Set<String> inWords;

  /// "How much water did you drink today?".
  String get textKey => 'quick.q.$id';

  /// "A little".
  String answerKey(String answer) => 'quick.a.${id}_$answer';

  String? choiceOf(String answer) =>
      answers.where((a) => a.id == answer).firstOrNull?.choice;
}

/// "Anything else today?": the things to tap on the Write sheet, and the
/// questions about them. What is tapped is kept with the entry
/// ([EntryThings]) and counts for the patterns the same as what was read
/// in the words.
abstract final class QuickThings {
  static const List<QuickThing> all = [
    QuickThing('water', [
      QuickChoice('water_little', ['little_water']),
      QuickChoice('water_plenty', ['plenty_water']),
    ]),
    QuickThing('sleep', [
      QuickChoice('sleep_short', [BuiltInThings.shortNight]),
      QuickChoice('sleep_good', ['good_night']),
    ]),
    QuickThing('coffee', [
      QuickChoice('coffee_some', ['coffee']),
      QuickChoice('coffee_lots', ['coffee', 'much_coffee']),
    ]),
    QuickThing('alcohol', [
      QuickChoice('alcohol_some', ['alcohol']),
      QuickChoice('alcohol_lots', ['alcohol', 'much_alcohol']),
    ]),
    QuickThing('meal', [
      QuickChoice('meal_skipped', ['skipped_meal']),
    ]),
    QuickThing('stress', [
      QuickChoice('stressful', ['stress']),
    ]),
    QuickThing('exercise', [
      QuickChoice('exercise', ['exercise']),
    ]),
    QuickThing('screen', [
      QuickChoice('screen_little', ['little_screen']),
      QuickChoice('screen_lots', ['screens']),
    ]),
  ];

  static QuickChoice? choice(String id) {
    for (final k in all) {
      for (final c in k.choices) {
        if (c.id == id) return c;
      }
    }
    return null;
  }

  /// The kind of thing a choice is about: "water_little" → "water".
  static String? kindOf(String choiceId) {
    for (final k in all) {
      if (k.choices.any((c) => c.id == choiceId)) return k.id;
    }
    return null;
  }

  /// The [Thing]s [choiceIds] stand for.
  static List<Thing> thingsOf(Iterable<String> choiceIds) => {
    for (final id in choiceIds)
      for (final key in choice(id)?.things ?? const <String>[])
        if (BuiltInThings.categoryOf(key) case final c?) Thing(key, c),
  }.toList();

  static const List<DayQuestion> questions = [
    DayQuestion(
      'water',
      {'th:little_water'},
      [
        (id: 'little', choice: 'water_little'),
        (id: 'normal', choice: null),
        (id: 'plenty', choice: 'water_plenty'),
      ],
      {'little_water', 'plenty_water'},
    ),
    DayQuestion(
      'sleep',
      {'sleep_short'},
      [
        (id: 'short', choice: 'sleep_short'),
        (id: 'ok', choice: null),
        (id: 'well', choice: 'sleep_good'),
      ],
      {'good_night'},
    ),
    DayQuestion(
      'meal',
      {'th:skipped_meal'},
      [(id: 'skipped', choice: 'meal_skipped'), (id: 'yes', choice: null)],
      {'skipped_meal'},
    ),
    DayQuestion(
      'coffee',
      {'th:coffee'},
      [
        (id: 'none', choice: null),
        (id: 'some', choice: 'coffee_some'),
        (id: 'lots', choice: 'coffee_lots'),
      ],
      {'coffee'},
    ),
    DayQuestion(
      'alcohol',
      {'th:alcohol'},
      [
        (id: 'no', choice: null),
        (id: 'some', choice: 'alcohol_some'),
        (id: 'lots', choice: 'alcohol_lots'),
      ],
      {'alcohol'},
    ),
    DayQuestion(
      'stress',
      {'th:stress'},
      [(id: 'yes', choice: 'stressful'), (id: 'no', choice: null)],
      {'stress'},
    ),
    DayQuestion(
      'screen',
      {'th:screens'},
      [
        (id: 'little', choice: 'screen_little'),
        (id: 'normal', choice: null),
        (id: 'lots', choice: 'screen_lots'),
      ],
      {'screens'},
    ),
  ];

  static DayQuestion? question(String id) =>
      questions.where((q) => q.id == id).firstOrNull;

  /// The question about a pattern feature ("th:little_water" → water).
  static DayQuestion? questionAbout(String featureId) =>
      questions.where((q) => q.about.contains(featureId)).firstOrNull;

  /// Whether [text] already says the answer to [q] ("barely drank any
  /// water", "slept badly").
  static bool saidIn(DayQuestion q, String text) {
    if (q.id == 'sleep' &&
        DayTable.shortSleepWords.hasMatch(TextUtils.normalize(text))) {
      return true;
    }
    return BuiltInThings.inText(text).any((t) => q.inWords.contains(t.key));
  }

  /// The things a choice stands for that count as the other side of a
  /// link: on days with plenty of water, a good night, little screen time.
  /// Pattern feature id → the feature id of its other side.
  static const Map<String, String> otherSide = {
    'th:little_water': 'th:plenty_water',
    'sleep_short': 'th:good_night',
    'th:screens': 'th:little_screen',
  };
}
