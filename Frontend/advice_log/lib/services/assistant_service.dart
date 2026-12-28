import 'package:clock/clock.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/ai_output.dart';
import 'package:advice_log/services/alarm_review.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/appointment_prep.dart';
import 'package:advice_log/services/period_summary.dart';
import 'package:advice_log/models/ai_tone.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/classification.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/models/message.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_finder.dart';
import 'package:advice_log/services/conditions.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:advice_log/services/conversation_planner.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/good_day.dart';
import 'package:advice_log/services/training_soreness.dart';
import 'package:advice_log/services/reply_fold.dart';
import 'package:advice_log/services/local_classifier.dart';
import 'package:advice_log/services/tag_labels.dart';
import 'package:advice_log/services/levels.dart';
import 'package:advice_log/services/question_router.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:advice_log/services/similarity_service.dart';
import 'package:advice_log/services/packs/migraine.dart';
import 'package:advice_log/services/packs/period.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:advice_log/services/translator.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

/// Another journal entry from the last few days, given to the on-device
/// model so a conversation can build on earlier ones.
class RecentEntry {
  final String id;
  final DateTime at;

  /// What the user wrote (or the entry summary), shortened.
  final String text;
  final String? tag;

  const RecentEntry({
    required this.id,
    required this.at,
    required this.text,
    this.tag,
  });
}

class AssistantReply {
  final String text;

  /// Where the reply was generated; null for the offline guided assistant.
  final LlmLocation? location;

  const AssistantReply(this.text, {this.location});

  bool get guided => location == null;
}

/// What a reply is to: the entry, its messages and what is known around
/// it, and what the reply steps worked out on the way.
class ReplyInput {
  ReplyInput({
    required this.chat,
    required this.history,
    required this.profile,
    required this.related,
    required this.safety,
    required this.languageCode,
    this.onPartial,
    this.healthContext,
    this.recent = const [],
    this.now,
    this.vettedAnswers = true,
    this.crisisCheck = false,
    this.earlierReadings = const [],
    this.useModel = true,
  }) : latest = history.lastWhere(
         (m) => m.isByUser,
         orElse: () => Message(
           chatId: chat.id,
           content: '',
           timestamp: clock.now(),
           isByUser: true,
         ),
       );

  final Chat chat;
  final List<Message> history;
  final UserProfile profile;
  final List<RelatedEntry> related;
  final SafetyLevel safety;
  final String languageCode;
  final void Function(String partial)? onPartial;
  final String? healthContext;
  final List<RecentEntry> recent;
  final DateTime? now;

  /// Whether a vetted answer may be the reply (not when it is added after
  /// the normal reply).
  final bool vettedAnswers;

  /// A remark about suicide or self-harm in another entry of the last few
  /// days that the app hasn't checked in about yet: the reply opens with a
  /// gentle "how are you doing now?" and the crisis lines.
  final bool crisisCheck;

  /// The user's readings in their other entries, oldest first: what a new
  /// reading is compared with ("Lower than your last").
  final List<Reading> earlierReadings;

  /// Whether the models may be used at all. Saving a journal entry never
  /// waits for them: its reply is the built-in one, the same as without a
  /// model installed.
  final bool useModel;

  /// The message being answered.
  final Message latest;

  /// Everything the user wrote in the entry, oldest first.
  late final String userText = [
    for (final m in history)
      if (m.isByUser) m.content,
  ].join('\n');

  /// What the app already replied in the entry.
  late final List<String> earlierReplies = [
    for (final m in history)
      if (!m.isByUser) m.content,
  ];

  /// [latest] in lower case, with straight apostrophes.
  late final String plain = latest.content.toLowerCase().replaceAll('’', "'");

  /// Whether the user asked for short replies.
  bool get brief => profile.tone == AiTone.direct;

  // Worked out by the reply steps.

  /// The model that may word the reply, if any.
  LlmEngine? engine;

  /// Other entries of the last day the guide may use.
  List<String> earlierToday = const [];

  /// What the curated guide decided, if it knows the complaint.
  GuideDecision? decision;

  /// The answer about the app for [latest], if there is one.
  LibraryAnswer? answer;

  /// The same request, with the vetted answer left to the caller.
  ReplyInput withoutVettedAnswers() => ReplyInput(
    chat: chat,
    history: history,
    profile: profile,
    related: related,
    safety: safety,
    languageCode: languageCode,
    onPartial: onPartial,
    healthContext: healthContext,
    recent: recent,
    now: now,
    vettedAnswers: false,
    crisisCheck: crisisCheck,
    earlierReadings: earlierReadings,
    useModel: useModel,
  );
}

/// The "brain" of a log conversation. Mirrors the backend LangGraph flow:
/// set tone -> chat -> classify -> confirm -> retrieve related -> summarize.
///
/// Talks to whichever [LlmEngine] is active (the on-device model by default)
/// and falls back to on-device rules whenever no model is available or it
/// fails, so the app always works.
class AssistantService {
  /// [engine] words replies and tags; the app passes none, so replies come
  /// from rules only. [writingHelp] is the optional on-device model the user
  /// downloaded for the report's summary paragraph (by default [engine]).
  AssistantService({
    required this._engine,
    LlmEngine? Function()? writingHelp,
    LocalClassifier? classifier,
    GuidedAssistant? guided,
    JournalGuide? guide,
    SafetyService? safety,
    this._understand,
    Future<AnswerLibrary?> Function()? answers,
  }) : _writingHelp = writingHelp ?? _engine,
       _loadAnswers = answers,
       _classifier = classifier ?? LocalClassifier(),
       _guided = guided ?? GuidedAssistant(),
       _guide = guide ?? JournalGuide(),
       _safety = safety ?? SafetyService();

  final LlmEngine? Function() _engine;
  final LlmEngine? Function() _writingHelp;
  final LocalClassifier _classifier;
  final GuidedAssistant _guided;
  final JournalGuide _guide;
  final SafetyService _safety;
  late final ComplaintFinder _finder = ComplaintFinder(
    guide: _guide,
    classifier: _classifier,
    conditions: _registeredConditions,
  );

  final Future<AnswerLibrary?> Function()? _loadAnswers;
  Future<AnswerLibrary?>? _answers;

  /// The answer about the app ("how do I make a report?") to [text], if
  /// there is one. The app never answers health questions: those are for
  /// the GP or pharmacist, and go on the list for the appointment.
  Future<LibraryAnswer?> answerFor(
    String text,
    String languageCode, {
    String context = '',
    List<String> earlierReplies = const [],
    Set<String> skip = const {},
  }) async {
    final load = _loadAnswers;
    if (load == null) return null;
    final library = await (_answers ??= load());
    if (library == null) return null;
    LibraryAnswer? fresh(LibraryAnswer? a) =>
        a == null || earlierReplies.any((r) => r.contains(a.text)) ? null : a;
    // The same answer twice in one entry helps nobody.
    final direct = fresh(library.match(text, languageCode, skip: skip));
    if (direct != null || context.isEmpty) return direct;
    // "Is that normal?" asked about something new in this message (being
    // tired) is not about the entry's back pain; "how long will it last?"
    // with nothing new in it is.
    final namesSomethingElse = (await _finder.find(text)).isNotEmpty;
    return fresh(
      library.match(
        text,
        languageCode,
        context: context,
        topicInQuestion: namesSomethingElse,
        skip: skip,
      ),
    );
  }

  /// The on-device understanding model: which situation an entry is about
  /// when no keyword matches (null when it isn't installed or isn't sure).
  final Future<String?> Function(String text)? _understand;

  /// Where replies are generated right now; null in guided mode.
  LlmLocation? get location => _engine()?.location;
  bool get hasModel => _engine() != null;

  /// Whether the on-device understanding model can be asked.
  bool get canUnderstand => _understand != null;

  /// The on-device model, when it is downloaded: it may only choose among
  /// vetted questions ([SymptomDetails.pick]).
  LlmEngine? get model => _engine();
  String get modelName => _engine()?.displayName ?? '';

  /// 0–10 severity mentioned in [text] (e.g. "about 7/10"), if any.
  int? estimateSeverity(String text, {bool askedScale = false}) =>
      _classifier.estimateSeverity(text, askedScale: askedScale);

  /// Severity from a number the user gave, or null.
  int? ratedSeverity(String text, {bool askedScale = false}) =>
      _classifier.ratedSeverity(text, askedScale: askedScale);

  // ---------------------------------------------------------------- classify

  /// Field order matters for constrained decoding: the model writes the
  /// title, label and symptoms first and only then picks the domain, which
  /// keeps the domain consistent with what it just wrote.
  static final Map<String, dynamic> classificationSchema = {
    'type': 'object',
    'properties': {
      'title': {'type': 'string', 'maxLength': 60},
      'tag': {'type': 'string', 'maxLength': 40},
      'symptoms': {
        'type': 'array',
        'items': {'type': 'string', 'maxLength': 30},
        'maxItems': 5,
      },
      'domain': {
        'type': 'string',
        'enum': [for (final d in HealthDomain.values) d.id],
      },
      'other_topics': {
        'type': 'array',
        'maxItems': 2,
        'items': {
          'type': 'object',
          'properties': {
            'tag': {'type': 'string', 'maxLength': 40},
            'domain': {
              'type': 'string',
              'enum': [for (final d in HealthDomain.values) d.id],
            },
          },
          'required': ['tag', 'domain'],
          'additionalProperties': false,
        },
      },
    },
    'required': ['title', 'tag', 'symptoms', 'domain', 'other_topics'],
    'additionalProperties': false,
  };

  /// What each domain id means, for the model.
  static const Map<HealthDomain, String> _domainHints = {
    HealthDomain.general: 'none of the others',
    HealthDomain.pain: 'aches and pain in back, joints, muscles, limbs',
    HealthDomain.injury: 'sprains, falls, cuts, bruises, burns',
    HealthDomain.headache: 'headache, migraine, dizziness, numbness',
    HealthDomain.mental: 'stress, anxiety, low mood, panic',
    HealthDomain.sleep: 'sleep problems, insomnia, fatigue, tiredness',
    HealthDomain.digestive: 'stomach, nausea, vomiting, bowel, reflux',
    HealthDomain.respiratory: 'cough, cold, flu, fever, sore throat, asthma',
    HealthDomain.skin: 'rash, itching, eczema, acne',
    HealthDomain.heart: 'chest discomfort, palpitations, blood pressure',
    HealthDomain.nutrition: 'diet, weight, appetite, hydration',
    HealthDomain.fitness: 'exercise, sport, walking, training',
    HealthDomain.medication: 'medicines, doses, side effects',
  };

  /// The entry's topics: the main one from the model (or keywords, or the
  /// understanding model), plus every other topic the entry clearly names.
  /// Severity only comes from what the user wrote (a rating or words like
  /// "unbearable"), never from a model's guess.
  ///
  /// With [useModel] false only the built-in lists and rules are used (the
  /// same as without a model installed): fast enough to save an entry
  /// with. The models then refine it in the background
  /// (ChatRepository.refineInBackground).
  Future<Classification> classify(
    String text, {
    String languageCode = 'en',
    bool useModel = true,
  }) async => Period.retag(
    await _classifyTopics(text, languageCode: languageCode, useModel: useModel),
    text,
    (tag) => TagLabels.localize(tag, languageCode),
  );

  Future<Classification> _classifyTopics(
    String text, {
    String languageCode = 'en',
    bool useModel = true,
  }) async {
    String label(String tag) => TagLabels.localize(tag, languageCode);
    final understood = useModel ? _understand : null;
    final local = _classifier.classify(text);
    // About a child: not the user's own complaint.
    if (_safety.aboutChild(text)) {
      return Classification(
        domain: HealthDomain.general,
        tag: label('About a child'),
        title: local.title,
      );
    }
    // "Kan ik dat ergens in de app zien?" is a question about the app, even
    // when it names a complaint.
    final aboutApp = await answerFor(text, languageCode);
    if (aboutApp != null && aboutApp.isAboutTheApp) {
      return Classification(
        domain: HealthDomain.general,
        tag: label('App question'),
        title: local.title,
      );
    }
    final crisis = _safety.assess(text) == SafetyLevel.crisis
        ? [Topic(HealthDomain.mental, label('Suicidal thoughts'))]
        : const <Topic>[];
    // The separate complaints in the message ("rug en schouder allebei
    // zeer" is two), and the context: a medicine taken, food, coffee.
    final complaints = await _finder.find(text, understood: understood);
    final context = [
      for (final t in _guide.topicsIn(text))
        if (t.domain == HealthDomain.medication ||
            t.domain == HealthDomain.nutrition)
          t,
    ];
    final named = {
      for (final c in complaints) c.domain,
      for (final t in context) t.domain,
    };
    if (complaints.isEmpty &&
        _aboutTheApp.hasMatch(TextUtils.normalize(text))) {
      // "Where is this stored?" is not a health complaint.
      return Classification(
        domain: HealthDomain.general,
        tag: label('App question'),
        title: local.title,
      );
    }
    // A question that names no new symptom is not a complaint: one about
    // the user's own data ("how many triptan days this month?") or a
    // medical question ("shld i worry?"). Safety comes first: anything a
    // safety rule picks up is logged as usual.
    final question = await _pureQuestionTag(text, understood: understood);
    if (question != null) {
      return Classification(
        domain: HealthDomain.general,
        tag: label(question),
        title: local.title,
      );
    }
    final base = await _classifyMain(text, languageCode, useModel: useModel);
    var main = base;
    // A model that tags "Good day, no cramps" as a stomach complaint, or
    // picks a category the message doesn't name: the first complaint the
    // message does name is the main one.
    if (main.domain != HealthDomain.general && !named.contains(main.domain) ||
        main.domain == HealthDomain.general && complaints.isNotEmpty) {
      final first = complaints.firstOrNull;
      main = first == null
          ? local
          : Classification(
              domain: first.domain,
              tag: first.tag,
              symptoms: main.symptoms,
              title: main.title,
            );
    }
    final parts = LocalClassifier.bodyPartsIn(text);
    // "Lower back pain" for sore knees: a body part the entry never names.
    bool fits(String tag) =>
        LocalClassifier.bodyPartsIn(tag).difference(parts).isEmpty;
    // A bare category ("pain"), several labels in one ("sleep, pain") or a
    // body part the entry never names: use the app's own label instead.
    // The app's own label is reliable when it is specific ("Migraine",
    // "Knee pain"); the model's is used when the app has nothing better.
    final said = TextUtils.normalize(TextUtils.withoutNonComplaints(text));
    String better(HealthDomain d, String tag) {
      final clean = _tidy(tag);
      final usable = fits(clean) && !_bare(clean) && _namedIfSaid(clean, said);
      final says = _classifier.domainsIn(clean);
      // The model's label names its own category ("Sprained ankle").
      if (usable && says.contains(d)) return clean;
      final own = _classifier.tagFor(d, text);
      final ownUsable = fits(own) && !_bare(own);
      // Otherwise the app's label, when it is specific ("Migraine" rather
      // than "Hooikoorts" for a migraine).
      if (!_generic(own) && ownUsable) return own;
      if (usable && says.isEmpty) return clean;
      if (own != 'General note' && ownUsable) return own;
      return _fallbackTag(d, text);
    }

    // Which complaint the main topic is: for pain and injuries, the body
    // part the model's label names, else the first one.
    final bodyMain = Complaint.isBodyDomain(main.domain);
    final modelParts = LocalClassifier.bodyPartsIn(main.tag);
    final mainComplaint = bodyMain
        ? complaints
                  .where(
                    (c) =>
                        c.isBody &&
                        c.part != null &&
                        modelParts.contains(c.part),
                  )
                  .firstOrNull ??
              complaints.where((c) => c.isBody).firstOrNull
        : complaints.where((c) => c.domain == main.domain).firstOrNull;
    String mainTag;
    if (mainComplaint != null && mainComplaint.isBody) {
      // The model's label when it names this part ("Sprained ankle"),
      // otherwise the part's own ("Shoulder pain").
      final clean = _tidy(main.tag);
      final named = LocalClassifier.bodyPartsIn(clean);
      // An injury label for pain nobody said came from an injury
      // ("Polsblessure" for a wrist that aches from carrying).
      final kindMatches =
          !(mainComplaint.domain == HealthDomain.pain &&
              RegExp(
                r'blessure|injur|sprain|strain|verstuik|verrek|fractur|breuk',
                caseSensitive: false,
              ).hasMatch(clean));
      mainTag =
          mainComplaint.part != null &&
              named.length == 1 &&
              named.contains(mainComplaint.part) &&
              !_bare(clean) &&
              kindMatches &&
              _namedIfSaid(clean, said) &&
              // Not when the app's label is more precise ("Lower back").
              !(mainComplaint.tag.startsWith('Lower back') &&
                  !RegExp(
                    r'lower|onderrug|lage rug',
                    caseSensitive: false,
                  ).hasMatch(clean))
          ? clean
          : mainComplaint.part == null
          ? better(mainComplaint.domain, main.tag)
          : mainComplaint.tag;
    } else {
      mainTag = better(main.domain, main.tag);
    }
    final mainDomain = mainComplaint?.domain ?? main.domain;
    final keywordTopics = [
      for (final c in complaints)
        if (!identical(c, mainComplaint))
          Topic(c.domain, label(_otherLabel(c, base.others, better))),
      ...context.map((t) => Topic(t.domain, label(t.tag))),
    ];
    final result = Classification(
      domain: mainDomain,
      tag: label(mainTag),
      severity: _classifier.estimateSeverity(text),
      symptoms: main.symptoms
          .where(
            (s) => !const {
              'none',
              'n/a',
              'geen',
              '-',
            }.contains(s.toLowerCase().trim()),
          )
          .toList(),
      title: main.title == null ? null : _tidy(main.title!),
      others: Classification.cleanOthers(mainDomain, mainTag: mainTag, [
        ...crisis,
        for (final t in [
          ...keywordTopics,
          // The model's other topics only where the words back them up
          // and the complaints didn't already give that category.
          for (final o in base.others)
            if (named.contains(o.domain) && !Complaint.isBodyDomain(o.domain))
              Topic(o.domain, label(better(o.domain, o.tag))),
        ])
          // An injury or headache already explains a pain with no body
          // part of its own.
          if (!(t.domain == HealthDomain.pain &&
              LocalClassifier.bodyPartsIn(t.tag).isEmpty &&
              (mainDomain == HealthDomain.injury ||
                  mainDomain == HealthDomain.headache)))
            t,
      ]),
    );
    final title = result.title;
    if (title == null) return result;
    final joined = joinLabels(title, [
      result.tag,
      for (final o in result.others) o.tag,
    ], and: languageCode.startsWith('nl') ? 'en' : 'and');
    return joined == title
        ? result
        : Classification(
            domain: result.domain,
            tag: result.tag,
            severity: result.severity,
            symptoms: result.symptoms,
            title: joined,
            others: result.others,
          );
  }

  /// A title that only strings labels together ("Knee pain headache") as
  /// a phrase: "Knee pain and headache". Any other title is kept.
  static String joinLabels(
    String title,
    List<String> labels, {
    String and = 'and',
  }) {
    final byLower = {
      for (final l in labels)
        if (l.trim().isNotEmpty) l.trim().toLowerCase(): l.trim(),
    };
    final keys = byLower.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    var rest = title.trim().toLowerCase();
    final found = <String>[];
    while (rest.isNotEmpty) {
      final k = keys
          .where(
            (k) =>
                !found.contains(k) &&
                rest.startsWith(k) &&
                (rest.length == k.length || rest[k.length] == ' '),
          )
          .firstOrNull;
      if (k == null) return title;
      found.add(k);
      rest = rest.substring(k.length).trim();
    }
    if (found.length < 2) return title;
    String word(int i) {
      final l = byLower[found[i]]!;
      // "Headache" mid-sentence is "headache"; "IBS" stays.
      if (i == 0 || l.length < 2 || l[1] != l[1].toLowerCase()) return l;
      return '${l[0].toLowerCase()}${l.substring(1)}';
    }

    final words = [for (var i = 0; i < found.length; i++) word(i)];
    return '${words.sublist(0, words.length - 1).join(', ')} $and ${words.last}';
  }

  /// Labels that name a condition ("Panic", "Migraine", "Burnout") only
  /// when the user said so: "it's not like a panic attack" is stress.
  static final RegExp _condition = RegExp(
    r'(panic|paniek|migraine|depress|burn.?out|suic|suïc|asthma|astma|'
    r'hernia|sciatica|ischias|arthritis|artrose|eczema|eczeem|flu\b|griep)',
    caseSensitive: false,
  );

  static bool _namedIfSaid(String label, String said) {
    final m = _condition.firstMatch(label);
    if (m == null) return true;
    final stem = m[0]!.toLowerCase().replaceAll(RegExp(r'[^a-zë]'), '');
    return said.contains(stem.length > 5 ? stem.substring(0, 5) : stem);
  }

  /// The label for another complaint: the model's when it names the same
  /// category more precisely ("Nausea" rather than "Stomach upset").
  static String _otherLabel(
    Complaint c,
    List<Topic> modelOthers,
    String Function(HealthDomain, String) better,
  ) {
    if (c.isBody) return c.tag;
    final model = modelOthers.where((o) => o.domain == c.domain).firstOrNull;
    if (model == null) return c.tag;
    final label = better(c.domain, model.tag);
    return label == 'General note' ? c.tag : label;
  }

  /// "  :migraine terug" -> "Migraine terug".
  static String _tidy(String text) {
    final t = text
        .replaceFirst(RegExp(r'^[^\p{L}\p{N}]+', unicode: true), '')
        .trim();
    return t.isEmpty ? text : '${t[0].toUpperCase()}${t.substring(1)}';
  }

  /// The app's label says no more than the category.
  static bool _generic(String tag) => const {
    'General note',
    'Pain',
    'Injury',
    'Mood',
    'Workout',
    'Eating habits',
  }.contains(tag);

  static const List<Set<String>> _categoryWords = [
    {'pain', 'pijn', 'ache', 'sore'},
    {'headache', 'hoofdpijn', 'migraine'},
    {'sleep', 'slaap', 'insomnia', 'slapeloosheid'},
    {'respiratory', 'respiratie', 'cold', 'cough', 'hoest', 'verkoudheid'},
    {'anxiety', 'stress', 'angst', 'mental'},
    {'fatigue', 'vermoeidheid', 'moe', 'tired'},
    {'stomach', 'digestive', 'buikpijn', 'maag'},
  ];

  /// A label that only names the category, several labels in one ("sleep,
  /// pain") or two categories run together ("Pain headache").
  static bool _bare(String tag) {
    final t = tag.toLowerCase().trim();
    if (t.contains(',') || t.contains('/') && !t.contains('cold / flu')) {
      return true;
    }
    final words = t.split(RegExp(r'\s+')).toSet();
    // Only a body part ("Rug", "Borst"): it says where, not what.
    if (words.length == 1 &&
        LocalClassifier.bodyPartsIn(t).isNotEmpty &&
        !RegExp(r'(pijn|pain|blessure|injury|ache)$').hasMatch(t)) {
      return true;
    }
    if (const {
      'borst',
      'chest',
      'buik',
      'tummy',
      'hoofd',
      'head',
    }.contains(t)) {
      return true;
    }
    // A symptom word on its own ("Stiff", "Sore", "Swollen").
    if (const {
      'stiff',
      'sore',
      'swollen',
      'swelling',
      'achy',
      'aching',
      'tired',
      'stijf',
      'zeer',
      'dik',
      'gezwollen',
      'moe',
      'tender',
      'bruised',
    }.contains(t)) {
      return true;
    }
    final categories = _categoryWords
        .where((c) => c.intersection(words).isNotEmpty)
        .length;
    if (categories >= 2) return true;
    return const {
      'pain',
      'pijn',
      'injury',
      'blessure',
      'sleep',
      'slaap',
      'fitness',
      'respiratory',
      'respirair',
      'digestive',
      'mental',
      'mentaal',
      'general',
      'algemeen',
      'health',
      'gezondheid',
      'heart',
      'hart',
      'nutrition',
      'voeding',
      'skin',
      'huid',
      'symptoms',
      'klachten',
      'metabolisme',
      'metabolism',
      'medication',
      'medicatie',
      'technology',
      'other',
      'headache pain',
      'headache sleep',
      'sleep pain',
    }.contains(t);
  }

  /// [QuestionRouter.dataTag] or [QuestionRouter.questionTag] when [text]
  /// only asks and names no complaint of its own (nothing stated before
  /// the question, and the question reports nothing the user has now);
  /// null otherwise, and always when a safety rule picks it up.
  Future<String?> _pureQuestionTag(
    String text, {
    Future<String?> Function(String text)? understood,
  }) async {
    if (!AnswerLibrary.isQuestion(text) ||
        _safety.assess(text) != SafetyLevel.none ||
        _safety.strokeSigns(text) ||
        _safety.numbnessNeedsDoctorToday(text) ||
        _safety.rectalBleeding(text) ||
        _safety.backRedFlag(text) != null) {
      return null;
    }
    final parts = QuestionRouter.split(text);
    if (parts.question.isEmpty) return null;
    final statement = parts.statement.trim();
    if (statement.isNotEmpty &&
        (await _finder.find(statement, understood: understood)).isNotEmpty) {
      return null;
    }
    // A day told in a few sentences before the question ("Betere dag
    // eindelijk. 20 min gewandeld met de hond ... moet ik dat als sport
    // noteren?") is an entry with a question in it, not only a question.
    if (_toldDay(statement)) return null;
    // Readings or levels written with it ("bp 150/95, is that high?") are
    // a measurement to keep.
    if (Readings.find(text).isNotEmpty ||
        Levels.read(text) != (energy: null, mood: null, sleep: null)) {
      return null;
    }
    if (QuestionRouter.dataQuery(text, now: clock.now()) != null) {
      return QuestionRouter.dataTag;
    }
    if (QuestionRouter.reportsNow(parts.question) &&
        (await _finder.find(
          parts.question,
          understood: understood,
        )).isNotEmpty) {
      return null;
    }
    // A statement without a complaint that still says something about the
    // user's day ("great run today, is it ok to run again tomorrow?")
    // stays an entry.
    if (statement.isNotEmpty && _guide.topicsIn(statement).isNotEmpty) {
      return null;
    }
    return QuestionRouter.questionTag;
  }

  /// Whether [statement] tells something about the day: at least two
  /// sentences, or one of eight words or more. "Quick q." or "neuro said
  /// keep it under 10" is not.
  static bool _toldDay(String statement) {
    final sentences =
        AppointmentPreps.sentencesOf(TextUtils.withoutNonComplaints(statement))
            .map(
              (s) => s.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty),
            )
            .where((w) => w.length >= 3)
            .toList();
    return sentences.length >= 2 || sentences.any((w) => w.length >= 8);
  }

  /// Questions about the app itself (privacy, storage, backups).
  static final RegExp _aboutTheApp = RegExp(
    r'\b(this app|de app|deze app|privacy|private|privé|prive|stored|'
    r'opgeslagen|opslag|storage|back ?up|versleuteld|encrypted|encryption|'
    r'algoritme|algorithm|account|server|cloud|icloud|export|csv|'
    r'who can see|wie kan .{0,20}zien|offline|leaves? (the|my) (phone|device)|'
    r'sent anywhere|go(es)? anywhere|verlaat (de|mijn) (telefoon|toestel)|'
    r'naar een server)\b',
  );

  /// A label for a category when the model's label doesn't fit.
  static const Map<HealthDomain, String> _defaultTag = {
    HealthDomain.pain: 'Pain',
    HealthDomain.injury: 'Injury',
    HealthDomain.headache: 'Headache',
    HealthDomain.mental: 'Stress',
    HealthDomain.sleep: 'Poor sleep',
    HealthDomain.digestive: 'Stomach upset',
    HealthDomain.respiratory: 'Cold / flu',
    HealthDomain.skin: 'Rash',
    HealthDomain.heart: 'Blood pressure',
    HealthDomain.nutrition: 'Eating habits',
    HealthDomain.fitness: 'Workout',
    HealthDomain.medication: 'Medicine',
  };

  static final RegExp _saysBloodPressure = RegExp(
    r'blood pressure|bloeddruk|\bbp\b|\d{2,3} ?/ ?\d{2,3}',
    caseSensitive: false,
  );
  static final RegExp _saysChest = RegExp(
    r'\b(chest|borst)',
    caseSensitive: false,
  );

  /// [_defaultTag], except that a heart complaint is only "Blood pressure"
  /// when the entry says so: a racing heart is palpitations, a tight chest
  /// chest discomfort.
  static String _fallbackTag(HealthDomain d, String text) {
    if (d == HealthDomain.heart && !_saysBloodPressure.hasMatch(text)) {
      return _saysChest.hasMatch(text) ? 'Chest discomfort' : 'Palpitations';
    }
    return _defaultTag[d] ?? 'General note';
  }

  Future<Classification> _classifyMain(
    String text,
    String languageCode, {
    bool useModel = true,
  }) async {
    final local = useModel
        ? await _withUnderstanding(text, _classifier.classify(text))
        : _classifier.classify(text);
    final engine = useModel ? _engine() : null;
    if (engine == null) return local;
    final language = languageCode == 'nl' ? 'Dutch' : 'English';

    try {
      final json = await engine.json(
        system:
            'You classify entries of a personal health journal. Write '
            '"title" (2-6 words) and "tag" (a specific 1-4 word label) in '
            '$language, for example '
            '${languageCode == 'nl' ? '"Kniepijn", "Spanningshoofdpijn", "Hooikoorts" or "Slecht geslapen"' : '"Knee pain", "Tension headache", "Hay fever" or "Poor sleep"'}. '
            'Name a body part only if the entry names it. '
            '"symptoms" are short symptom words from the entry. Leave out '
            'symptoms the user says they do not have or that are gone. '
            '"other_topics" are other, clearly different health complaints '
            'the entry also describes (at most 2, each with a tag in '
            '$language and a domain), e.g. a cold that also ruins sleep; '
            'leave it empty if there is only one. Do not add medication, '
            'exercise or injury unless the entry clearly mentions them. '
            '"domain" is the one that matches the tag:\n'
            '${_domainHints.entries.map((e) => '- ${e.key.id}: ${e.value}').join('\n')}',
        prompt: 'Entry: """$text"""',
        schema: classificationSchema,
      );
      final model = classificationFromJson(json, fallback: local);
      // Small models sometimes give up with "general" where clear keywords
      // (e.g. "hoofdpijn") point to a specific domain; trust those.
      if (model.domain == HealthDomain.general &&
          local.domain != HealthDomain.general) {
        return Classification(
          domain: local.domain,
          tag: local.tag,
          symptoms: model.symptoms.isEmpty ? local.symptoms : model.symptoms,
          title: model.title ?? local.title,
          others: model.others,
        );
      }
      return model;
    } on LlmException catch (e) {
      debugPrint('Classification fell back to local: $e');
      return local;
    }
  }

  /// "Ankle is way better today": the earlier entry about the same thing
  /// (within five days) that [text] is an update on, or null. "Again",
  /// "weer" or "is back" start a new entry: a new episode.
  Future<Chat?> updateTarget(
    String text,
    Iterable<Chat> recent, {
    DateTime? now,
  }) async {
    final at = now ?? clock.now();
    // "Still there day 2, 2nd riza": yesterday's migraine attack goes on,
    // even when the word migraine isn't used.
    if (await _attackGoesOn(text, recent, at) case final attack?) {
      return attack;
    }
    final t = TextUtils.normalize(text.replaceAll("'", ' '));
    if (!_update.hasMatch(t) || _recurrence.hasMatch(t)) return null;
    // The complaints it is about, as the timeline sees them: "knees still
    // stiff" goes to the latest entry with knee pain, not to any pain.
    final keys = {
      for (final c in await _finder.find(text))
        if (ComplaintCounts.isComplaint(c.topic))
          ComplaintCounts.keyOf(c.topic),
    };
    if (keys.isEmpty) return null;
    // "Period started, cramps 8/10, still crying": a period (or its
    // cramps) only goes on with an earlier period entry, never with last
    // week's stomach upset.
    if (Period.mentionsDay(text) || Period.mentionsCramps(text)) {
      keys
        ..removeWhere(
          (k) =>
              k == 'digestive' ||
              k == 'body:pain' ||
              RegExp(r'stomach|abdom|belly|tummy|buik').hasMatch(k),
        )
        ..add(ComplaintCounts.periodCrampsKey);
    }
    final since = at.subtract(const Duration(days: 5));
    final candidates = [
      for (final c in recent)
        if (c.isClassified &&
            c.createdAt.isAfter(since) &&
            keys.every(
              (k) => c.topics.any((topic) => ComplaintCounts.keyOf(topic) == k),
            ))
          c,
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return candidates.firstOrNull;
  }

  /// The migraine entry of yesterday (or today) that [text] goes on with:
  /// it says the attack continues ("day 2", "still there", "nog steeds")
  /// and names a migraine medicine, a headache or nothing else.
  Future<Chat?> _attackGoesOn(
    String text,
    Iterable<Chat> recent,
    DateTime at,
  ) async {
    if (!MigraineWords.continues.hasMatch(text)) return null;
    final keys = {
      for (final c in await _finder.find(text))
        if (ComplaintCounts.isComplaint(c.topic))
          ComplaintCounts.keyOf(c.topic),
    };
    if (keys.any((k) => k != 'headache')) return null;
    // "Day 2 of my period" is the period's day, not the attack's.
    final about =
        keys.isNotEmpty ||
        MigraineWords.inText(text).isNotEmpty ||
        _attackDay.hasMatch(text) && !Period.mentionsDay(text);
    if (!about) return null;
    final yesterday = DateTime(
      at.year,
      at.month,
      at.day,
    ).subtract(const Duration(days: 1));
    final candidates = [
      for (final c in recent)
        if (c.isClassified &&
            !c.createdAt.isBefore(yesterday) &&
            c.createdAt.isBefore(at) &&
            c.topics.any((t) => MigraineWords.migraine.hasMatch(t.tag)))
          c,
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return candidates.firstOrNull;
  }

  /// "Day 2", "tweede dag", "still there": about the attack itself.
  static final RegExp _attackDay = RegExp(
    r'\b(day|dag)\s*(2|3|two|three|twee|drie)\b|\bsecond day\b|'
    r'\btweede dag\b|\bstill (there|here|going|not gone)\b|'
    r'\bnog (steeds|altijd) (niet weg|daar|aanwezig)\b|\bniet weg\b',
    caseSensitive: false,
  );

  static final RegExp _update = RegExp(
    r'\b(better|beter|improving|improved|easing|eased|still|nog steeds|'
    r'nog altijd|same as yesterday|zelfde als gisteren|hetzelfde|worse|'
    r'slechter|erger|less|minder|calmer|rustiger)\b',
  );
  static final RegExp _recurrence = RegExp(
    r'\b(again|terug|back with|is back|opnieuw|another|nieuwe|new)\b|'
    r'\bweer\b(?! (beter|wat beter|een beetje beter))',
  );

  static final RegExp _childDose = RegExp(
    r'\b(paracetamol|ibuprofen|calpol|nurofen|zetpil\w*|dose|dosage|dosis|'
    r'dosering|how much|how many|hoeveel)\b',
  );

  /// How the complaints of a new entry relate to the last entries.
  String? courseNote(Iterable<TimelineItem> items, String languageCode) =>
      _guided.courseNote(items, languageCode);

  /// See [GuidedAssistant.sorenessIsPain].
  String sorenessIsPain(List<String> names, String languageCode) =>
      _guided.sorenessIsPain(names, languageCode);

  /// See [GuidedAssistant.sorenessAnswer].
  String sorenessAnswer({required bool unsure}) =>
      _guided.sorenessAnswer(unsure: unsure);

  /// The translation function replies are written with.
  Translate get translate => _guided.translate;

  /// Whether [text] is only a question about the user's own data ("how
  /// many headache days this month?"), answered from the journal
  /// (DataAnswers) instead of with advice.
  /// With [useModel] false, only the built-in lists read the message.
  Future<bool> isDataQuestion(String text, {bool useModel = true}) async =>
      await _pureQuestionTag(text, understood: useModel ? _understand : null) ==
      QuestionRouter.dataTag;

  /// "That's a good question for your GP or pharmacist. Add it to your
  /// list?": the reply to a health question. The app never answers one.
  String cantAnswer() =>
      '${_guided.translate('questions.cant_answer')} '
      '${addOffer()}';

  /// "Add it to your list?": the offer at the end of [cantAnswer], which
  /// the card under the reply answers.
  String addOffer() => _guided.translate('questions.add_offer');

  /// The answer to a question asked next to a question about the user's
  /// journal ("…and can I take ibuprofen with my blood pressure
  /// tablets?"): an answer about the app, the Visit list for "what should
  /// I bring up?", the Patterns tab for "any pattern?", or null when it is
  /// a health question (for the GP or pharmacist).
  Future<String?> otherQuestionAnswer(
    String question,
    String languageCode,
  ) async {
    final a = await answerFor(question, languageCode);
    if (a != null) return a.text;
    if (QuestionRouter.asksWhatToBringUp(question)) {
      return _guided.translate('questions.bring_up');
    }
    if (QuestionRouter.asksForPatterns(question)) {
      return _guided.translate('questions.see_patterns');
    }
    return null;
  }

  /// Whether [reply] offers to add a question to the appointment list
  /// ([cantAnswer], or after "I can't say what it is").
  bool isCantAnswer(String reply) => reply.contains(addOffer());

  /// After "add it to your list?": added (with the point as listed) or
  /// not.
  String addedToList(String point) =>
      _guided.translate('questions.added', args: {'point': point});
  String notAddedToList() => _guided.translate('questions.not_added');

  /// See [GuidedAssistant.alarmNowAnswer].
  String alarmNowAnswer({required bool yes}) =>
      _guided.alarmNowAnswer(yes: yes);

  /// See [GuidedAssistant.alarmNote].
  String alarmNote({required bool dismissed, required String date}) =>
      _guided.alarmNote(dismissed: dismissed, date: date);

  /// See [GuidedAssistant.crisisCheck].
  String crisisCheck() => _guided.crisisCheck();

  /// Whether [reply] says where to get support for low mood.
  bool saysMoodSupport(String reply) => [
    for (final kind in const ['days', 'weeks']) _guided.moodSupport(kind),
  ].any(reply.contains);

  /// See [GuidedAssistant.moodSupport].
  String moodSupport(String kind, {bool parent = false}) =>
      _guided.moodSupport(kind, parent: parent);

  /// "Noted: blood pressure 138/86 (morning). Lower than your last." for
  /// the readings in [text], each on its own line, compared with the last
  /// of their kind in [earlier]; null without any.
  String? readingsNote(
    String text,
    String languageCode, {
    Iterable<Reading> earlier = const [],
  }) =>
      _guided.readingsNote(Readings.find(text), languageCode, earlier: earlier);

  /// Reply when an update was added to an earlier entry.
  String updateReply(FollowUpOutcome outcome, String title) =>
      _guided.updateReply(outcome, title);

  /// Topics named in [text] (no chat model involved): its separate
  /// complaints, then a medicine taken, food or coffee, with the app's most
  /// specific labels in [languageCode].
  ///
  /// The understanding model is not used: a later message in an entry
  /// mostly answers the app ("denk 4 uurtje max"), and it reads such
  /// answers as complaints.
  ///
  /// [context] is what the user wrote earlier in the entry; a question in
  /// [text] names nothing to log.
  Future<List<Topic>> topicsIn(
    String text, {
    String languageCode = 'en',
    String context = '',
  }) async => [
    for (final c in await _finder.find(
      text,
      context: context,
      skipQuestions: context.isNotEmpty,
    ))
      Topic(c.domain, TagLabels.localize(c.tag, languageCode)),
    for (final t in _guide.topicsIn(text))
      if (t.domain == HealthDomain.medication ||
          t.domain == HealthDomain.nutrition)
        Topic(t.domain, TagLabels.localize(t.tag, languageCode)),
  ];

  /// When the keywords find no category, the understanding model may
  /// still recognise one ("voel me als een leeggelopen ballon": tiredness).
  Future<Classification> _withUnderstanding(
    String text,
    Classification local,
  ) async {
    if (local.domain != HealthDomain.general || _understand == null) {
      return local;
    }
    final situation = JournalGuide.byId(await _understand(text));
    if (situation == null) return local;
    final topic = JournalGuide.topicOf(situation);
    return Classification(
      domain: topic.domain,
      tag: topic.tag,
      severity: local.severity,
      symptoms: local.symptoms,
      title: local.title,
    );
  }

  /// Parses a model classification from raw text (cloud replies).
  @visibleForTesting
  static Classification parseClassification(
    String raw, {
    required Classification fallback,
  }) {
    final json = extractJson(raw);
    if (json == null) return fallback;
    return classificationFromJson(json, fallback: fallback);
  }

  /// Builds a classification, keeping local values for missing fields.
  static Classification classificationFromJson(
    Map<String, dynamic> json, {
    required Classification fallback,
  }) {
    final domainId = json['domain']?.toString();
    final domain = domainId == null
        ? fallback.domain
        : HealthDomain.fromId(domainId);
    final rawTag = json['tag']?.toString().trim();
    // Small models sometimes return junk like ":"; keep the local label.
    final tag =
        rawTag != null && RegExp(r'\p{L}{2}', unicode: true).hasMatch(rawTag)
        ? rawTag
        : null;
    final severityRaw = json['severity'];
    // The model rates 1 to 5; the app stores 0 to 10. A number the user
    // typed (the local estimate) wins over the model's guess.
    final fromModel = severityRaw is num
        ? severityRaw.round().clamp(1, 5)
        : int.tryParse('$severityRaw')?.clamp(1, 5);
    final severity =
        fallback.severity ?? (fromModel == null ? null : fromModel * 2);
    final symptoms = (json['symptoms'] is List)
        ? (json['symptoms'] as List)
              .map((s) => s.toString().trim())
              .where((s) => s.isNotEmpty)
              .take(5)
              .toList()
        : fallback.symptoms;
    final rawTitle = json['title']?.toString().trim();
    final title =
        rawTitle != null &&
            RegExp(r'\p{L}{2}', unicode: true).hasMatch(rawTitle)
        ? rawTitle
        : null;

    final others = <Topic>[
      if (json['other_topics'] is List)
        for (final o in json['other_topics'] as List)
          if (o is Map &&
              o['domain'] != null &&
              RegExp(r'\p{L}{2}', unicode: true).hasMatch('${o['tag']}'))
            Topic(
              HealthDomain.fromId('${o['domain']}'),
              shorten('${o['tag']}'.trim(), 40),
            ),
    ];
    return Classification(
      domain: domain,
      others: Classification.cleanOthers(domain, others),
      tag: (tag == null || tag.isEmpty) ? fallback.tag : shorten(tag, 40),
      severity: severity,
      symptoms: symptoms,
      title: (title == null || title.isEmpty)
          ? fallback.title
          : shorten(title, 60),
    );
  }

  static String shorten(String text, int max) =>
      text.length <= max ? text : '${text.substring(0, max - 1)}…';

  // ------------------------------------------------------------------- reply

  Future<AssistantReply> reply({
    required Chat chat,
    required List<Message> history,
    required UserProfile profile,
    required List<RelatedEntry> related,
    required SafetyLevel safety,
    required String languageCode,
    void Function(String partial)? onPartial,
    String? healthContext,
    List<RecentEntry> recent = const [],
    DateTime? now,
    bool vettedAnswers = true,
    bool crisisCheck = false,
    List<Reading> earlierReadings = const [],
    bool useModel = true,
  }) async => (await replyFor(
    ReplyInput(
      chat: chat,
      history: history,
      profile: profile,
      related: related,
      safety: safety,
      languageCode: languageCode,
      onPartial: onPartial,
      healthContext: healthContext,
      recent: recent,
      now: now,
      vettedAnswers: vettedAnswers,
      crisisCheck: crisisCheck,
      earlierReadings: earlierReadings,
      useModel: useModel,
    ),
  )).reply;

  /// The steps of a reply, in order. The first that answers gives the
  /// reply; a "plan" step only works something out for the ones after it.
  late final List<
    ({String name, Future<AssistantReply?> Function(ReplyInput) run})
  >
  _responders = [
    (name: 'urgent', run: _urgent),
    (name: 'earlier_alarm', run: _earlierAlarm),
    (name: 'child', run: _child),
    (name: 'numbness_today', run: _numbnessToday),
    (name: 'back_red_flag', run: _backRedFlag),
    (name: 'rectal_blood', run: _rectalBlood),
    (name: 'off_topic', run: _offTopicReply),
    (name: 'hello', run: _helloReply),
    (name: 'thanks', run: _thanksReply),
    (name: 'good_day', run: _goodDayReply),
    (name: 'diagnosis', run: _diagnosisReply),
    (name: 'plan_guide', run: _planGuide),
    (name: 'guide_urgent', run: _guideUrgent),
    (name: 'cannot_say', run: _cannotSayReply),
    (name: 'app_answer', run: _appAnswer),
    (name: 'unanswered', run: _unanswered),
    (name: 'curated_dutch', run: _curatedDutch),
    (name: 'model', run: _modelReply),
    (name: 'guide', run: _guideReply),
    (name: 'guided', run: _guidedReply),
  ];

  /// The names of the reply steps, in the order they are tried.
  @visibleForTesting
  List<String> get replySteps => [for (final r in _responders) r.name];

  /// The reply to [input], with the name of the step that gave it.
  @visibleForTesting
  Future<({String step, AssistantReply reply})> replyFor(
    ReplyInput input,
  ) async {
    for (final r in _responders) {
      final reply = await r.run(input);
      if (reply != null) {
        return (
          step: r.name,
          reply: _withCareNotes(input, _withCheckIn(input, r.name, reply)),
        );
      }
    }
    throw StateError('No reply step answered');
  }

  /// Steps whose reply is about something else than logging a complaint.
  static const _noCheckIn = {
    'urgent',
    'earlier_alarm',
    'child',
    'numbness_today',
    'back_red_flag',
    'rectal_blood',
    'off_topic',
    'hello',
    'thanks',
    'diagnosis',
    'cannot_say',
    'unanswered',
  };

  /// The first reply of an entry without a complaint yet ("great session
  /// at the gym", "bit of an accident on the rocks") asks what is bothering
  /// them, unless it already asks something: the answer classifies the
  /// entry again (see EntrySettling). In the strategy test
  /// (integration_test/classify_strategies_eval_test.dart, 64 scenarios)
  /// this was nearly all the gain of asking, with a question in a third of
  /// entries instead of all (9.66/10 without a model; with Gemma 9.67, and
  /// 9.47 when the model's own question was kept).
  AssistantReply _withCheckIn(ReplyInput r, String step, AssistantReply reply) {
    final question = checkInFor(r, step);
    if (question == null) return reply;
    var text = reply.text;
    // The fallback's or the model's own question ("when did this start?",
    // "was the floor too cold?") tells nothing about what the entry is:
    // the check-in takes its place.
    if (step == 'guided' || step == 'model') {
      text = [
        for (final paragraph in text.split('\n\n'))
          [
            for (final s in paragraph.split(_sentenceEnd))
              if (!s.trimRight().endsWith('?')) s,
          ].join(' '),
      ].where((p) => p.trim().isNotEmpty).join('\n\n');
    }
    if (text.contains('?')) return reply;
    return AssistantReply(
      [if (text.trim().isNotEmpty) text.trimRight(), question].join('\n\n'),
      location: reply.location,
    );
  }

  /// Notes that go with any reply: after a remark about suicide or
  /// self-harm in the last few days, a gentle check first.
  AssistantReply _withCareNotes(ReplyInput r, AssistantReply reply) {
    if (!r.crisisCheck || r.safety != SafetyLevel.none) return reply;
    return AssistantReply(
      '${_guided.crisisCheck()}\n\n${reply.text}',
      location: reply.location,
    );
  }

  /// The check-in question for the reply of [step] to [r], if one is due.
  /// Not after "how are you doing now?" ([ReplyInput.crisisCheck]), and
  /// not after a good day or what is fine ("feeling lush", "voel me top",
  /// "5 uur aan een stuk geslapen, dat was zalig").
  @visibleForTesting
  String? checkInFor(ReplyInput r, String step) {
    if (_noCheckIn.contains(step) ||
        r.safety != SafetyLevel.none ||
        r.crisisCheck) {
      return null;
    }
    if (GoodDay.feltGood(r.latest.content) ||
        TextUtils.withoutNonComplaints(r.latest.content) !=
            r.latest.content.toLowerCase().replaceAll('’', "'")) {
      return null;
    }
    final own = [
      for (final m in r.history)
        if (m.isByUser) m,
    ];
    if (own.length != 1 || AnswerLibrary.isQuestion(r.latest.content)) {
      return null;
    }
    final chat = r.chat;
    if (!chat.isClassified || chat.domain == HealthDomain.medication) {
      return null;
    }
    // Sore after training: the card under the reply asks whether it is the
    // usual soreness or pain, and a question in the reply would hold it
    // back.
    if (chat.topics.any(TrainingSoreness.isTopic)) return null;
    return chat.topics.any((t) => ComplaintCounts.countsIn(t, r.userText))
        ? null
        : _guided.checkIn();
  }

  /// Guardrail: never speculate about what a symptom "is". Urgent help is
  /// a fixed reply, before any guide or model: a small model can bury
  /// "your local emergency number" or miss it altogether.
  Future<AssistantReply?> _urgent(ReplyInput r) async {
    if (r.safety == SafetyLevel.none) return null;
    if (r.safety == SafetyLevel.emergency) {
      // Numbness around the groin or bladder trouble with back pain: the
      // reason by name, and hospital now.
      if (_safety.backRedFlag(r.latest.content) == 'cauda') {
        return AssistantReply(_guided.backRedFlag('cauda'));
      }
      // "I had chest pain yesterday": the card under it asks whether they
      // have it now; until then, call if they do.
      final what = _safety.unsureAll(_unclearedUserTexts(r));
      if (what != null) return AssistantReply(_guided.unsureAlarm(what));
    }
    // Signs of a stroke that have passed still need the emergency number now.
    final stroke =
        r.safety == SafetyLevel.emergency &&
        _safety.strokeSigns(r.latest.content);
    return AssistantReply(
      [
        _guided.safetyReply(r.safety),
        if (stroke) _guided.strokeNote(),
      ].join(' '),
    );
  }

  /// The user's messages in this entry, without the ones whose alarm they
  /// cleared (AlarmReview), the latest included.
  List<String> _unclearedUserTexts(ReplyInput r) => [
    for (final m in r.history)
      if (m.isByUser && !identical(m, r.latest)) m.content,
    r.latest.content,
  ].skip(AlarmReview.clearedUpTo(r.chat.id)).toList();

  /// An alarm earlier in this entry ("drukkend gevoel op mijn borst ... het
  /// zakt nu, stress toch?"): nothing that could play it down, only the
  /// urgent advice again.
  Future<AssistantReply?> _earlierAlarm(ReplyInput r) async {
    final earlierAlarm = _safety.assessAll(
      [
        for (final m in r.history)
          if (m.isByUser && !identical(m, r.latest)) m.content,
      ],
      // An alarm they said they no longer have, or wasn't an emergency.
      clearedUpTo: AlarmReview.clearedUpTo(r.chat.id),
    );
    if (earlierAlarm == SafetyLevel.none) return null;
    // "Do you have it now?" is still open: asked again, not "call now".
    final what = AlarmReview.pending(r.chat.id)
        ? _safety.unsureAll(_unclearedUserTexts(r))
        : null;
    return AssistantReply(
      [
        if (what != null)
          _guided.unsureAlarm(what)
        else
          _guided.safetyReminder(
            earlierAlarm,
            kind: _safety.reminderKind([
              for (final m in r.history)
                if (m.isByUser &&
                    !identical(m, r.latest) &&
                    _safety.assess(m.content) == SafetyLevel.emergency)
                  m.content,
            ]),
          ),
      ].join('\n\n'),
    );
  }

  /// A child: logged, and their GP or a pharmacist for questions.
  Future<AssistantReply?> _child(ReplyInput r) async {
    if (!_safety.aboutChild(r.userText)) return null;
    return AssistantReply(
      [
        _guided.childReply(urgent: _safety.childNeedsDoctorToday(r.userText)),
        // "Hoeveel paracetamol zetpil mag ze?": never a dose from the app,
        // but who to ask.
        if (_childDose.hasMatch(TextUtils.normalize(r.latest.content)))
          _guided.childDose(),
      ].join('\n\n'),
    );
  }

  /// New numbness or tingling on one side that came and went: a GP today,
  /// and the emergency number if it comes back with weakness, a drooping face or
  /// trouble speaking. Never a scale question or self-care tips. Later
  /// messages in the entry ("no weakness, face fine") get it again, shorter.
  Future<AssistantReply?> _numbnessToday(ReplyInput r) async {
    if (!_safety.numbnessNeedsDoctorToday(r.userText)) return null;
    final first = !_safety.numbnessNeedsDoctorToday(
      [
        for (final m in r.history)
          if (m.isByUser && !identical(m, r.latest)) m.content,
      ].join('\n'),
    );
    return AssistantReply(_guided.numbnessToday(again: !first));
  }

  /// Back pain with a leg that gets weaker (a GP today) or with pain at
  /// night and weight loss (a GP soon), by name. Never self-care tips in
  /// its place. (Numbness around the groin or bladder trouble is urgent:
  /// see [_urgent].)
  Future<AssistantReply?> _backRedFlag(ReplyInput r) async {
    final flag = _safety.backRedFlag(r.userText);
    if (flag == null || flag == 'cauda') return null;
    final before = _safety.backRedFlag(
      [
        for (final m in r.history)
          if (m.isByUser && !identical(m, r.latest)) m.content,
      ].join('\n'),
    );
    return AssistantReply(_guided.backRedFlag(flag, again: before == flag));
  }

  /// Blood when they wipe or in their poo: see a GP, sooner with the
  /// signs that need it today or the emergency number. Never "the advice above still
  /// applies" or a food tip in its place.
  Future<AssistantReply?> _rectalBlood(ReplyInput r) async {
    if (!_safety.rectalBleeding(r.userText)) return null;
    final first = !_safety.rectalBleeding(
      [
        for (final m in r.history)
          if (m.isByUser && !identical(m, r.latest)) m.content,
      ].join('\n'),
    );
    return AssistantReply(_guided.rectalBlood(again: !first));
  }

  /// "Give me a tiramisu recipe": a short answer of its own, not the
  /// entry's advice again or "added to your log".
  Future<AssistantReply?> _offTopicReply(ReplyInput r) async =>
      _offTopic.hasMatch(TextUtils.normalize(r.latest.content)) &&
          _guide.detect(r.latest.content).isEmpty &&
          (await _finder.find(r.latest.content)).isEmpty
      ? AssistantReply(_guided.offTopic())
      : null;

  /// "Hello?"
  Future<AssistantReply?> _helloReply(ReplyInput r) async =>
      _hello.hasMatch(r.plain) ? AssistantReply(_guided.hello()) : null;

  /// "Thanks"
  Future<AssistantReply?> _thanksReply(ReplyInput r) async =>
      _thanks.hasMatch(r.plain) ? AssistantReply(_guided.thanks()) : null;

  /// A good day or a training session, with no complaint and no question:
  /// acknowledged, no advice.
  Future<AssistantReply?> _goodDayReply(ReplyInput r) async {
    final chat = r.chat;
    if (!chat.isClassified ||
        chat.topics.any(ComplaintCounts.isComplaint) ||
        !chat.topics.any(
          (t) =>
              t.domain == HealthDomain.wellbeing ||
              t.domain == HealthDomain.fitness,
        ) ||
        AnswerLibrary.isQuestion(r.latest.content)) {
      return null;
    }
    // "Legs sore from the gym, but feeling good": noted; the card under it asks whether it is the usual soreness.
    if (chat.topics.any(TrainingSoreness.isTopic)) {
      return AssistantReply(
        _guided.soreness(goodDay: chat.hasDomain(HealthDomain.wellbeing)),
      );
    }
    return AssistantReply(
      _guided.goodDay(
        training: chat.hasDomain(HealthDomain.fitness),
        seed: r.history.length,
      ),
    );
  }

  /// "Is it cancer?": the app never says what something is.
  Future<AssistantReply?> _diagnosisReply(ReplyInput r) async {
    final diagnosis = _safety.diagnosisKind(r.latest.content);
    // "Is this a cold?" gets "I can't say what it is" and the list offer.
    if (diagnosis == null || diagnosis == DiagnosisKind.everyday) return null;
    return AssistantReply(
      _guided.diagnosisReply(mental: diagnosis == DiagnosisKind.mental),
    );
  }

  /// Plan: the curated guide decides the direction; a model only words it.
  Future<AssistantReply?> _planGuide(ReplyInput r) async {
    final engine = r.engine = r.useModel ? _engine() : null;
    final at = r.now ?? clock.now();
    // Other entries only ever go to an on-device model (the app has no
    // cloud model; this guard stays in case one is ever added).
    final shareEntries =
        engine == null || engine.location == LlmLocation.device;
    r.earlierToday = [
      if (shareEntries)
        for (final e in r.recent)
          if (at.difference(e.at) < const Duration(hours: 24)) e.text,
    ];
    final turns = [for (final m in r.history) (m.isByUser, m.content)];
    final userText = r.userText;
    // Not for a message that says what is fine ("5 uur aan een stuk
    // geslapen, dat was zalig"): the model reads that as bad sleep.
    final saysWhatIsFine =
        TextUtils.withoutNonComplaints(userText) !=
        userText.toLowerCase().replaceAll('’', "'");
    final understood =
        r.safety == SafetyLevel.none &&
            r.useModel &&
            _understand != null &&
            !saysWhatIsFine &&
            _guide.detect(userText).isEmpty
        ? await _understand(userText)
        : null;
    r.decision = r.safety == SafetyLevel.none
        ? _guide.decide(
            turns: turns,
            earlier: r.earlierToday,
            severity: r.chat.severity,
            understood: understood,
            recent: [for (final e in r.recent) e.text],
            painNotInjury: _painNotInjury(r.chat),
          )
        : null;
    return null;
  }

  /// Safety-critical: "get it checked today" is never left to a model.
  Future<AssistantReply?> _guideUrgent(ReplyInput r) async {
    final decision = r.decision;
    if (decision?.urgentNote == null) return null;
    return AssistantReply(
      _guide.compose(decision!, brief: r.brief),
      location: r.engine?.location,
    );
  }

  /// "Is this a cold?", "is dit migraine?": the app can't say what it is
  /// (naming a likely condition would be an indicative diagnosis). It says
  /// so kindly, points to a pharmacist or GP and offers to put the
  /// question on the appointment list. The entry is logged as usual.
  Future<AssistantReply?> _cannotSayReply(ReplyInput r) async {
    if (_safety.diagnosisKind(r.latest.content) != DiagnosisKind.everyday) {
      return null;
    }
    return AssistantReply(
      [_guided.cannotSay(), addOffer()].join('\n\n'),
      location: r.engine?.location,
    );
  }

  /// A question about the app ("how do I make a report?") gets its answer.
  Future<AssistantReply?> _appAnswer(ReplyInput r) async {
    final answer = r.answer = await answerFor(
      r.latest.content,
      r.languageCode,
      earlierReplies: r.earlierReplies,
    );
    if (answer == null || !r.vettedAnswers) return null;
    // A statement about several things ("can't sleep, worrying, and how
    // do I export?") gets its normal reply first; the answer comes after
    // it, not instead of it.
    if (!AnswerLibrary.isQuestion(r.latest.content) &&
        (await _finder.find(r.latest.content)).length > 1) {
      final rest = (await replyFor(r.withoutVettedAnswers())).reply;
      return AssistantReply(
        '${rest.text}\n\n${answer.text}',
        location: rest.location,
      );
    }
    return AssistantReply(answer.text, location: r.engine?.location);
  }

  /// Whether [text] holds a question for a doctor or pharmacist: a
  /// sentence that asks something ("can I take…", "is that a thing") about
  /// health. "Actually a decent day??" only sounds surprised, and "are you
  /// an actual AI?" or "is that even worth logging?" are about the app.
  Future<bool> isHealthQuestion(String text) async {
    for (final s in AppointmentPreps.sentencesOf(text)) {
      final t = TextUtils.normalize(s.replaceAll("'", ' '));
      if (_aboutAppOrChat.hasMatch(t) || _exclaims.hasMatch(t)) continue;
      if (_asks.hasMatch(t) || _questionStart.hasMatch(t)) return true;
      if (!s.trim().endsWith('?')) continue;
      // "Shld i worry?", "knee still swollen?": a question by its words.
      if (_healthWords.hasMatch(t) ||
          (await _finder.find(
            s,
          )).any((c) => ComplaintCounts.isComplaint(c.topic))) {
        return true;
      }
    }
    return false;
  }

  /// "Wat een dag?!", "what a day??": surprise, not a question.
  static final RegExp _exclaims = RegExp(r'^\s*(wat een|what an?|how good)\b');

  static final RegExp _aboutAppOrChat = RegExp(
    r'\b(are you|r u|you gonna|are u|can you|do you (actually|even|save|'
    r'keep|store|remember)|what do you|does it go|worth logging|worth '
    r'noting|log this|track this|great job|actual ai|a script|a bot|'
    r'chatbot|ben jij|ben je een|kun jij|kan jij|de moeite waard om)\b',
  );

  static final RegExp _asks = RegExp(
    r'(^|\s)(can i|could i|should i|do i|is it|is that|is this|are these|'
    r'what (is|are|could|should)|why (do|does|am|is)|how (long|much|many|'
    r'often)|when should|will it|mag ik|moet ik|kan ik|kun je|is het|is dat|'
    r'is dit|hoe lang|hoeveel|waarom|wanneer moet|wat (is|kan|moet))\b',
  );

  static final RegExp _questionStart = RegExp(
    r'^\s*(can|could|should|is|are|do|does|did|will|would|what|how|why|'
    r'when|which|mag|moet|kan|kun|zou|wat|hoe|waarom|wanneer|welke|is)\b',
  );

  static final RegExp _healthWords = RegExp(
    r'\b(pain|ache|hurt\w*|sore|ibs|period|cramp\w*|blood|bleed\w*|'
    r'ibuprofen|paracetamol|medicine|medication|tablet\w*|pill\w*|dose|'
    r'normal|worry|worried|serious|doctor|gp|physio|pharmacist|symptom\w*|'
    r'pijn|zeer|ongesteld|menstruatie|bloed\w*|medicijn\w*|pil\w*|'
    r'huisarts|fysio\w*|apotheek|klacht\w*|normaal|zorgen)\b',
  );

  /// A health question ("can I take ibuprofen before my shift?", "is that
  /// normal?"): the app never answers it. It is a question for the GP or
  /// pharmacist, and the card under the reply offers to put it on the
  /// appointment list (ChatRepository.listQuestions). In an entry that
  /// also logs a complaint, what was logged is acknowledged first.
  Future<AssistantReply?> _unanswered(ReplyInput r) async {
    if (r.answer != null ||
        r.safety != SafetyLevel.none ||
        !AnswerLibrary.isQuestion(r.latest.content) ||
        !await isHealthQuestion(r.latest.content)) {
      return null;
    }
    final decision = r.decision;
    final noted =
        QuestionRouter.isMedicalQuestionEntry(r.chat) || decision == null
        ? null
        : _guide.compose(decision, brief: r.brief);
    return AssistantReply(
      [?noted, cantAnswer()].join('\n\n'),
      location: r.engine?.location,
    );
  }

  /// The small on-device model's Dutch is clumsy; the curated Dutch text
  /// reads better than its rewording.
  Future<AssistantReply?> _curatedDutch(ReplyInput r) async {
    final decision = r.decision;
    if (decision == null ||
        r.languageCode == 'en' ||
        r.engine?.location != LlmLocation.device) {
      return null;
    }
    return AssistantReply(
      _guide.compose(decision, brief: r.brief),
      location: LlmLocation.device,
    );
  }

  /// The model words the guide's direction; on a model error the next
  /// steps answer.
  Future<AssistantReply?> _modelReply(ReplyInput r) async {
    final engine = r.engine;
    if (engine == null) return null;
    final decision = r.decision;
    try {
      // Device data, other journal entries and the user's name stay on
      // the phone: only an on-device model gets them (there is no cloud
      // model; the check guards against one ever being added).
      final onDevice = engine.location == LlmLocation.device;
      final text = await engine.chat(
        system: buildSystemPrompt(
          chat: r.chat,
          profile: onDevice ? r.profile : r.profile.copyWith(name: ''),
          related: onDevice ? r.related : const [],
          safety: r.safety,
          languageCode: r.languageCode,
          healthContext: onDevice ? r.healthContext : null,
          recent: onDevice ? r.recent : const [],
          plan: ConversationPlanner.plan([
            for (final m in r.history) (m.isByUser, m.content),
          ], hasEarlierContext: onDevice && r.earlierToday.isNotEmpty),
          guide: decision,
          now: r.now,
        ),
        history: [
          for (final m in r.history)
            LlmTurn(isUser: m.isByUser, text: ReplyFold.plain(m.content)),
        ],
        maxOutputTokens: 220,
        onPartial: r.onPartial,
      );
      // When to see a GP is added word for word, so the model can never
      // change it.
      final notes = [?decision?.urgentNote, ?decision?.gpNote];
      final own = onlyNamedParts(
        dropNamedConditions(
          dropMedicineAdvice(dropSuggestions(text)),
          said: [
            for (final m in r.history)
              if (m.isByUser) m.content,
          ].join('\n'),
          registered: _registeredConditions(),
        ),
        r.userText,
      ).trim();
      // Nothing left once a diagnosis is taken out: the guide answers.
      if (own.isEmpty) return null;
      return AssistantReply(
        [own, if (notes.isNotEmpty) notes.join(' ')].join('\n\n'),
        location: engine.location,
      );
    } on LlmException catch (e) {
      debugPrint('Falling back to guided assistant: $e');
      return null;
    }
  }

  static final _getHelp = RegExp(
    r'\b(gp|111|999|112|pharmacist|doctor|physio|huisarts|apotheker|'
    r'fysiotherapeut|huisartsenpost|spoedeisende|a ?& ?e)\b',
    caseSensitive: false,
  );

  /// [text] without the sentences about a part of the body the user never
  /// named in [said] ("spanning in je rug" in a reply about a wrist). A
  /// sentence that says when to get help stays.
  @visibleForTesting
  static String onlyNamedParts(String text, String said) {
    final named = LocalClassifier.bodyPartsIn(said);
    return [
      for (final paragraph in text.split('\n\n'))
        [
          for (final s in paragraph.split(_sentenceEnd))
            if (_getHelp.hasMatch(s) ||
                LocalClassifier.bodyPartsIn(s).every(named.contains))
              s,
        ].join(' '),
    ].where((p) => p.trim().isNotEmpty).join('\n\n');
  }

  /// The curated guide's reply, without a model.
  Future<AssistantReply?> _guideReply(ReplyInput r) async {
    final decision = r.decision;
    if (decision == null) return null;
    final composed = _guide.compose(decision, brief: r.brief);
    // Word for word what was already said in this entry: not again.
    if (r.history.any((m) => !m.isByUser && m.content.startsWith(composed))) {
      return AssistantReply(_guided.sameAdvice());
    }
    return AssistantReply(composed);
  }

  /// The offline guided assistant always has something to say.
  Future<AssistantReply?> _guidedReply(ReplyInput r) async => AssistantReply(
    _guided.reply(
      domain: r.chat.domain,
      previousReplies: r.earlierReplies,
      userText: r.userText,
      safety: r.safety,
      name: r.profile.name,
    ),
  );

  /// Logged as pain and not as an injury (a swollen joint with arthritis).
  static bool _painNotInjury(Chat chat) =>
      chat.topics.any((t) => t.domain == HealthDomain.pain) &&
      !chat.topics.any((t) => t.domain == HealthDomain.injury);

  static List<String> _registeredConditions() {
    try {
      return Conditions.all;
    } catch (_) {
      // No database (tests of the reply alone).
      return const [];
    }
  }

  /// A greeting or a ping, and nothing else.
  static final RegExp _hello = RegExp(
    r"^\s*(hello|hi|hey|hiya|hallo|hoi|hai|goedemorgen|good morning|"
    r"anyone there|are you there|you there|ben je (daar|er)|is daar iemand|"
    r"\?+)[\s?!.]*$",
  );

  /// Thanks or an ok, and nothing else.
  static final RegExp _thanks = RegExp(
    r"^\s*(thanks?( you)?( so much)?|thx|cheers|ta|ok(ay)?|okido|oke|"
    r"bedankt|dank( je| u)?( wel)?|dankjewel|top|prima|great|cool)[\s!.]*$",
  );

  /// Requests for something that is not health: a recipe, the weather, a
  /// joke, homework.
  ///
  /// Only an actual request ("give me a tiramisu recipe", "schrijf een
  /// gedicht"): "is it the damp weather?" or "wel weer koffie" (weer is
  /// "again") are about health.
  static final RegExp _offTopic = RegExp(
    r"\b(give|tell|send|show|write|make|find|need|want) (me |us )?"
    r"(a |an |some |the )?(\w+ )?"
    r"(recipe|joke|poem|story|essay|code|song|translation)s?\b|"
    r"\b(geef|vertel|stuur|schrijf|maak|zoek) (me |mij |ons )?"
    r"(een |wat |het )?(\w+ )?"
    r"(recept|grap(je)?|gedicht|verhaal|opstel|code|liedje)\b|"
    r"\b(weather forecast|weerbericht|capital of|hoofdstad van|"
    r"help (me )?with (my )?homework|huiswerk)\b",
  );

  static final RegExp _medicineWords = RegExp(
    r'\b(paracetamol|acetaminophen|ibuprofen|naproxen|aspirin|codeine|'
    r'painkillers?|pain ?relief|anti-?inflammator(y|ies)|nsaids?|'
    r'medicines?|medication|tablets?|pills?|doses?|dosage|'
    r'pijnstillers?|ontstekingsremmers?|medicijnen?|medicatie|tabletten?|'
    r'pillen|dosering)\b',
    caseSensitive: false,
  );
  static final RegExp _sentenceEnd = RegExp(r'(?<=[.!?])\s+');

  /// Conditions and illnesses a reply must not name unless the user did.
  static final RegExp _namedCondition = RegExp(
    r"\b(common cold|a cold|the cold|your cold|colds|(a |the )?flu|influenza|"
    r"covid\w*|corona\w*|migraines?|tension headaches?|sprain\w*|"
    r"pulled muscle|fractur\w*|broken bone|doms|pots|postural|hypotension|"
    r"low blood pressure|high blood pressure|hypertension|tachycardia|"
    r"diabet\w*|hypo(glyc\w*)?|hyperglyc\w*|liver disease|cirrhosis|"
    r"hepatitis|jaundice|concussion|sinusitis|sinus infection|strep|"
    r"tonsil+itis|tendinitis|tendonitis|shin splints|sciatica|trapped nerve|"
    r"slipped disc|arthritis|gout|ibs|reflux|heartburn|indigestion|"
    r"gastro\w*|food poisoning|stomach bug|tummy bug|norovirus|hay ?fever|"
    r"allerg\w*|eczema|conjunctivitis|anaemia|anemia|iron deficiency|"
    r"dehydration|heat exhaustion|uti|cystitis|bronchitis|chest infection|"
    r"ear infection|infection|virus|viral|panic attacks?|burn ?out|"
    r"depression|anxiety disorder|menopause|perimenopause|"
    r"griep\w*|verkoudheid|verkouden|verstuik\w*|hersenschudding|"
    r"suikerziekte|leverziekte|ontsteking|\w+ontsteking|hooikoorts|"
    r"buikgriep|voedselvergiftiging|spanningshoofdpijn|uitdroging|"
    r"paniekaanval\w*|maagzuur|ischias|zweepslag|lage bloeddruk|"
    r"hoge bloeddruk|bloedarmoede|ijzertekort|infectie|allergie\w*|"
    r"depressie|overgang)\b",
    caseSensitive: false,
  );

  /// A guess, a verdict or a cause: "sounds like", "probably", "you have",
  /// "this is", "caused by", "klinkt als", "je hebt", "komt door".
  static final RegExp _verdict = RegExp(
    r"\b(sounds? like|could|might|may|possibly|perhaps|maybe|looks? like|"
    r"seems?( like)?|likely|probably|can be|often|sometimes|usually|"
    r"you (probably |likely |may |might |could )?have|you['’]ve got|"
    r"you(['’]re| are) (getting|coming down with)|it['’]s|it is|this is|"
    r"that['’]s|thats|that is|consistent with|typical|points? to|suggests?|"
    r"caused by|due to|because of|from (your|the|a|an)|part of|sign of|"
    r"symptoms? of|brought on by|down to|"
    r"klinkt als|lijkt( op)?|zou( kunnen)?|kan zijn|kunnen|misschien|"
    r"mogelijk|waarschijnlijk|soms|vaak|meestal|je hebt|het is|dit is|"
    r"dat is|wijst op|past bij|komt (door|van)|door je|deel van|"
    r"teken van|veroorzaakt)\b",
    caseSensitive: false,
  );

  /// What a symptom is caused by, without naming a condition: "your
  /// headache is probably from the poor sleep", "dit komt door stress".
  static final RegExp _causal = RegExp(
    r"\b(caused by|due to|brought on by|triggered by|down to (the|your)|"
    r"(is|are|was|were|be) (probably |likely |most likely |possibly )?"
    r"(from|because of|related to|linked to)|a sign of|a symptom of|"
    r"is causing|causes your|komt (waarschijnlijk |vast |misschien )?"
    r"(door|van)|veroorzaakt|een teken van|een symptoom van|"
    r"een gevolg van)\b",
    caseSensitive: false,
  );

  /// A warning sign with where to go ("If you get a high fever or it turns
  /// into a chest infection, see your GP"): conditional, not a verdict.
  static final RegExp _conditional = RegExp(
    r"\b(if|should|als|mocht|bij)\b",
    caseSensitive: false,
  );
  static final RegExp _care = RegExp(
    r"\b(gp|doctor|111|999|112|a&e|pharmacist|huisarts\w*|arts|"
    r"apothe\w*|spoedpost|emergency)\b",
    caseSensitive: false,
  );

  /// Saying what it is out loud: "it's a migraine", "je hebt griep".
  static final RegExp _direct = RegExp(
    r"\b(sounds? like|looks? like|seems?|you (probably |likely )?have|"
    r"you['’]ve got|it['’]s|this is|klinkt als|lijkt op|je hebt|het is|dit is)\b",
    caseSensitive: false,
  );

  /// The app never names a condition the user might have, not even as a
  /// guess ("sounds like a cold" is an indicative diagnosis), never says
  /// what a symptom is caused by and never ranks possibilities. A sentence
  /// of the model's is left out when it
  /// - names a condition the user didn't write ([said]), or a registered
  ///   long-term condition of theirs ([registered]);
  /// - names any condition, even their own word, as a guess or verdict
  ///   ("sounds like your cold", "could be part of your POTS");
  /// - says what caused a complaint ("probably from the poor sleep").
  /// A warning sign with where to go ("if it turns into a chest infection,
  /// see your GP") stays. The user's own word said back plainly ("rest up
  /// while the flu runs its course") stays too.
  @visibleForTesting
  static String dropNamedConditions(
    String text, {
    required String said,
    List<String> registered = const [],
  }) {
    final words = said.toLowerCase();
    bool names(String sentence, String term) {
      final t = term.toLowerCase().trim();
      return t.length >= 3 && sentence.toLowerCase().contains(t);
    }

    bool drop(String sentence) {
      final named = [
        for (final m in _namedCondition.allMatches(sentence))
          m.group(0)!.toLowerCase().replaceFirst(RegExp(r'^(a|the|your) '), ''),
        for (final c in registered)
          if (names(sentence, c)) c.toLowerCase().trim(),
      ];
      final warning =
          _conditional.hasMatch(sentence) &&
          _care.hasMatch(sentence) &&
          !_direct.hasMatch(sentence);
      if (warning) return false;
      if (named.isEmpty) return _causal.hasMatch(sentence);
      if (_verdict.hasMatch(sentence)) return true;
      return named.any((n) => !words.contains(n));
    }

    return [
      for (final paragraph in text.split('\n\n'))
        [
          for (final sentence in paragraph.split(_sentenceEnd))
            if (!drop(sentence)) sentence,
        ].join(' '),
    ].where((p) => p.trim().isNotEmpty).join('\n\n');
  }

  /// Medicine advice comes only from the checked notes the app adds word
  /// for word. Models still slip in "take ibuprofen as needed" or repeat a
  /// note, so sentences about medicines are left out of what they write.
  @visibleForTesting
  static String dropMedicineAdvice(String text) {
    final kept = text
        .split('\n')
        .map(
          (line) => line
              .split(_sentenceEnd)
              .where((s) => !_medicineWords.hasMatch(s))
              .join(' '),
        )
        .where((line) => line.trim().isNotEmpty)
        .join('\n');
    // Keep the original when nothing else is left.
    return kept.trim().isEmpty ? text : kept;
  }

  /// A period summary that was cut off or got stuck repeating itself is
  /// worse than the app's own summary.
  @visibleForTesting
  static bool usableSummary(String text) {
    final t = text.trim();
    // A sentence may end on its fact numbers: "on 5 days [2]".
    if (t.length < 40 || !RegExp(r'[.!?\]]["”)]?$').hasMatch(t)) return false;
    final sentences = t
        .split(_sentenceEnd)
        .map((s) => s.trim().toLowerCase())
        .where((s) => s.isNotEmpty)
        .toList();
    return sentences.toSet().length == sentences.length;
  }

  /// "Have you tried…", "you could try…", "probeer…": a suggestion of
  /// something to do about a complaint.
  static final RegExp _suggestion = RegExp(
    r'\b(have you (tried|considered|thought about)|did you try|you could try|'
    r'you might try|try to|try (some|a|an|drinking|taking|resting|using)|'
    r'it (may|might|can|could) help to|consider (taking|using|trying)|'
    r'heb je (al )?(geprobeerd|overwogen)|je kunt proberen|probeer|'
    r'het kan helpen (om )?)\b',
    caseSensitive: false,
  );

  /// The app gives no advice: a model's suggestions of what to do ("Have
  /// you tried drinking warm fluids?", "you could try a cold pack") are
  /// left out. When to get help stays.
  @visibleForTesting
  static String dropSuggestions(String text) => [
    for (final paragraph in text.split('\n\n'))
      [
        for (final sentence in paragraph.split(_sentenceEnd))
          if (_getHelp.hasMatch(sentence) || !_suggestion.hasMatch(sentence))
            sentence,
      ].join(' '),
  ].where((p) => p.trim().isNotEmpty).join('\n\n');

  /// "earlier today at 08:12", "yesterday at 21:30", "on Monday at 14:05".
  @visibleForTesting
  static String when(DateTime at, DateTime now) {
    final time = DateFormat('HH:mm').format(at);
    // Calendar days: a clock change has no 23- or 25-hour day.
    final days = Days.between(at, now);
    if (days == 0) return 'earlier today at $time';
    if (days == 1) return 'yesterday at $time';
    return 'on ${DateFormat('EEEE').format(at)} at $time';
  }

  @visibleForTesting
  static String buildSystemPrompt({
    required Chat chat,
    required UserProfile profile,
    required List<RelatedEntry> related,
    required SafetyLevel safety,
    required String languageCode,
    String? healthContext,
    List<RecentEntry> recent = const [],
    ConversationPlan plan = const ConversationPlan(ReplyMove.askOrAdvise, []),
    GuideDecision? guide,
    DateTime? now,
  }) {
    final at = now ?? clock.now();
    final b = StringBuffer()
      ..writeln(
        'You are Telltale, a warm companion inside the user\'s personal '
        'health journal. You help them write down what happened, so they '
        'can show their GP or physio. Be natural, specific to what they '
        'said, and brief (1 to 3 sentences, under 60 words). Never use '
        'lists or headings. Do not start with "I understand". You never '
        'give treatment or self-care advice: no tips, exercises, remedies '
        'or medicines, and never "have you tried…".',
      )
      ..writeln(profile.tone.instruction)
      ..writeln(
        profile.tone == AiTone.direct
            ? 'Direct style: no sympathy phrases, greetings or names; at most '
                  'two short sentences.'
            : '',
      )
      ..writeln(
        'You are not a doctor and cannot diagnose. Never name a condition or '
        'illness the user might have, not even as a guess or with a hedge: '
        'no "sounds like a cold", "could be a migraine", "probably a '
        'sprain", "klinkt als griep". Never say what a symptom is, what it '
        'means or what it is caused by, and never say one complaint comes '
        'from another. Never list or rank possible causes or conditions. '
        'Instead, say back what they logged in their own words, for '
        'example: "A blocked nose, sore throat and a cough since Tuesday, '
        'noted." Always keep warning signs: say which symptoms mean they '
        'are worth checking with a GP or an out-of-hours doctor, or can need '
        'urgent care through their local emergency number. Never give a '
        'phone number. '
        'If they ask what it is ("is this a cold?") or what to do about it, '
        'say kindly that you can\'t tell them, and that their GP or a '
        'pharmacist can. Never suggest or mention medicines or doses. When '
        'something is severe, unusual or not settling, say their GP (or a '
        'physio for muscles and joints) can help.',
      );

    if (profile.name.isNotEmpty) {
      b.writeln("The user's name is ${profile.name}. Use it rarely.");
    }
    if (profile.reasons.isNotEmpty) {
      b.writeln(
        'They use this journal to: '
        '${profile.reasons.map((r) => r.id.replaceAll('_', ' ')).join(', ')}.',
      );
    }

    if (chat.isClassified) {
      b.writeln(
        'This entry is classified as ${chat.domain.id}: ${chat.tag ?? ''}. '
        'That label is only for the journal: never tell them they have it.',
      );
    }
    if (recent.isNotEmpty) {
      b.writeln('What they logged recently (oldest first):');
      for (final r in recent.reversed) {
        b.writeln(
          '- ${when(r.at, at)}: "${r.text}"'
          '${r.tag != null ? ' (${r.tag})' : ''}',
        );
      }
      b.writeln(
        'Treat these as one ongoing story. If the new message fits what they '
        'said before (for example the same blocked nose), take it into '
        'account and do not ask about things they already told you there. '
        'Never say that one complaint is caused by another.',
      );
    }
    if (related.isNotEmpty) {
      final format = DateFormat('d MMM yyyy');
      b.writeln('Similar older entries (mention a pattern only if useful):');
      for (final r in related) {
        b.writeln(
          '- ${format.format(r.chat.createdAt)}: ${r.chat.title}'
          '${r.chat.tag != null ? ' (${r.chat.tag})' : ''}',
        );
      }
    }
    if (healthContext != null && healthContext.trim().isNotEmpty) {
      b
        ..writeln(healthContext.trim())
        ..writeln(
          'Mention device data only when it clearly relates to what they '
          'describe, in a few words.',
        );
    }

    if (safety == SafetyLevel.emergency) {
      b.writeln(
        'IMPORTANT: the user may be describing a medical emergency. Start by '
        'saying calmly that this can need urgent care and that, if it is '
        'happening now, their local emergency number is the quickest way to '
        'get help. Never give a phone number: it depends on where they are.',
      );
    } else if (safety == SafetyLevel.crisis) {
      b.writeln(
        'IMPORTANT: the user may be in emotional crisis. Respond with '
        'compassion, encourage them to reach out now to a crisis line '
        'in their country or their local emergency number, and to someone '
        'they trust. Never give a phone number: it depends on where they are.',
      );
    } else if (guide != null) {
      b.writeln(switch (guide.step) {
        GuideStep.ask =>
          'Your reply: one short, warm sentence reacting to what they said '
              '(like "${guide.ack}"), then ask this question in your own '
              'words: "${guide.question}" Nothing else, no advice.',
        GuideStep.advise =>
          'Your reply: no questions. '
              '${guide.link != null ? 'Start with this sentence: "${guide.link}" ' : 'Start with one short sentence reacting to what they said, in their own words. '}'
              'Nothing else: no advice and no tips; the app adds when to see '
              'a GP itself.',
        GuideStep.followUp =>
          'Your reply: acknowledge what they added in one short, natural '
              'sentence. No questions and no advice.',
      });
    } else {
      b.writeln(switch (plan.move) {
        ReplyMove.ask =>
          'Your reply: one short, warm sentence reacting to what they said, '
              'then ONE specific question that builds on their words and '
              'offers concrete options, for example after "I slept badly": '
              '"Was it broken sleep, waking up a lot, or did you sleep '
              'through but still wake up tired?" No advice.',
        ReplyMove.askOrAdvise =>
          'Your reply: react to what they said in one short sentence, '
              'and ask ONE specific question that builds on their words and '
              'offers concrete options only when an important detail for '
              'their journal is unclear, for example after "I slept badly": '
              '"Was it broken sleep, waking up a lot, or did you sleep '
              'through but still wake up tired?" No advice.',
        ReplyMove.advise =>
          'Your reply: do NOT ask any questions. Say back in one or two '
              'sentences what they told you (including earlier entries), for '
              'example: "Still tired, with the blocked nose and sore throat '
              'from this morning; noted." No advice or tips. If they asked '
              'what to do, say their GP or a pharmacist can help.',
        ReplyMove.followUp =>
          'Your reply: you already replied in this entry. Acknowledge '
              'their new message naturally in one or two sentences. No '
              'questions and no advice.',
      });
      if (plan.askedQuestions.isNotEmpty) {
        b.writeln('You already asked these, never ask them again:');
        for (final q in plan.askedQuestions) {
          b.writeln('- $q');
        }
      }
    }
    b.writeln('Reply in ${languageCode == 'nl' ? 'Dutch' : 'English'}.');
    return b.toString();
  }

  // --------------------------------------------------------------- summarize

  /// 1-2 sentence summary for reports.
  Future<String> summarize({
    required Chat chat,
    required List<Message> history,
    required String languageCode,
  }) async {
    final fallback = localSummary(history);
    final engine = _engine();
    // Only an on-device model writes it; otherwise the summary is built by
    // the app's own rules. (There is no cloud model.)
    if (engine == null ||
        engine.location != LlmLocation.device ||
        history.isEmpty) {
      return fallback;
    }
    try {
      return await engine.chat(
        system:
            'Summarise the health journal conversation the user gives you in '
            'at most two factual sentences, in the third person, suitable '
            'for a clinician. Include onset, severity and triggers if '
            'mentioned. No advice. Write in '
            '${languageCode == 'nl' ? 'Dutch' : 'English'}.',
        history: [
          LlmTurn(
            isUser: true,
            text: history
                .map(
                  (m) =>
                      '${m.isByUser ? 'User' : 'Assistant'}: '
                      '${ReplyFold.plain(m.content)}',
                )
                .join('\n'),
          ),
        ],
        maxOutputTokens: 140,
      );
    } on LlmException {
      return fallback;
    }
  }

  /// Whether the period summary can be written by the on-device model
  /// (other entries never go to anything but an on-device model).
  bool get canSummarizePeriod => _writingHelp()?.location == LlmLocation.device;

  /// Runs [ask] with [digest]; when the model says it does not fit its
  /// context window, again with shorter ones from [shorter] (each about 60%
  /// of the one before), up to three times.
  static Future<T> _fitting<T>(
    String digest,
    String Function(int maxChars)? shorter,
    Future<T> Function(String digest) ask,
  ) async {
    var current = digest;
    for (var attempt = 0; ; attempt++) {
      try {
        return await ask(current);
      } on LlmException catch (e) {
        if (shorter == null || attempt >= 3 || !tooLong(e)) rethrow;
        final next = shorter((current.length * 0.6).round());
        if (next.length >= current.length) rethrow;
        debugPrint('Input too long for the model; ${next.length} characters');
        current = next;
      }
    }
  }

  /// Whether [e] says the input did not fit the model's context window.
  @visibleForTesting
  static bool tooLong(LlmException e) => RegExp(
    r'context|too long|exceed|resource_exhausted',
    caseSensitive: false,
  ).hasMatch(e.toString());

  /// One paragraph about a whole period for the doctor report, written by
  /// the on-device model from [digest]. Returns null when no on-device
  /// model is available or it fails.
  ///
  /// [shorter] gives the digest in at most that many characters: used when
  /// the model says [digest] does not fit.
  Future<String?> summarizePeriod({
    required String digest,
    required String languageCode,
    String Function(int maxChars)? shorter,
  }) async {
    final engine = _writingHelp();
    if (engine == null || engine.location != LlmLocation.device) return null;
    try {
      final text = await _fitting(
        digest,
        shorter,
        (digest) => engine.chat(
          system:
              'You write the summary section of a patient\'s journal report '
              'for their GP from the numbered facts the user gives you, and '
              'nothing else. Write 2 to 5 short sentences in the third '
              'person ("They…"). End every sentence with the numbers of the '
              'facts it uses in square brackets, like [1] or [2, 3]. Copy '
              'numbers, dates, complaints and medicines exactly as the facts '
              'give them. Say only what was written and counted: no causes, '
              'no links between things, no diagnosis and no advice. Write in '
              '${languageCode == 'nl' ? 'Dutch' : 'English'}.',
          history: [LlmTurn(isUser: true, text: digest)],
          maxOutputTokens: 260,
        ),
      );
      final clean = AiOutput.localize(
        text.trim(),
        languageCode: languageCode,
        known: AiOutput.datesIn(digest),
      );
      if (!usableSummary(clean)) {
        debugPrint('Period summary was cut off or repetitive; using local.');
        return null;
      }
      return clean;
    } on LlmException catch (e) {
      debugPrint('Period summary fell back to the local one: $e');
      return null;
    }
  }

  /// A line that names a cause, a condition or a diagnosis: left out of
  /// a pattern answer ("you probably have IBS", "coffee causes your
  /// headaches", "dit wijst op migraine").
  /// Plain counts stay: "You have mentioned coffee 4 times", "Je hebt 4
  /// keer koffie genoemd bij hoofdpijn."
  static final RegExp _diagnosis = RegExp(
    r'\b(you have(?! (\d|logged|mentioned|noted|written|recorded|had|been|'
    r'felt|slept|reported|described|named|tracked|rated|not|no)\b)|'
    r'you (probably|likely|may|might|could) have|you suffer from|'
    r'diagnos\w*|indicates? (that )?you|consistent with|'
    r'(a )?sign of|symptoms? of (a |an )?\w+ (disease|disorder|syndrome|'
    r'condition|deficiency)|typical of|suggests? (that )?(you|it is)|'
    r'caus(es|ed by|ing) (your|the|these)|is causing|triggers? your|'
    r'je hebt (waarschijnlijk|mogelijk|misschien)|wijst op|past bij|'
    r'teken van|veroorzaakt|komt door|lijdt aan)\b',
    caseSensitive: false,
  );

  /// The model's answer as separate lines: bullets stripped, repeats,
  /// cut-off lines and lines that read as a diagnosis left out.
  /// Dates and numbers are written for [languageCode] ([AiOutput]); [dates]
  /// are the days of the digest.
  @visibleForTesting
  static List<String> patternLines(
    String text, {
    String languageCode = 'en',
    Set<DateTime> dates = const {},
  }) {
    final seen = <String>{};
    final out = <String>[];
    final cleaned = AiOutput.withNextTimeLabel(
      text
          .split('\n')
          .map(
            (raw) => raw
                .trim()
                .replaceFirst(RegExp(r'^([-*•]|\d+[.)])\s*'), '')
                .replaceAll('**', '')
                .trim(),
          )
          .where((line) => line.isNotEmpty)
          .toList(),
      languageCode,
    );
    for (final raw in cleaned) {
      final line = AiOutput.localize(
        raw,
        languageCode: languageCode,
        known: dates,
      );
      if (line.length < 12) continue;
      if (!RegExp(r'[.!?:)"”]$').hasMatch(line)) continue;
      if (_diagnosis.hasMatch(line)) continue;
      if (!seen.add(line.toLowerCase())) continue;
      out.add(line);
      if (out.length == 7) break;
    }
    return out;
  }

  /// Summary built from the user's own words, without the follow-up notes
  /// the app wrote ([PeriodFacts.isNote]).
  static String localSummary(List<Message> history) {
    final userText = PeriodFacts.ownMessages(history)
        .map((m) => m.content.trim())
        .where((t) => t.isNotEmpty)
        .map((t) => t.endsWith('.') ? t : '$t.')
        .join(' ');
    if (userText.length <= 280) return userText;
    final cut = userText.lastIndexOf(' ', 277);
    return '${userText.substring(0, cut > 0 ? cut : 277)}…';
  }

  /// Title for an entry when nothing better is known.
  static String fallbackTitle(String firstMessage) =>
      TextUtils.shortTitle(firstMessage);
}
