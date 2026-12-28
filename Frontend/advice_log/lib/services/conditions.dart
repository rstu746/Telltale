import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/local_classifier.dart';
import 'package:advice_log/services/tag_labels.dart';
import 'package:advice_log/services/text_utils.dart';

/// Long-term conditions the user lives with (POTS, migraine, IBS...), and
/// what they told the app about their complaints: that a back ache is pain
/// rather than an injury, or part of their POTS. The app remembers it for
/// the next entries, so they don't have to correct the same thing again.
class Conditions {
  const Conditions._();

  static const String _key = 'conditions';
  static const String _prefsKey = 'complaintPrefs';

  /// Offered when adding one; anything else can be typed.
  static const List<String> suggestions = [
    'POTS',
    'Migraine',
    'IBS',
    'Endometriosis',
    'Fibromyalgia',
    'ME/CFS',
    'EDS',
    'Arthritis',
    'Asthma',
    'Diabetes',
  ];

  static List<String> get all => [
    for (final c in Database.getSetting<List>(_key) ?? const []) '$c',
  ];

  static Future<void> add(String name) async {
    final n = name.trim();
    if (n.isEmpty || all.any((c) => c.toLowerCase() == n.toLowerCase())) {
      return;
    }
    await Database.setSetting(_key, [...all, n]);
  }

  static Future<void> remove(String name) async {
    await Database.setSetting(_key, [
      for (final c in all)
        if (c != name) c,
    ]);
    // Links to it are forgotten for new entries; old entries keep theirs.
    final prefs = _prefs;
    for (final p in prefs.values) {
      if (p['condition'] == name) p.remove('condition');
    }
    await Database.setSetting(_prefsKey, prefs);
  }

  // ------------------------------------------------------------ remembered

  static Map<String, Map<String, String>> get _prefs => {
    for (final e in ((Database.getSetting<Map>(_prefsKey)) ?? const {}).entries)
      '${e.key}': {
        for (final f in (e.value as Map).entries) '${f.key}': '${f.value}',
      },
  };

  static Future<void> _remember(String key, String field, String? value) async {
    final prefs = _prefs;
    final p = prefs[key] ?? {};
    if (value == null) {
      p.remove(field);
    } else {
      p[field] = value;
    }
    if (p.isEmpty) {
      prefs.remove(key);
    } else {
      prefs[key] = p;
    }
    await Database.setSetting(_prefsKey, prefs);
  }

  /// The user said this complaint is pain ([HealthDomain.pain]) or an
  /// injury; null forgets it.
  static Future<void> rememberKind(String key, HealthDomain? kind) =>
      _remember(key, 'kind', kind?.id);

  /// The user linked this complaint to [condition] (null: not linked).
  static Future<void> rememberLink(String key, String? condition) =>
      _remember(key, 'condition', condition);

  static String? linkFor(String key) {
    final c = _prefs[key]?['condition'];
    return c == null || c.isEmpty ? null : c;
  }

  /// Whether the user answered for this complaint: linked to a condition,
  /// or "not part of a condition" (both mean: don't ask again).
  static bool linkDecided(String key) =>
      _prefs[key]?.containsKey('condition') ?? false;

  /// The user said this complaint is not part of a condition.
  static Future<void> rememberNoLink(String key) =>
      _remember(key, 'condition', '');

  /// What the user said this complaint usually is: pain ("came on by
  /// itself"), or null when they haven't said.
  static String? kindFor(String key) => _prefs[key]?['kind'];

  // ------------------------------------------------------------- applying

  /// Words that describe an injury however the user usually names a part.
  static final RegExp _injury = RegExp(
    r'\b(sprain\w*|twist\w*|rolled|fell|fallen|tripped|crash\w*|bruis\w*|'
    r'swollen|swelling|cracked|broke|broken|fractur\w*|dislocat\w*|'
    r'went over on|verstuikt|verzwikt|gevallen|gestruikeld|gekneusd|'
    r'gezwollen|gebroken|omgeslagen|ontwricht)\b',
  );

  /// [topics] as the user taught the app: a part they call pain stays pain
  /// unless the message describes an injury ([text]), and the links to
  /// their conditions they made before.
  static ({List<Topic> topics, Map<String, String> links}) apply(
    List<Topic> topics,
    String text, {
    String languageCode = 'en',
  }) {
    final prefs = _prefs;
    final injuryWords = _injury.hasMatch(TextUtils.normalize(text));
    final out = <Topic>[];
    final links = <String, String>{};
    for (final t in topics) {
      var topic = t;
      final key = ComplaintCounts.keyOf(t);
      final p = prefs[key];
      if (p != null &&
          p['kind'] == HealthDomain.pain.id &&
          t.domain == HealthDomain.injury &&
          !injuryWords) {
        topic = switchKind(t, HealthDomain.pain, languageCode);
      }
      final condition = p?['condition'];
      if (condition != null &&
          condition.isNotEmpty &&
          all.contains(condition)) {
        links[ComplaintCounts.keyOf(topic)] = condition;
      }
      out.add(topic);
    }
    return (topics: out, links: links);
  }

  /// "Back injury" as "Back pain" (or the other way round), in
  /// [languageCode].
  static Topic switchKind(Topic t, HealthDomain kind, String languageCode) {
    final parts = LocalClassifier.bodyPartsInOrder(t.tag);
    final kindWord = kind == HealthDomain.injury ? 'injury' : 'pain';
    final english = parts.isEmpty
        ? (kind == HealthDomain.injury ? 'Injury' : 'Pain')
        : '${parts.first[0].toUpperCase()}${parts.first.substring(1)} '
              '$kindWord';
    return Topic(kind, TagLabels.localize(english, languageCode));
  }

  /// The condition [chat]'s complaint [t] is linked to, if any.
  static String? linkOf(Chat chat, Topic t) =>
      chat.conditionLinks[ComplaintCounts.keyOf(t)];
}
