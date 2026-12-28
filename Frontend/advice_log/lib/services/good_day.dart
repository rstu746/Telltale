import 'package:advice_log/services/text_utils.dart';

/// Good things in an entry: a good day, a calm or happy mood, a win at
/// training, a good night. The journal is not only for complaints.
class GoodDay {
  const GoodDay._();

  /// Label (English; localised by TagLabels) and how it is said.
  static final List<(String, RegExp)> _kinds = [
    (
      'Personal best',
      RegExp(
        // A PB that was run, not one that was "gone for".
        r'\b(new personal best|new pb|got a pb|set a pb|ran a pb|pb today|'
        r'pb this morning|new record|nieuw persoonlijk record|nieuw record|'
        r'persoonlijk record gelopen)\b',
      ),
    ),
    (
      'Slept well',
      RegExp(
        r'\b(slept ((pretty|quite|fairly|really|very|so|reasonably|really '
        r'quite) )?(well|great|good|fine|ok|okay|alright|soundly|decently)|'
        r'slept like a log|slept through|great sleep|good sleep|'
        r'(had a|a) (good|great|decent|solid) night|'
        r'(good|great|decent|solid) night s sleep|'
        r'(best|prima|redelijk|wel) (goed )?geslapen|'
        r'good night s sleep|lekker geslapen|goed geslapen|heerlijk geslapen|'
        r'doorgeslapen|zalig geslapen|aan een stuk geslapen|'
        r'aan 1 stuk geslapen|slept \d+ hours straight|'
        r'\d+ (hours|uur) (straight|aan een stuk))\b',
      ),
    ),
    (
      'Felt calm',
      RegExp(
        r'\b(felt (calm|relaxed|at peace)|feeling (calm|relaxed)|calm all day|'
        r'so calm|relaxed day|voel(de)? me (rustig|ontspannen)|ontspannen dag|'
        r'rustig in mijn hoofd)\b',
      ),
    ),
    (
      'Good mood',
      RegExp(
        r'\b(good mood|great mood|happy|cheerful|proud|grateful|thankful|'
        r'positive|content|goed humeur|blij|vrolijk|trots|dankbaar|'
        r'opgewekt)\b',
      ),
    ),
    (
      'Good day',
      RegExp(
        r'\b(good day|great day|lovely day|brilliant day|best day|amazing day|'
        r'(felt|feeling|feel|been feeling) '
        r'((pretty|really|very|so|quite|super|rather|fairly|actually|'
        r'genuinely|properly) )?'
        r'(great|good|amazing|strong|fresh|energi[sz]ed|lush|'
        r'fantastic|brilliant|on top of the world)|lush day|smashed it|'
        r'nailed it|'
        r'crushed it|energi[sz]ed|productive|goede dag|top ?dag|mooie dag|'
        r'(great|good|mint|brilliant|lovely|strong|best) '
        r'(run|session|ride|swim|workout|training)|'
        r'(lekker|goed|top) (gelopen|getraind|gefietst)|'
        r'fijne dag|heerlijke dag|super dag|'
        r'voel(de)? me ((best|echt|heel|erg|wel|prima|zo) )?'
        r'(goed|top|fit|sterk|lekker|super)|energiek|productief)\b',
      ),
    ),
  ];

  static final RegExp _negation = RegExp(
    r"\b(\w*n t|not|never|hardly|no|niet|geen|nooit|nauwelijks|allesbehalve)"
    r"( \w+){0,2} ?$",
  );

  /// Training done well: "great session", "smashed it", "lekker gelopen".
  static final RegExp _training = RegExp(
    r'\b((great|good|mint|brilliant|lovely|strong|best) '
    r'(run|session|ride|swim|workout|training)|smashed it|nailed it|'
    r'crushed it|(lekker|goed|top) (gelopen|getraind|gefietst))\b',
  );

  /// Whether [text] says they felt good, slept well or had a good day, not
  /// only that a training went well ("felt lush", "voel me top", "goed
  /// geslapen"; not "great session at the gym").
  static bool feltGood(String text) {
    final t = TextUtils.normalize(
      text.replaceAll("'", ' '),
    ).replaceAll(_training, ' ');
    final label = labelFor(t);
    return label != null && label != 'Personal best';
  }

  /// Bad sleep said in so many words: "woke at 3", "up three times",
  /// "slecht geslapen". With it, a good night elsewhere in the text does
  /// not cancel the poor sleep.
  static final RegExp _badSleep = RegExp(
    r'\b(slept (badly|poorly|terribly|awful\w*|rubbish)|bad (night|sleep)|'
    r'poor sleep|insomnia|can t sleep|couldn t sleep|could not sleep|'
    r'(no|little|hardly any) sleep|woke (up )?(at|several|three|four|3|4|'
    r'many|again)|up (two|three|four|2|3|4|several) times|awake (at|for|'
    r'half|most|all)|restless night|slecht geslapen|slecht slapen|'
    r'slapeloos|niet (goed |kunnen )?geslapen|wakker (om|gelegen|geworden)|'
    r'onrustige nacht)\b',
  );

  /// Whether [text] says they slept well ("slept pretty well", "goed
  /// geslapen"), not "didn't sleep well", and says nothing about a bad
  /// night as well.
  static bool sleptWell(String text) {
    final t = TextUtils.normalize(text.replaceAll("'", ' '));
    if (_badSleep.hasMatch(t)) return false;
    final re = _kinds.firstWhere((k) => k.$1 == 'Slept well').$2;
    for (final m in re.allMatches(t)) {
      if (!_negation.hasMatch(t.substring(0, m.start))) return true;
    }
    return false;
  }

  /// The good thing [text] says, or null ("not happy" is not one).
  static String? labelFor(String text) {
    final t = TextUtils.normalize(text.replaceAll("'", ' '));
    final said = [
      for (final (label, re) in _kinds)
        if (re
            .allMatches(t)
            .any((m) => !_negation.hasMatch(t.substring(0, m.start))))
          label,
    ];
    // "Feeling pretty good, slept pretty well": the day as a whole.
    if (said.contains('Slept well') && said.contains('Good day')) {
      return 'Good day';
    }
    return said.firstOrNull;
  }
}
