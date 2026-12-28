import 'package:advice_log/models/chat.dart';
import 'package:advice_log/services/body_map/body_marks.dart';
import 'package:advice_log/services/body_map/map_questions.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/translator.dart';
import 'package:intl/intl.dart';

/// One question about what a complaint is like, from the vetted set: "Your
/// headache: where is it?" with the answers to tap. Never written by a
/// model: the on-device model may only choose among these.
class DetailQuestion {
  const DetailQuestion(this.id, this.options);

  /// "headache_where"; [context] for "what were you doing?".
  final String id;

  /// Answer ids, labelled `detail.o.<id>` on the chips and `detail.r.<id>`
  /// in the entry and the report.
  final List<String> options;

  static const String context = 'context';

  /// The question's text: `detail.q.<id>`, or for [context] the variant
  /// for a complaint going on ("ongoing") or back again ("back").
  String textKey({String? variant}) =>
      id == context ? 'detail.q.context_${variant ?? 'back'}' : 'detail.q.$id';
}

/// Where the complaint stands against the last entries, for which
/// questions make sense: how it started is known for one going on, and
/// "what were you doing?" is for one that keeps coming back.
enum DetailCourse { fresh, ongoing, back }

/// One answer, kept with the complaint and the entry.
class SymptomDetail {
  const SymptomDetail({
    required this.chatId,
    required this.at,
    required this.key,
    required this.question,
    required this.answer,
    this.text,
    this.marks = const [],
  });

  final String chatId;

  /// When the entry was written.
  final DateTime at;

  /// [ComplaintCounts.keyOf] of the complaint.
  final String key;

  /// [DetailQuestion.id].
  final String question;

  /// An option id, [other] (then [text] holds the user's words) or
  /// [unsure].
  final String answer;

  /// The user's own words for "Something else…".
  final String? text;

  /// Where exactly, when it was answered on the head or body map.
  final List<BodyMark> marks;

  static const String other = 'other';
  static const String unsure = 'unsure';

  /// Not "not sure": something the user told.
  bool get isKnown => answer != unsure;
}

/// The vetted questions about what a complaint is like and what the user
/// was doing when it came on, the answers to them, and how those answers
/// read in the entry and the doctor's report. Alarm complaints (chest,
/// breathing, a racing heart, numbness, blood) get none: the alarm flow
/// handles them.
class SymptomDetails {
  const SymptomDetails._();

  static const String answersKey = 'symptomDetails';
  static const String _skipsKey = 'symptomDetailSkips';
  static const String _picksKey = 'symptomDetailPicks';

  /// Settings this keeps: wiped with the health data, and (but for the
  /// model's choices, which are made again) in a backup.
  static const List<String> settingKeys = [answersKey, _skipsKey, _picksKey];
  static const List<String> backupKeys = [answersKey, _skipsKey];

  /// At most this many detail questions in one entry.
  static const int maxPerEntry = 2;

  /// A question skipped this often is not asked again for that complaint.
  static const int maxSkips = 2;

  /// What the user told about a complaint stays known this long: "where is
  /// your headache?" is not asked again every day.
  static const Duration known = Duration(days: 30);

  // The vetted set ----------------------------------------------------------

  static const DetailQuestion headacheWhere = DetailQuestion('headache_where', [
    'front',
    'temples',
    'back_head',
    'one_side',
    'all_over',
    'behind_eyes',
    'top_head',
    'head_neck',
  ]);

  /// "Where does it hurt?" for a pain or an injury that names no body
  /// part, on the body map: the place sets the complaint's body part.
  static final DetailQuestion painWhere = DetailQuestion(
    MapQuestions.painWhere,
    [for (final p in MapQuestions.parts) MapQuestions.partAnswer(p)],
  );
  static const DetailQuestion headacheFeel = DetailQuestion('headache_feel', [
    'throbbing',
    'pressing',
    'sharp',
    'dull',
  ]);
  static const DetailQuestion headacheWith = DetailQuestion('headache_with', [
    'light',
    'sound',
    'nausea',
    'neither',
  ]);
  static const DetailQuestion bellyWhere = DetailQuestion('belly_where', [
    'upper_belly',
    'lower_belly',
    'navel',
    'belly_all_over',
  ]);
  static const DetailQuestion bellyFeel = DetailQuestion('belly_feel', [
    'cramping',
    'burning',
    'belly_sharp',
    'belly_dull',
  ]);
  static const DetailQuestion bellyMeals = DetailQuestion('belly_meals', [
    'before_eating',
    'after_eating',
    'no_meal_link',
  ]);
  static const DetailQuestion backWhere = DetailQuestion('back_where', [
    'lower_back',
    'middle_back',
    'upper_back',
    'up_to_neck',
  ]);

  /// Where in the neck, on the map: swollen glands at the side, a stiff
  /// neck at the back.
  static const DetailQuestion neckWhere = DetailQuestion('neck_where', [
    'neck_front',
    'left',
    'right',
    'both_sides',
    'neck_back',
  ]);
  static const DetailQuestion jointSide = DetailQuestion('joint_side', [
    'left',
    'right',
    'both_sides',
  ]);
  static const DetailQuestion jointWhen = DetailQuestion('joint_when', [
    'during_activity',
    'after_activity',
    'at_rest',
  ]);
  static const DetailQuestion jointSwelling = DetailQuestion('joint_swelling', [
    'swollen',
    'not_swollen',
  ]);
  static const DetailQuestion dizzyFeel = DetailQuestion('dizzy_feel', [
    'spinning',
    'light_headed',
    'unsteady',
  ]);
  static const DetailQuestion dizzyWhen = DetailQuestion('dizzy_when', [
    'standing_up',
    'turning_head',
    'any_time',
  ]);
  static const DetailQuestion fatigueWhen = DetailQuestion('fatigue_when', [
    'all_day',
    'worse_morning',
    'worse_afternoon',
    'worse_evening',
  ]);
  static const DetailQuestion coughKind = DetailQuestion('cough_kind', [
    'dry',
    'phlegm',
  ]);
  static const DetailQuestion rashItch = DetailQuestion('rash_itch', [
    'itchy',
    'bit_itchy',
    'not_itchy',
  ]);
  static const DetailQuestion rashWhere = DetailQuestion('rash_where', [
    'face',
    'arms_hands',
    'legs_feet',
    'body',
    'several_places',
  ]);
  static const DetailQuestion started = DetailQuestion('started', [
    'today',
    'few_days',
    'week_or_more',
    'month_or_more',
  ]);

  /// When in the day it came on: tapped on the receipt or the Write
  /// sheet, never asked by itself.
  static const DetailQuestion timeOfDay = DetailQuestion('time_of_day', [
    'tod_morning',
    'tod_afternoon',
    'tod_evening',
    'tod_night',
  ]);

  static const DetailQuestion lasts = DetailQuestion('lasts', [
    'minutes',
    'few_hours',
    'most_of_day',
    'comes_and_goes',
  ]);

  /// "What were you doing when this one started?": the chips to tap, then
  /// "Something else…" for the user's own words and "Not sure".
  static const DetailQuestion contextQuestion =
      DetailQuestion(DetailQuestion.context, [
        'screen',
        'exercising',
        'after_meal',
        'not_eaten',
        'stressed',
        'woke_up',
        'heat',
        'travelling',
        'alcohol',
      ]);

  static final List<DetailQuestion> all = [
    painWhere,
    headacheWhere,
    headacheFeel,
    headacheWith,
    bellyWhere,
    bellyFeel,
    bellyMeals,
    backWhere,
    neckWhere,
    jointSide,
    jointWhen,
    jointSwelling,
    dizzyFeel,
    dizzyWhen,
    fatigueWhen,
    coughKind,
    rashItch,
    rashWhere,
    timeOfDay,
    started,
    lasts,
    contextQuestion,
  ];

  static DetailQuestion? byId(String id) =>
      all.where((q) => q.id == id).firstOrNull;

  /// Complaints that never get these questions: the alarm flow, a crisis,
  /// feelings, medicines and their side effects, sleep, a period.
  static const Set<String> _never = {
    'heart',
    'palpitations',
    'numbness',
    'blood-stool',
    'crisis',
    'panic',
    'mood',
    'stress',
    'swelling',
    'medicine',
    'side-effects',
    'sleep',
    'general',
  };

  static final RegExp _breath = RegExp(
    r'breath|adem|wheez|piep|benauwd|chest|borst',
    caseSensitive: false,
  );
  static final RegExp _cough = RegExp(r'cough|hoest', caseSensitive: false);
  static final RegExp _glands = RegExp(
    r'\bglands?\b|\blymph|\bklier(en)?\b|lymfeklier',
    caseSensitive: false,
  );

  /// What the user wrote in entry [chatId], for [questionsFor].
  static String wordsOf(String chatId) => [
    for (final m in Database.getMessagesForChat(chatId))
      if (m.isByUser) m.content,
  ].join('\n');
  static final RegExp _bellyPain = RegExp(
    r'ache|pain|cramp|pijn|kramp',
    caseSensitive: false,
  );
  static final RegExp _rash = RegExp(
    r'rash|uitslag|hives|netel|eczema|eczeem|itch|jeuk|spots|bultjes|vlekjes',
    caseSensitive: false,
  );

  static const Set<String> _limbs = {
    'knee',
    'hip',
    'ankle',
    'wrist',
    'elbow',
    'shoulder',
    'joint',
    'finger',
    'foot',
    'hand',
    'heel',
    'toe',
    'achilles',
    'calf',
    'hamstring',
    'thigh',
    'shin',
    'arm',
    'leg',
  };
  static const Set<String> _swells = {
    'knee',
    'ankle',
    'wrist',
    'elbow',
    'finger',
    'joint',
    'foot',
    'hand',
    'toe',
  };

  /// Whether [t] may be asked about at all.
  static bool asksAbout(Topic t) {
    if (!ComplaintCounts.isComplaint(t)) return false;
    final key = ComplaintCounts.keyOf(t);
    if (_never.contains(key) || key == ComplaintCounts.periodCrampsKey) {
      return false;
    }
    if (key == 'respiratory' && _breath.hasMatch(t.tag)) return false;
    if (key.startsWith('body:') && _breath.hasMatch(t.tag)) return false;
    return const {
          'headache',
          'dizziness',
          'digestive',
          'fatigue',
          'respiratory',
          'skin',
        }.contains(key) ||
        key.startsWith('body:');
  }

  /// The questions about what [t] is like, most telling first, before the
  /// general ones. None for complaints the alarm flow handles.
  /// [words]: what the user wrote; swollen glands with a cold get the
  /// neck on the map.
  static List<DetailQuestion> questionsFor(
    Topic t, {
    DetailCourse course = DetailCourse.fresh,
    String words = '',
  }) {
    if (!asksAbout(t)) return const [];
    final key = ComplaintCounts.keyOf(t);
    final painLike = <DetailQuestion>[];
    final specific = switch (key) {
      'headache' => [headacheWhere, headacheFeel, headacheWith],
      'dizziness' => [dizzyFeel, dizzyWhen],
      'fatigue' => [fatigueWhen],
      'digestive' when _bellyPain.hasMatch(t.tag) => [
        bellyWhere,
        bellyFeel,
        bellyMeals,
      ],
      'respiratory' when _glands.hasMatch(words) => [
        neckWhere,
        if (_cough.hasMatch(t.tag)) coughKind,
      ],
      'respiratory' when _cough.hasMatch(t.tag) => [coughKind],
      'skin' when _rash.hasMatch(t.tag) => [rashItch, rashWhere],
      'body:back' => [backWhere],
      'body:neck' => [neckWhere],
      // "Pain", "Injury": where it is, on the body map.
      _ when MapQuestions.isUnplaced(t) => [painWhere],
      _ when key.startsWith('body:') => _limbQuestions(key),
      _ => <DetailQuestion>[],
    };
    if (key == 'headache' ||
        key == 'dizziness' ||
        key.startsWith('body:') ||
        (key == 'digestive' && _bellyPain.hasMatch(t.tag))) {
      painLike.add(lasts);
    }
    return [
      ...specific,
      // Going on or back again: when it started is in the journal.
      if (course == DetailCourse.fresh) started,
      ...painLike,
    ];
  }

  static List<DetailQuestion> _limbQuestions(String key) {
    final parts = key.substring('body:'.length).split('+');
    // "Knee and back": which side of which? Only the general questions.
    if (parts.length != 1 || !_limbs.contains(parts.single)) return const [];
    return [
      jointSide,
      jointWhen,
      if (_swells.contains(parts.single)) jointSwelling,
    ];
  }

  // Answers -----------------------------------------------------------------

  static Map<String, dynamic> _map(String key) => {
    for (final e in (Database.getSetting<Map>(key) ?? const {}).entries)
      '${e.key}': e.value,
  };

  /// Every answer kept, oldest first. Answers of deleted entries are left
  /// out.
  static List<SymptomDetail> allAnswers({bool onlyExisting = true}) {
    final out = <SymptomDetail>[];
    for (final c in _map(answersKey).entries) {
      if (onlyExisting && Database.getChatById(c.key) == null) continue;
      final byKey = c.value;
      if (byKey is! Map) continue;
      for (final k in byKey.entries) {
        final byQuestion = k.value;
        if (byQuestion is! Map) continue;
        for (final q in byQuestion.entries) {
          final v = q.value;
          if (v is! Map) continue;
          final at = DateTime.tryParse('${v['at']}');
          final answer = v['a'];
          if (at == null || answer is! String) continue;
          out.add(
            SymptomDetail(
              chatId: c.key,
              at: at,
              key: '${k.key}',
              question: '${q.key}',
              answer: answer,
              text: v['t'] is String ? v['t'] as String : null,
              marks: [
                for (final m in (v['m'] is List ? v['m'] as List : const []))
                  ?BodyMark.fromJson(m),
              ],
            ),
          );
        }
      }
    }
    out.sort((a, b) => a.at.compareTo(b.at));
    return out;
  }

  /// What the user told about complaint [key] ("headache", "body:knee"),
  /// between [from] and [to] when given: for the pattern reader and the
  /// report.
  static List<SymptomDetail> forComplaint(
    String key, {
    DateTime? from,
    DateTime? to,
  }) => [
    for (final d in allAnswers())
      if (d.key == key &&
          (from == null || !d.at.isBefore(from)) &&
          (to == null || !d.at.isAfter(to)))
        d,
  ];

  /// What the user told in the entries of [day].
  static List<SymptomDetail> forDay(DateTime day) => [
    for (final d in allAnswers())
      if (d.at.year == day.year &&
          d.at.month == day.month &&
          d.at.day == day.day)
        d,
  ];

  /// What the user told in entry [chatId].
  static List<SymptomDetail> forChat(String chatId) => [
    for (final d in allAnswers())
      if (d.chatId == chatId) d,
  ];

  /// Keeps the answer to [question] about complaint [key] in [chat].
  static Future<void> record(
    Chat chat,
    String key,
    String question,
    String answer, {
    String? text,
    List<BodyMark> marks = const [],
  }) async {
    final all = _map(answersKey);
    final byKey = {
      for (final e in ((all[chat.id] as Map?) ?? const {}).entries)
        '${e.key}': {
          for (final q in (e.value as Map).entries) '${q.key}': q.value,
        },
    };
    final trimmed = text?.trim();
    (byKey[key] ??= {})[question] = {
      'a': answer,
      'at': chat.createdAt.toIso8601String(),
      if (trimmed != null && trimmed.isNotEmpty)
        't': trimmed.length > 120 ? trimmed.substring(0, 120) : trimmed,
      if (marks.isNotEmpty) 'm': [for (final m in marks.take(12)) m.toJson()],
    };
    all[chat.id] = byKey;
    await Database.setSetting(answersKey, all);
  }

  /// Takes the answer to [question] about [key] off [chatId] (changed on
  /// the receipt): the entry, the patterns and the report no longer use it.
  static Future<void> remove(String chatId, String key, String question) async {
    final all = _map(answersKey);
    final byKey = {
      for (final e in ((all[chatId] as Map?) ?? const {}).entries)
        '${e.key}': {
          for (final q in (e.value as Map).entries) '${q.key}': q.value,
        },
    };
    if (byKey[key]?.remove(question) == null) return;
    if (byKey[key]!.isEmpty) byKey.remove(key);
    if (byKey.isEmpty) {
      all.remove(chatId);
    } else {
      all[chatId] = byKey;
    }
    await Database.setSetting(answersKey, all);
  }

  /// The answers kept for [chatId] as stored, for undo on the receipt.
  static Object? rawOf(String chatId) => _map(answersKey)[chatId];

  /// Puts back what [rawOf] gave for [chatId].
  static Future<void> restore(String chatId, Object? raw) async {
    final all = _map(answersKey);
    if (raw == null) {
      if (all.remove(chatId) == null) return;
    } else {
      all[chatId] = raw;
    }
    await Database.setSetting(answersKey, all);
  }

  /// The answers in [chatId] are about [at]: its entry has another date.
  static Future<void> moveTo(String chatId, DateTime at) async {
    final all = _map(answersKey);
    final byKey = all[chatId];
    if (byKey is! Map) return;
    all[chatId] = {
      for (final e in byKey.entries)
        '${e.key}': e.value is! Map
            ? e.value
            : {
                for (final q in (e.value as Map).entries)
                  '${q.key}': q.value is Map
                      ? {...(q.value as Map), 'at': at.toIso8601String()}
                      : q.value,
              },
    };
    await Database.setSetting(answersKey, all);
  }

  /// The answers in [chatId] about complaint [from] are about [to] now:
  /// the complaint was given its body part ("Pain" is "Knee pain").
  static Future<void> moveKey(String chatId, String from, String to) async {
    if (from == to) return;
    final all = _map(answersKey);
    final byKey = all[chatId];
    if (byKey is! Map || byKey[from] == null) return;
    final moved = {
      for (final e in byKey.entries)
        if (e.key != from) '${e.key}': e.value,
    };
    moved[to] = {...((byKey[to] as Map?) ?? const {}), ...(byKey[from] as Map)};
    all[chatId] = moved;
    await Database.setSetting(answersKey, all);
  }

  /// The places marked in [chatId] per complaint key, each once.
  static Map<String, List<BodyMark>> entryMarks(String chatId) {
    final out = <String, List<BodyMark>>{};
    for (final d in forChat(chatId)) {
      for (final m in d.marks) {
        final list = out[d.key] ??= [];
        if (!list.contains(m)) list.add(m);
      }
    }
    return out;
  }

  /// "Skip": counted, and after [maxSkips] the question is not asked
  /// again about [key].
  static Future<void> noteSkip(String key, String question) async {
    final all = _map(_skipsKey);
    final id = '$question|$key';
    all[id] = ((all[id] as num?)?.toInt() ?? 0) + 1;
    await Database.setSetting(_skipsKey, all);
  }

  static bool skippedTooOften(String key, String question) =>
      ((_map(_skipsKey)['$question|$key'] as num?)?.toInt() ?? 0) >= maxSkips;

  /// Whether [question] about [key] was answered (or "not sure") since
  /// [since], or in [chatId] itself.
  static bool answeredSince(
    String key,
    String question,
    DateTime since, {
    String? chatId,
  }) => allAnswers().any(
    (d) =>
        d.key == key &&
        d.question == question &&
        (d.chatId == chatId || !d.at.isBefore(since)),
  );

  // The model's choice ------------------------------------------------------

  /// The questions the model put first for [chatId], and the "what were
  /// you doing?" chips it chose per complaint; null when it didn't choose.
  static ({List<String> ask, Map<String, List<String>> chips})? pickOf(
    String chatId,
  ) {
    final p = _map(_picksKey)[chatId];
    if (p is! Map) return null;
    return (
      ask: [for (final a in (p['ask'] as List?) ?? const []) '$a'],
      chips: {
        for (final e in ((p['chips'] as Map?) ?? const {}).entries)
          '${e.key}': [for (final c in e.value as List) '$c'],
      },
    );
  }

  static Future<void> _savePick(
    String chatId,
    List<String> ask,
    Map<String, List<String>> chips,
  ) async {
    final all = _map(_picksKey);
    all[chatId] = {'ask': ask, 'chips': chips};
    await Database.setSetting(_picksKey, all);
  }

  /// The shape of the pick's answer. Only plain objects with fixed keys,
  /// arrays and enums: the on-device constrained decoder refuses an
  /// object with free keys ("additionalProperties" may only be false), so
  /// the chips are a list of {complaint, activities} pairs.
  static Map<String, dynamic> pickSchema({
    required List<String> ids,
    required Set<String> contextKeys,
    required List<String> chipIds,
  }) {
    Map<String, dynamic> oneOf(Iterable<String> values) => {
      'type': 'string',
      if (values.isNotEmpty) 'enum': values.toList(),
    };
    return {
      'type': 'object',
      'properties': {
        'ask': {'type': 'array', 'maxItems': maxPerEntry, 'items': oneOf(ids)},
        'chips': {
          'type': 'array',
          'maxItems': contextKeys.length,
          'items': {
            'type': 'object',
            'properties': {
              'complaint': oneOf(contextKeys),
              'activities': {
                'type': 'array',
                'maxItems': 6,
                'items': oneOf(chipIds),
              },
            },
            'required': ['complaint', 'activities'],
            'additionalProperties': false,
          },
        },
      },
      'required': ['ask', 'chips'],
      'additionalProperties': false,
    };
  }

  /// Lets the on-device [engine] choose, for the entry [words], which of
  /// the vetted [candidates] (question ids per complaint key) matter most,
  /// and which "what were you doing?" chips fit each complaint in
  /// [contextKeys]. Only ids from the vetted lists are kept; anything else
  /// is ignored and the fixed order stays. Returns whether a choice was
  /// kept.
  static Future<bool> pick(
    LlmEngine engine,
    Chat chat,
    String words, {
    required Map<String, List<String>> candidates,
    Set<String> contextKeys = const {},
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (engine.location != LlmLocation.device) return false;
    final ids = [
      for (final e in candidates.entries)
        for (final q in e.value) '${e.key}/$q',
    ];
    if (ids.isEmpty && contextKeys.isEmpty) return false;
    final chipIds = contextQuestion.options;
    try {
      final json = await engine
          .json(
            system:
                'You help a personal health journal choose which short '
                'questions to ask about an entry. You never write questions '
                'and never say what a symptom means. Choose only from the '
                'ids given. "ask": at most 2 question ids that would add '
                'the most to what the entry already says (skip what the '
                'entry already answers). "chips": one item for each '
                'complaint key listed, with the 3 to 6 activity ids most '
                'worth offering, most fitting first.',
            prompt:
                'Entry: """$words"""\n'
                'Question ids: ${ids.join(', ')}\n'
                'Complaint keys for chips: ${contextKeys.join(', ')}\n'
                'Activity ids: ${chipIds.join(', ')}',
            schema: pickSchema(
              ids: ids,
              contextKeys: contextKeys,
              chipIds: chipIds,
            ),
          )
          .timeout(timeout);
      final ask = <String>[];
      for (final a in (json['ask'] is List ? json['ask'] as List : const [])) {
        if (a is String && ids.contains(a) && !ask.contains(a)) ask.add(a);
        if (ask.length == maxPerEntry) break;
      }
      final chips = <String, List<String>>{};
      // [{"complaint": "headache", "activities": ["screen", …]}, …].
      final rawChips = <Object?, Object?>{
        if (json['chips'] case final List list)
          for (final c in list)
            if (c is Map) c['complaint']: c['activities'],
      };
      if (rawChips.isNotEmpty) {
        for (final k in contextKeys) {
          final list = rawChips[k];
          if (list is! List) continue;
          final kept = <String>[];
          for (final c in list) {
            if (c is String && chipIds.contains(c) && !kept.contains(c)) {
              kept.add(c);
            }
          }
          if (kept.length >= 3) chips[k] = kept.take(6).toList();
        }
      }
      if (ask.isEmpty && chips.isEmpty) return false;
      await _savePick(chat.id, ask, chips);
      return true;
    } catch (_) {
      // A model that fails or answers nonsense: the fixed order stays.
      return false;
    }
  }

  // Words -------------------------------------------------------------------

  /// "front of the head, throbbing" for the answers in [details] (one
  /// complaint), in the order of the questions; the user's own words in
  /// quotes. Empty when nothing was told.
  static String describe(List<SymptomDetail> details, Translate t) {
    final byQuestion = <String, SymptomDetail>{};
    for (final d in details) {
      if (d.isKnown) byQuestion[d.question] = d;
    }
    return {
      for (final q in all)
        if (byQuestion[q.id] case final d?) phrase(d, t),
    }.join(', ');
  }

  /// One answer in a few words: "front of the head", "“on the train”".
  static String phrase(SymptomDetail d, Translate t) {
    if (d.marks.isNotEmpty) return BodySpots.describeAll(d.marks, t);
    if (d.answer == SymptomDetail.other) return '“${d.text ?? ''}”';
    if (d.answer.startsWith('part_')) {
      return t('map.name.${d.answer.substring('part_'.length)}');
    }
    return t('detail.r.${d.answer}');
  }

  /// The lines under an entry: "Headache: front of the head, throbbing".
  /// [label] names a complaint key.
  static List<String> entryLines(
    String chatId,
    String Function(String key) label,
    Translate t,
  ) {
    final byKey = <String, List<SymptomDetail>>{};
    for (final d in forChat(chatId)) {
      (byKey[d.key] ??= []).add(d);
    }
    return [
      for (final e in byKey.entries)
        if (describe(e.value, t) case final text when text.isNotEmpty)
          '${label(e.key)}: $text',
    ];
  }

  /// What a complaint is usually like over a period, for the doctor's
  /// report: "usually front of the head, throbbing; light bothers. When it
  /// started: at a screen or working, without having eaten". No counts.
  /// Empty when nothing was told.
  static String reportText(
    List<SymptomDetail> details,
    Translate t, {
    String Function(DateTime)? date,
  }) {
    date ??= (d) => DateFormat('d MMM').format(d);
    final byQuestion = <String, List<SymptomDetail>>{};
    // Each place marked on the map, exactly as marked, with the days.
    final spots = <String, Set<String>>{};
    for (final d in [...details]..sort((a, b) => a.at.compareTo(b.at))) {
      if (!d.isKnown) continue;
      if (d.marks.isEmpty) {
        (byQuestion[d.question] ??= []).add(d);
        continue;
      }
      for (final m in d.marks) {
        // "left knee, inner side, just above the joint (vastus medialis;
        // 3 Dec, 5 Dec)": the place, the structure tapped, the days.
        final name = BodySpots.anatomyName(m, t);
        final place = BodySpots.describe(m, t);
        (spots[name == null || name.isEmpty ? place : '$place\u0000$name'] ??=
                {})
            .add(date(d.at));
      }
    }
    String summary(List<SymptomDetail> answers) {
      final counts = <String, int>{};
      final words = <String, String>{};
      for (final a in answers) {
        final w = phrase(a, t);
        counts[w] = (counts[w] ?? 0) + 1;
        words[w] = w;
      }
      final ranked = counts.keys.toList()
        ..sort((a, b) => counts[b]!.compareTo(counts[a]!));
      final top = ranked.take(answers.length > 1 ? 3 : 1).toList();
      if (answers.length > 1 && counts[top.first]! * 2 > answers.length) {
        return t('detail.report_usually', args: {'what': top.first});
      }
      return top.join(t('detail.report_or'));
    }

    final what = [
      if (spots.isNotEmpty)
        [
          for (final e in spots.entries)
            switch (e.key.split('\u0000')) {
              [final place, final name] =>
                '$place ($name; ${e.value.join(', ')})',
              _ => '${e.key} (${e.value.join(', ')})',
            },
        ].join('; '),
      for (final q in all)
        if (q.id != DetailQuestion.context)
          if (byQuestion[q.id] case final answers?) summary(answers),
    ];
    final context = byQuestion[DetailQuestion.context];
    final parts = [
      if (what.isNotEmpty) what.join('; '),
      if (context != null)
        t(
          'detail.report_context',
          args: {
            'what': {for (final a in context) phrase(a, t)}.take(4).join(', '),
          },
        ),
    ];
    return parts.join('. ');
  }

  /// The doctor's report lines per complaint key for the entries in
  /// [entryIds]: key -> [reportText]. Keys with nothing told are left out.
  static Map<String, String> reportTexts(
    List<SymptomDetail> details,
    Set<String> entryIds,
    Translate t, {
    String Function(DateTime)? date,
  }) {
    final byKey = <String, List<SymptomDetail>>{};
    for (final d in details) {
      if (entryIds.contains(d.chatId)) (byKey[d.key] ??= []).add(d);
    }
    return {
      for (final e in byKey.entries)
        if (reportText(e.value, t, date: date) case final text
            when text.isNotEmpty)
          e.key: text,
    };
  }
}
