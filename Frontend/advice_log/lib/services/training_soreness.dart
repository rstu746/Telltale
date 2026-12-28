import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_finder.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/text_utils.dart';

/// Muscles that are sore or stiff a day or two after training ("legs are
/// sore from the gym yesterday", "spierpijn van het sporten"). Usually
/// that is what training does, not a complaint, but only the user can
/// tell: it is noted as muscle soreness, with no advice, and a card asks
/// whether it is the usual soreness or feels like pain or an injury.
class TrainingSoreness {
  const TrainingSoreness._();

  /// Sore, aching or stiff, in words people use for muscles after
  /// training (not "pain": "back pain after the gym" stays pain).
  static final RegExp _sore = RegExp(
    r'\b(sore|soreness|achy|aching|stiff|stiffness|doms|tight|'
    r'muscle (ache|aches|pain)|muscles (ache|hurt)|'
    r'spierpijn|stijf|stijve|beurs|pijnlijke spieren)\b',
  );

  /// The training it comes from: "from the gym", "after leg day",
  /// "van het sporten", "na de training".
  static final RegExp _fromTraining = RegExp(
    r'\b((from|after) (the |my |a |yesterday s |last night s )?'
    r'(gym|training|workout|work out|session|run|running|'
    // Lifting weights, not boxes or a child: a strain, not training.
    r'lifting(?! (a |the |my |heavy )?(boxes|box|furniture|sofa|couch|'
    r'bags?|shopping|crates?|stuff|things|kids?|children|baby|son|'
    r'daughter|child|toddler|patient|mattress))|'
    r'weights|squats|deadlifts|class|spin|spinning|crossfit|bootcamp|'
    r'football|match|game|hike|climb|ride|swim)|leg day|'
    r'(quad|leg|back|glute|upper body|lower body|arm|chest)[ -]?'
    r'(focused |heavy )?(workout|session|day)|'
    r'(van|na) (het |de |mijn |een )?'
    r'(sporten|sportschool|gym|training|trainen|fitness|hardlopen|'
    r'krachttraining|wedstrijd|les|spinning|bootcamp))\b',
  );

  /// What makes it more than soreness: something happened, sharp or
  /// shooting pain, swelling, numbness, or it stops them moving.
  static final RegExp _notJustSore = RegExp(
    r'\b(pain|painful|hurts?|hurting|agony|sharp|shooting|stabbing|'
    r'twinge|pulled|popped|torn|tore|twisted|swollen|swelling|bruised|'
    r'numb|numbness|tingling|pins and needles|dark (urine|pee)|'
    r'can t (walk|move|bend|stand|lift)|cannot (walk|move|bend|stand)|'
    r'pijn|scherp|stekend|schiet|verrekt|gescheurd|gezwollen|zwelling|'
    r'doof|tintel\w*|kan niet (lopen|bewegen|bukken|staan))\b',
  );

  /// Whether [text] puts soreness or stiffness down to training, with
  /// nothing that sounds like more than that. A joint too ("knee sore
  /// after the gym"): the card asks whether it is muscular soreness or
  /// more of a sharp pain.
  static bool describes(String text) {
    final t = TextUtils.normalize(text.replaceAll("'", ' '));
    // "spierpijn" names pijn on its own; "muscle pain" is soreness too.
    final rest = t
        .replaceAll(RegExp(r'\bmuscle (ache|aches|pain)\b'), ' ')
        .replaceAll(RegExp(r'\bmuscles (ache|hurt)\b'), ' ');
    return _sore.hasMatch(t) &&
        _fromTraining.hasMatch(t) &&
        !_notJustSore.hasMatch(rest) &&
        !ComplaintFinder.describesIncident(text);
  }

  /// The topic it is noted as ("Muscle soreness", "Spierpijn").
  static bool isTopic(Topic t) =>
      t.domain == HealthDomain.fitness &&
      const {'muscle soreness', 'spierpijn'}.contains(t.tag.toLowerCase());
}

/// What the soreness question decided for an entry: the complaints set
/// aside while it was noted as soreness, and whether the user said it is
/// pain or an injury after all.
class SorenessCheck {
  const SorenessCheck._();

  static const String _setAsideKey = 'sorenessSetAside';
  static const String _painKey = 'sorenessIsPain';

  /// The complaints [chatId]'s soreness replaced ("Lower back pain", "Leg
  /// pain"), to bring back if the user says it is pain.
  static List<Topic> setAside(String chatId) => [
    for (final v
        in ((Database.getSetting<Map>(_setAsideKey) ?? const {})[chatId]
                as List?) ??
            const [])
      Topic(
        HealthDomain.fromId('$v'.split('|').first),
        '$v'.split('|').skip(1).join('|'),
      ),
  ];

  static Future<void> rememberSetAside(
    String chatId,
    List<Topic> topics,
  ) async {
    final all = {
      for (final e
          in (Database.getSetting<Map>(_setAsideKey) ?? const {}).entries)
        '${e.key}': [for (final v in e.value as List) '$v'],
    };
    final list = all[chatId] ??= [];
    for (final t in topics) {
      final v = '${t.domain.id}|${t.tag}';
      if (!list.contains(v)) list.add(v);
    }
    await Database.setSetting(_setAsideKey, all);
  }

  /// Whether the user said [chatId]'s soreness is pain or an injury.
  static bool isPain(String chatId) =>
      ((Database.getSetting<List>(_painKey) ?? const []).contains(chatId));

  static Future<void> markPain(String chatId) async {
    final list = [
      for (final v in Database.getSetting<List>(_painKey) ?? const []) '$v',
    ];
    if (!list.contains(chatId)) list.add(chatId);
    await Database.setSetting(_painKey, list);
  }
}
