import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/body_map/body_marks.dart';
import 'package:advice_log/services/body_map/map_questions.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_finder.dart';
import 'package:advice_log/services/conditions.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/local_classifier.dart';
import 'package:advice_log/services/patterns/quick_things.dart';
import 'package:advice_log/services/patterns/suspicions.dart';
import 'package:advice_log/services/patterns/thing_reader.dart';
import 'package:advice_log/services/symptom_details.dart';
import 'package:advice_log/services/tag_labels.dart';
import 'package:advice_log/services/training_soreness.dart';

/// What the app asks about a complaint instead of guessing.
enum ClarifyKind {
  /// "Is your dizziness part of your POTS?"
  condition,

  /// "Your back: did something happen to it, or did it come on by itself?"
  cause,

  /// "The soreness from your workout: is it the usual muscle soreness
  /// after training, or does it feel like pain or an injury?"
  soreness,

  /// An alarm that may be over: "You mentioned chest pain. Do you have it
  /// now?" (AlarmReview).
  alarmNow,

  /// Under "I can't answer that": "Add it to your list?" for a medical
  /// question (QuestionRouter). [ClarifyQuestion.what] is the number of
  /// the user's message that asked it.
  addToList,

  /// What a complaint is like ("Your headache: where is it?") or, for one
  /// going on or back again, what the user was doing when it started
  /// ([SymptomDetails]). [ClarifyQuestion.what] is the
  /// [DetailQuestion.id], [ClarifyQuestion.options] the chips.
  detail,

  /// One thing on the entry's day, when a link with its complaint is one
  /// day short ([Suspicions]): "How much water did you drink today?".
  /// [ClarifyQuestion.what] is the [DayQuestion.id], the options its
  /// answers. The answer is kept for the day like a tapped thing.
  dayThing,
}

class ClarifyQuestion {
  const ClarifyQuestion(
    this.kind,
    this.topic,
    this.conditions, {
    this.what,
    this.variant,
    this.options = const [],
  });

  final ClarifyKind kind;
  final Topic topic;

  /// The user's long-term conditions (for [ClarifyKind.condition]).
  final List<String> conditions;

  /// What the alarm was about, "chest" or "breath" (for
  /// [ClarifyKind.alarmNow]).
  final String? what;

  /// For "what were you doing?": "ongoing" or "back".
  final String? variant;

  /// The answers to tap for [ClarifyKind.detail].
  final List<String> options;

  String get key => ComplaintCounts.keyOf(topic);
  String get id => switch (kind) {
    ClarifyKind.addToList => '${kind.name}:$what',
    ClarifyKind.detail || ClarifyKind.dayThing => '${kind.name}:$key:$what',
    _ => '${kind.name}:$key',
  };
}

/// The answers the user can tap.
class ClarifyAnswer {
  const ClarifyAnswer._(
    this.id, {
    this.condition,
    this.option,
    this.text,
    this.marks = const [],
  });

  /// One of a detail question's chips; [SymptomDetail.other] with the
  /// user's own [text] for "Something else…". On the head or body map,
  /// with the [marks] that give it.
  const ClarifyAnswer.detail(
    String option, {
    String? text,
    List<BodyMark> marks = const [],
  }) : this._('detail', option: option, text: text, marks: marks);

  /// One of a [ClarifyKind.dayThing] question's answers ([DayAnswer.id]).
  const ClarifyAnswer.day(String option) : this._('day', option: option);

  /// "Skip": nothing is kept; skipped twice, the question isn't asked
  /// again.
  static const ClarifyAnswer skip = ClarifyAnswer._('skip');

  /// Part of [condition].
  const ClarifyAnswer.partOf(String condition)
    : this._('part', condition: condition);
  static const ClarifyAnswer notPartOf = ClarifyAnswer._('not');
  static const ClarifyAnswer happened = ClarifyAnswer._('happened');
  static const ClarifyAnswer byItself = ClarifyAnswer._('itself');

  /// "Usual soreness": it stays muscle soreness, not a complaint.
  static const ClarifyAnswer usualSoreness = ClarifyAnswer._('sore');

  /// "Pain or an injury": the complaints set aside come back.
  static const ClarifyAnswer painOrInjury = ClarifyAnswer._('pain');

  /// "Not sure": nothing changes, and it isn't asked again in this entry.
  static const ClarifyAnswer notSure = ClarifyAnswer._('unsure');

  /// "Yes, I have it now": the emergency advice.
  static const ClarifyAnswer alarmYes = ClarifyAnswer._('now_yes');

  /// "No, it has gone": logged without an alarm.
  static const ClarifyAnswer alarmNo = ClarifyAnswer._('now_no');

  /// "Yes, add it" / "No": the question goes on the appointment list or
  /// not.
  static const ClarifyAnswer addYes = ClarifyAnswer._('list_yes');
  static const ClarifyAnswer addNo = ClarifyAnswer._('list_no');

  final String id;
  final String? condition;
  final String? option;
  final String? text;

  /// Where on the map, for an answer given there.
  final List<BodyMark> marks;
}

/// Asks one or two short questions about an entry's complaints when the
/// words don't settle it, rather than guessing: whether something is part
/// of a long-term condition, and whether a body complaint came from an
/// incident or on its own. Answers are remembered for later entries.
class Clarifier {
  const Clarifier._();

  static const String _answeredKey = 'clarifyAnswered';
  static const int maxPerEntry = 3;

  /// At most this many questions about one entry in all, answered ones
  /// included: the chips under the receipt stay short.
  static const int maxQuestions = 2;

  /// Which questions go first when there are more than [maxQuestions]:
  /// safety, then "where does it hurt?" for a pain that names no body
  /// part (the rest is about the place), then the one about a thing on
  /// the day when a link is one day short, then the user's own question
  /// for the GP, then what decides what is counted (training soreness,
  /// part of a condition), then where it is on the body map (one tap there
  /// says the most), then "what were you doing?" for a complaint going on or
  /// back again, then what it is like, then pain or injury, and last when
  /// it started and how long it lasts.
  static int rank(ClarifyQuestion q) => switch (q.kind) {
    ClarifyKind.alarmNow => 0,
    ClarifyKind.detail when q.what == MapQuestions.painWhere => 1,
    ClarifyKind.dayThing => 2,
    ClarifyKind.addToList => 3,
    ClarifyKind.soreness || ClarifyKind.condition => 4,
    ClarifyKind.detail when MapQuestions.uses(q.what) => 5,
    ClarifyKind.detail when q.what == DetailQuestion.context => 6,
    ClarifyKind.detail
        when q.what == SymptomDetails.started.id ||
            q.what == SymptomDetails.lasts.id =>
      9,
    ClarifyKind.detail => 7,
    ClarifyKind.cause => 8,
  };

  /// How many questions about [chatId] were answered, of those that count
  /// towards [maxQuestions]: not "do you have it now?" or "add it to your
  /// list?", and "part of your condition" with the cause question it
  /// settles as one.
  static int answeredCount(String chatId, {Set<String>? done}) {
    done ??= answered(chatId);
    return [
      for (final id in done)
        if (!id.startsWith('${ClarifyKind.alarmNow.name}:') &&
            !id.startsWith('${ClarifyKind.addToList.name}:') &&
            !(id.startsWith('${ClarifyKind.cause.name}:') &&
                done.contains(
                  '${ClarifyKind.condition.name}:'
                  '${id.substring(ClarifyKind.cause.name.length + 1)}',
                )))
          id,
    ].length;
  }

  /// [questions] in the order of [rank] (the order given within one rank),
  /// as many as there is room for under [chatId]: [maxQuestions] less the
  /// ones answered. "Do you have it now?" is always kept.
  static List<ClarifyQuestion> capped(
    String chatId,
    List<ClarifyQuestion> questions, {
    Set<String>? done,
  }) {
    final room = maxQuestions - answeredCount(chatId, done: done);
    final ordered = questions.indexed.toList()
      ..sort((a, b) {
        final r = rank(a.$2).compareTo(rank(b.$2));
        return r != 0 ? r : a.$1.compareTo(b.$1);
      });
    final kept = <ClarifyQuestion>[];
    for (final (_, q) in ordered) {
      if (q.kind == ClarifyKind.alarmNow || kept.length < room) kept.add(q);
    }
    return kept;
  }

  static Set<String> answered(String chatId) => {
    for (final id
        in ((Database.getSetting<Map>(_answeredKey) ?? const {})[chatId]
                as List?) ??
            const [])
      '$id',
  };

  /// Puts back the answered questions of [chatId] (undo on the receipt).
  static Future<void> restoreAnswered(String chatId, Set<String> ids) async {
    final all = {
      for (final e
          in (Database.getSetting<Map>(_answeredKey) ?? const {}).entries)
        '${e.key}': [for (final v in e.value as List) '$v'],
    };
    if (ids.isEmpty) {
      if (all.remove(chatId) == null) return;
    } else {
      all[chatId] = ids.toList();
    }
    await Database.setSetting(_answeredKey, all);
  }

  /// Marks question [id] of [chatId] as dealt with (set or taken off on
  /// the receipt): it is not asked there.
  static Future<void> markAnswered(String chatId, String id) async {
    if (answered(chatId).contains(id)) return;
    await _markAnswered(chatId, id);
  }

  static Future<void> _markAnswered(String chatId, String id) async {
    final all = {
      for (final e
          in (Database.getSetting<Map>(_answeredKey) ?? const {}).entries)
        '${e.key}': [for (final v in e.value as List) '$v'],
    };
    (all[chatId] ??= []).add(id);
    await Database.setSetting(_answeredKey, all);
  }

  static const String _offeredKey = 'clarifyOffered';

  /// Remembers that [questions] were shown in [chatId]: a question the user
  /// passed over in two entries is not asked again.
  static Future<void> noteOffered(
    String chatId,
    List<ClarifyQuestion> questions,
  ) async {
    if (questions.isEmpty) return;
    final all = _offered();
    var changed = false;
    for (final q in questions) {
      final chats = all[q.id] ??= [];
      if (!chats.contains(chatId)) {
        chats.add(chatId);
        changed = true;
      }
    }
    if (changed) await Database.setSetting(_offeredKey, all);
  }

  static Map<String, List<String>> _offered() => {
    for (final e in (Database.getSetting<Map>(_offeredKey) ?? const {}).entries)
      '${e.key}': [for (final v in e.value as List) '$v'],
  };

  /// Complaints that are never part of a long-term condition: a cold, a
  /// medicine's side effect, a crisis.
  static const Set<String> _neverCondition = {
    'respiratory',
    'side-effects',
    'medicine',
    'crisis',
  };

  /// What usually belongs to well-known conditions, so "is your cold part
  /// of your arthritis?" is never asked. A condition not listed here is
  /// asked about for every complaint except [_neverCondition].
  static final List<(RegExp, bool Function(String key))> _related = [
    (
      RegExp(
        r'arthri|artro|artrose|reuma|rheuma|osteo|jicht|gout|lupus',
        caseSensitive: false,
      ),
      (k) => k.startsWith('body:') || k == 'fatigue',
    ),
    (
      RegExp(r'migra', caseSensitive: false),
      (k) =>
          const {'headache', 'dizziness', 'digestive', 'fatigue'}.contains(k),
    ),
    (
      // Not a headache: asking "is your headache part of your diabetes?"
      // reads as odd to people living with it (round 11).
      RegExp(r'diabe|suiker', caseSensitive: false),
      (k) =>
          const {'fatigue', 'dizziness'}.contains(k) ||
          RegExp(r'^body:.*(foot|feet|toe|leg|voet|been|teen)').hasMatch(k),
    ),
    (
      RegExp(
        r'\bibs\b|prikkelbare|crohn|colitis|coeliac|celiac|reflux',
        caseSensitive: false,
      ),
      (k) =>
          const {'digestive', 'fatigue'}.contains(k) ||
          RegExp(r'^body:.*(stomach|belly|abdomen|buik|maag)').hasMatch(k),
    ),
    (
      RegExp(r'asthma|astma|copd|bronch', caseSensitive: false),
      (k) =>
          const {'respiratory', 'fatigue', 'sleep'}.contains(k) ||
          k.startsWith('body:chest'),
    ),
    (
      RegExp(
        r'depress|anxi|angst|bipolar|adhd|ptsd|burn.?out|ocd',
        caseSensitive: false,
      ),
      (k) => const {'mood', 'stress', 'panic', 'sleep', 'fatigue'}.contains(k),
    ),
    (
      RegExp(r'endometri|pcos|adenomyo', caseSensitive: false),
      (k) =>
          const {'digestive', 'fatigue', 'mood'}.contains(k) ||
          k.startsWith('body:'),
    ),
  ];

  /// The conditions [key] could be part of.
  static List<String> conditionsFor(String key, List<String> conditions) {
    if (_neverCondition.contains(key)) {
      // Asthma and a cold: still worth asking.
      return [
        for (final c in conditions)
          if (key == 'respiratory' &&
              _related.any((r) => r.$1.hasMatch(c) && r.$2(key)))
            c,
      ];
    }
    return [
      for (final c in conditions)
        if (_related
            .firstWhere(
              (r) => r.$1.hasMatch(c),
              orElse: () => (RegExp(''), (_) => true),
            )
            .$2(key))
          c,
    ];
  }

  static bool _namedAfter(Topic t, String condition) {
    final c = condition.toLowerCase().trim();
    final tag = t.tag.toLowerCase();
    return c.length >= 3 && (tag.contains(c) || c.contains(tag));
  }

  /// What brought an ache on, in the user's words: an activity it came
  /// from or after.
  static final RegExp _causeGiven = RegExp(
    r"\b(from|after|during|doing|since|door|na|tijdens|sinds|van)\s+"
    r"(the |my |a |het |de |mijn |een )?(\w+ )?"
    r"(deadlifts?|squats?|lifting|lifts?|gym|training|session|match|game|"
    r"football|footie|run|running|rugby|tennis|padel|hockey|netball|"
    r"shift|gardening|garden|digging|cycling|ride|hike|climbing|"
    r"voetbal|hardlopen|sportschool|training|tuinieren|tuin|wedstrijd|"
    r"fietsen|tillen|sjouwen)\b|"
    r"\bin the \d+(st|nd|rd|th)? min|"
    // Heavy work and wounds say how it came on too ("8 uur muren
    // stapelen", "zwaar werk gehad", "hand geschraapt").
    r"\b(lifting|lifted|carrying|carried|heavy work|hard graft|bricks|"
    r"zwaar werk|tillen|getild|sjouwen|gesjouwd|stapelen|gestapeld|"
    r"metselen|gemetseld|scraped|grazed|cut|burnt|burned|geschaafd|"
    r"geschraapt|gesneden|verbrand|"
    // Carrying or holding a baby all day: "van de kleine heel den dag te
    // dragen", "als ik de fles of de kleine vastneem".
    r"getuinierd|gardened|gewied|dozen|boxes|verhuisd|moving house|"
    // Slept wrong or walked: "verkeerd gelegen, nieuw kussen", "na de
    // middagwandeling".
    r"verkeerd gelegen|slept (funny|wrong|awkwardly)|kussen|pillow|"
    r"\w*wandeling|walk|walked|hike|hiked|"
    r"dragen|draag|gedragen|vastnemen|vastneem|optillen|opgetild|"
    r"holding (the|my) baby|carrying (the|my) baby)\b|"
    // Training said in the same entry: "18 miles this morning", "did the
    // tempo anyway".
    r"\b(\d+(\.\d+)? ?(miles?|mi|km|k)\b|tempo|long run|intervals|"
    r"parkrun|duurloop|intervaltraining)",
    caseSensitive: false,
  );

  /// Whether [text] says what brought an ache on ("sore from deadlifts",
  /// "na het tuinieren").
  static bool saysCause(String text) => _causeGiven.hasMatch(text);

  /// At most this many "is it part of ...?" questions in one entry.
  static const int maxConditionQuestions = 2;

  /// The questions still open for [chat], whose user wrote [words].
  /// [continuing]: complaints in this entry seen in an earlier entry
  /// ("Back pain: continuing since 30 Nov", "Wrist pain: back again"); how
  /// they came on was said or asked there.
  static List<ClarifyQuestion> questionsFor(
    Chat chat,
    String words, {
    Set<String> continuing = const {},
  }) {
    if (!chat.isClassified) return const [];
    final done = answered(chat.id);
    if (done.length >= maxPerEntry) return const [];
    final conditions = Conditions.all;
    final incident = ComplaintFinder.describesIncident(words);
    final flare = ComplaintFinder.describesFlare(words);
    // "Sore from deadlifts yesterday", "after the match": the cause was
    // given, and an update on an earlier episode has its cause there.
    final causeKnown = _causeGiven.hasMatch(words) || chat.continuesId != null;
    final offered = _offered();
    // Passed over in two other entries: the user doesn't want to answer it.
    bool ignored(String id) =>
        (offered[id] ?? const []).where((c) => c != chat.id).length >= 2;
    final questions = <ClarifyQuestion>[];
    var conditionQuestions = 0;
    for (final t in chat.topics) {
      if (!ComplaintCounts.isComplaint(t)) continue;
      final key = ComplaintCounts.keyOf(t);
      final linked = chat.conditionLinks.containsKey(key);
      // "Migraine" with migraine noted: it is the condition itself.
      final candidates = [
        for (final c in conditionsFor(key, conditions))
          if (!_namedAfter(t, c)) c,
      ];
      final injuryByIncident = t.domain == HealthDomain.injury && incident;
      var askedCondition = false;
      if (candidates.isNotEmpty &&
          !linked &&
          !injuryByIncident &&
          conditionQuestions < maxConditionQuestions &&
          !Conditions.linkDecided(key) &&
          !done.contains('condition:$key') &&
          !ignored('condition:$key')) {
        questions.add(ClarifyQuestion(ClarifyKind.condition, t, candidates));
        conditionQuestions++;
        askedCondition = true;
      }
      final body =
          t.domain == HealthDomain.pain || t.domain == HealthDomain.injury;
      // Not while "is it part of ...?" is open: if it is, how it came on
      // is no longer a question.
      if (body &&
          !askedCondition &&
          !linked &&
          !incident &&
          !flare &&
          !causeKnown &&
          !continuing.contains(key) &&
          Conditions.kindFor(key) == null &&
          !done.contains('cause:$key') &&
          !ignored('cause:$key')) {
        questions.add(ClarifyQuestion(ClarifyKind.cause, t, conditions));
      }
    }
    // Sore after training: only the user can say whether it is the usual
    // soreness or pain.
    final sore = chat.topics.where(TrainingSoreness.isTopic).firstOrNull;
    if (sore != null &&
        !done.contains('soreness:${ComplaintCounts.keyOf(sore)}') &&
        !ignored('soreness:${ComplaintCounts.keyOf(sore)}')) {
      questions.add(ClarifyQuestion(ClarifyKind.soreness, sore, const []));
    }
    // Which condition first: then how a body complaint came on is often
    // no longer a question.
    questions.sort((a, b) => a.kind.index.compareTo(b.kind.index));
    return questions.take(maxPerEntry - done.length).toList();
  }

  /// At most [SymptomDetails.maxPerEntry] questions about what the
  /// complaints in [chat] are like: first "what were you doing?" for one
  /// going on or back again, then what it is like. The first is always the
  /// fixed one; when the on-device model chose in the background, its
  /// choice orders the rest. Nothing already told about the complaint
  /// recently, nothing skipped twice. [unlimited] lists every open one.
  static List<ClarifyQuestion> detailQuestions(
    Chat chat, {
    Set<String>? done,
    Map<String, ({DetailCourse course, DateTime since})> courses = const {},
    bool unlimited = false,
  }) {
    if (!chat.isClassified) return const [];
    done ??= answered(chat.id);
    final asked = done.where((id) => id.startsWith('detail:')).length;
    final room = unlimited ? 1 << 20 : SymptomDetails.maxPerEntry - asked;
    if (room <= 0) return const [];
    final pick = SymptomDetails.pickOf(chat.id);
    final known = chat.createdAt.subtract(SymptomDetails.known);
    final context = <ClarifyQuestion>[];
    final details = <ClarifyQuestion>[];
    final seen = <String>{};
    final words = SymptomDetails.wordsOf(chat.id);
    for (final t in chat.topics) {
      if (!SymptomDetails.asksAbout(t)) continue;
      final key = ComplaintCounts.keyOf(t);
      if (!seen.add(key)) continue;
      final course = courses[key]?.course ?? DetailCourse.fresh;
      bool open(String question, DateTime since) =>
          !done!.contains('detail:$key:$question') &&
          !SymptomDetails.skippedTooOften(key, question) &&
          !SymptomDetails.answeredSince(key, question, since, chatId: chat.id);
      if (course != DetailCourse.fresh) {
        // Going on: asked once in the episode. Back again: a new start,
        // asked again.
        final since = course == DetailCourse.ongoing
            ? courses[key]!.since
            : chat.createdAt;
        if (open(DetailQuestion.context, since)) {
          context.add(
            ClarifyQuestion(
              ClarifyKind.detail,
              t,
              const [],
              what: DetailQuestion.context,
              variant: course == DetailCourse.ongoing ? 'ongoing' : 'back',
              options: SymptomDetails.contextQuestion.options,
            ),
          );
        }
      }
      for (final q in SymptomDetails.questionsFor(
        t,
        course: course,
        words: words,
      )) {
        if (!open(q.id, known)) continue;
        details.add(
          ClarifyQuestion(
            ClarifyKind.detail,
            t,
            const [],
            what: q.id,
            options: q.options,
          ),
        );
      }
    }
    // Where it is on the body map goes first, before "what were you
    // doing?". The first question is always the fixed one, so it never
    // changes while on screen; the model's choice only orders what comes
    // after.
    final all = [
      ...details.where((q) => MapQuestions.uses(q.what)),
      ...context,
      ...details.where((q) => !MapQuestions.uses(q.what)),
    ];
    if (pick != null && pick.ask.isNotEmpty && all.length > 1) {
      final first = all.first;
      final rest = all.skip(1).toList();
      int rank(ClarifyQuestion q) {
        // Where a pain is goes first: it names the complaint.
        if (q.what == MapQuestions.painWhere) return -2;
        if (MapQuestions.uses(q.what)) return -1;
        final i = pick.ask.indexOf('${q.key}/${q.what}');
        return i < 0 ? pick.ask.length : i;
      }

      final indexed = rest.indexed.toList()
        ..sort((a, b) {
          final r = rank(a.$2).compareTo(rank(b.$2));
          return r != 0 ? r : a.$1.compareTo(b.$1);
        });
      return [first, for (final (_, q) in indexed) q].take(room).toList();
    }
    return all.take(room).toList();
  }

  /// At most one question about a thing on [chat]'s day ([DayQuestion]),
  /// whose user wrote [words]: when a link between one of its complaints
  /// and the thing is one day short ([Suspicions.forEntry]). Not when one
  /// was answered on this entry already, nor when passed over in two
  /// other entries.
  static List<ClarifyQuestion> dayThingQuestions(
    Chat chat,
    String words, {
    Set<String>? done,
  }) {
    if (!chat.isClassified) return const [];
    done ??= answered(chat.id);
    if (done.any((id) => id.startsWith('${ClarifyKind.dayThing.name}:'))) {
      return const [];
    }
    final found = Suspicions.forEntry(chat, words);
    if (found == null) return const [];
    final topic = chat.topics
        .where(
          (t) =>
              ComplaintCounts.isComplaint(t) &&
              ComplaintCounts.keyOf(t) == found.key,
        )
        .firstOrNull;
    if (topic == null) return const [];
    final q = ClarifyQuestion(
      ClarifyKind.dayThing,
      topic,
      const [],
      what: found.question.id,
      options: [for (final a in found.question.answers) a.id],
    );
    final offered = _offered()[q.id] ?? const [];
    if (offered.where((c) => c != chat.id).length >= 2) return const [];
    return [q];
  }

  /// Whether [chat] has more open detail questions than room for them, so
  /// that choosing (by the on-device model) is worth doing at all.
  static bool hasDetailChoice(Chat chat) {
    final done = answered(chat.id);
    final asked = done.where((id) => id.startsWith('detail:')).length;
    final room = SymptomDetails.maxPerEntry - asked;
    return room > 0 && _allDetailQuestions(chat, done).length > room;
  }

  static List<ClarifyQuestion> _allDetailQuestions(
    Chat chat,
    Set<String> done,
  ) => detailQuestions(chat, done: done, unlimited: true);

  /// How the complaint is named in a question: "your back", "your
  /// dizziness".
  static String nameOf(
    Topic t,
    String languageCode,
    String Function(String) tr,
  ) {
    final parts = LocalClassifier.bodyPartsInOrder(t.tag);
    if ((t.domain == HealthDomain.pain || t.domain == HealthDomain.injury) &&
        parts.isNotEmpty) {
      final p = parts.first;
      return TagLabels.part(
        '${p[0].toUpperCase()}${p.substring(1)}',
        languageCode,
      );
    }
    return t.label(tr).toLowerCase();
  }

  /// How the complaint itself is named where the sentence is about the
  /// complaint, not where it is: "your eye pain" ("Your eye pain is still
  /// going", never "Your eye is still going"), "your dizziness"; "IBS"
  /// keeps its capitals.
  static String complaintName(Topic t, String Function(String) tr) {
    final name = t.label(tr);
    if (name.length < 2 || name[1] != name[1].toLowerCase()) return name;
    return name[0].toLowerCase() + name.substring(1);
  }

  /// The name [q] uses for its complaint: the complaint itself for "is
  /// still going" and "keeps coming back", else as [nameOf] says it.
  static String nameIn(
    ClarifyQuestion q,
    String languageCode,
    String Function(String) tr,
  ) => q.kind == ClarifyKind.detail && q.what == DetailQuestion.context
      ? complaintName(q.topic, tr)
      : nameOf(q.topic, languageCode, tr);

  /// [chat] after the answer to [q], and the answer remembered.
  static Future<Chat> apply(
    Chat chat,
    ClarifyQuestion q,
    ClarifyAnswer a, {
    String languageCode = 'en',
  }) async {
    final key = q.key;
    if (q.kind == ClarifyKind.dayThing) {
      final question = q.what ?? '';
      if (a.id == 'skip') {
        await Suspicions.asked(question, skipped: true);
      } else {
        // Kept for the day like a tapped thing; "Normal" keeps nothing.
        final choice = QuickThings.question(question)?.choiceOf(a.option ?? '');
        if (choice != null) await EntryThings.tap(chat.id, choice);
        await Suspicions.asked(question);
      }
      await _markAnswered(chat.id, q.id);
      return chat;
    }
    if (q.kind == ClarifyKind.detail) {
      final question = q.what ?? '';
      switch (a.id) {
        case 'detail' when a.option != null:
          await SymptomDetails.record(
            chat,
            key,
            question,
            a.option!,
            text: a.text,
            marks: a.marks,
          );
        case 'skip':
          await SymptomDetails.noteSkip(key, question);
        default:
          await SymptomDetails.record(
            chat,
            key,
            question,
            SymptomDetail.unsure,
          );
      }
      await _markAnswered(chat.id, q.id);
      return chat;
    }
    var topics = chat.topics;
    var links = {...chat.conditionLinks};
    switch (a.id) {
      case 'part':
        links[key] = a.condition!;
        await Conditions.rememberLink(key, a.condition);
      case 'not':
        links.remove(key);
        await Conditions.rememberNoLink(key);
      case 'happened':
        topics = [
          for (final t in topics)
            ComplaintCounts.keyOf(t) == key
                ? Conditions.switchKind(t, HealthDomain.injury, languageCode)
                : t,
        ];
      case 'itself':
        topics = [
          for (final t in topics)
            ComplaintCounts.keyOf(t) == key
                ? Conditions.switchKind(t, HealthDomain.pain, languageCode)
                : t,
        ];
        await Conditions.rememberKind(key, HealthDomain.pain);
      case 'pain':
        // Pain or an injury after all: the complaints the soreness stood
        // in for come back, first.
        var back = SorenessCheck.setAside(chat.id);
        if (back.isEmpty) {
          back = [
            Topic(
              HealthDomain.pain,
              TagLabels.localize('Muscle pain', languageCode),
            ),
          ];
        }
        topics = [
          ...back,
          for (final t in topics)
            if (!TrainingSoreness.isTopic(t) && !back.contains(t)) t,
        ];
        await SorenessCheck.markPain(chat.id);
    }
    await _markAnswered(chat.id, q.id);
    // Linked to a condition: no need to ask how a body complaint came on.
    if (a.id == 'part') await _markAnswered(chat.id, 'cause:$key');
    final updated = chat.copyWith(
      domainId: topics.first.domain.id,
      tag: topics.first.tag,
      otherTopics: topics.skip(1).toList(),
      conditionLinks: links,
    );
    await Database.updateChat(updated);
    return updated;
  }
}
