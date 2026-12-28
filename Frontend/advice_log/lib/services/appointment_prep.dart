import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_finder.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/question_context.dart';
import 'package:advice_log/services/question_router.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:advice_log/services/symptom_log.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:advice_log/services/translator.dart';
import 'package:clock/clock.dart';
import 'package:intl/intl.dart';

/// Where a point came from.
enum PrepKind { alarm, complaint, reading, medicine, question, own }

/// One thing to raise at the appointment, in the user's own words or
/// counted from their entries. Never a diagnosis.
class PrepPoint {
  const PrepPoint({
    required this.id,
    required this.text,
    required this.kind,
    this.top = false,
  });

  final String id;
  final String text;
  final PrepKind kind;

  /// One of the most important points, shown before "Show all": urgent
  /// advice, the user's own questions, a complaint that came back or got
  /// worse.
  final bool top;

  PrepPoint withText(String t) =>
      PrepPoint(id: id, text: t, kind: kind, top: top);

  Map<String, dynamic> toJson() => {
    'id': id,
    't': text,
    'k': kind.name,
    if (top) 'top': true,
  };

  static PrepPoint? fromJson(Object? j) {
    if (j is! Map) return null;
    final text = j['t'];
    if (text is! String || text.trim().isEmpty) return null;
    return PrepPoint(
      id: '${j['id'] ?? text.hashCode}',
      text: text,
      kind: PrepKind.values.firstWhere(
        (k) => k.name == j['k'],
        orElse: () => PrepKind.own,
      ),
      top: j['top'] == true,
    );
  }
}

/// The list for the next appointment: what to raise, since when, and
/// whether it goes at the top of the doctor report.
class AppointmentPrep {
  const AppointmentPrep({
    required this.since,
    required this.points,
    this.appointment,
    this.inReport = true,
  });

  /// Entries from this day on are counted ("since my last appointment").
  final DateTime since;

  /// The appointment's day, if the user set it.
  final DateTime? appointment;
  final List<PrepPoint> points;
  final bool inReport;

  AppointmentPrep copyWith({
    DateTime? since,
    DateTime? Function()? appointment,
    List<PrepPoint>? points,
    bool? inReport,
  }) => AppointmentPrep(
    since: since ?? this.since,
    appointment: appointment == null ? this.appointment : appointment(),
    points: points ?? this.points,
    inReport: inReport ?? this.inReport,
  );

  Map<String, dynamic> toJson() => {
    'since': since.toIso8601String(),
    'appointment': appointment?.toIso8601String(),
    'points': [for (final p in points) p.toJson()],
    'inReport': inReport,
  };

  static AppointmentPrep? fromJson(Object? j) {
    if (j is! Map) return null;
    final since = DateTime.tryParse('${j['since']}');
    if (since == null) return null;
    final points = j['points'];
    return AppointmentPrep(
      since: since,
      appointment: DateTime.tryParse('${j['appointment']}'),
      points: [
        if (points is List)
          for (final p in points) ?PrepPoint.fromJson(p),
      ],
      inReport: j['inReport'] != false,
    );
  }
}

/// What the user said in an entry and what the app answered, message by
/// message: a question the app already answered drops off the list.
typedef PrepExchange = ({String said, String reply});

/// Builds and keeps the appointment list, on the phone only (encrypted
/// settings, in the backup, gone with "delete my health data").
///
/// A GP visit is ten minutes, so the list is short and ordered by what
/// matters most ([suggest]); the first [shownCount] points show, the rest
/// stay under "Show all". Points are what the user wrote and what the app
/// counted, never a diagnosis. Question ideas are only added when tapped.
class AppointmentPreps {
  AppointmentPreps._();

  static const String key = 'appointmentPrep';
  static const String lastKey = 'lastAppointment';

  /// The default when no appointment was marked yet.
  static const int defaultDays = 30;

  static int _seq = 0;
  static String newId() => '${clock.now().microsecondsSinceEpoch}-${_seq++}';

  /// Messages with a question the user chose not to put on the list
  /// ("Add it to your list?" → No): the list doesn't suggest them either.
  static const String notListedKey = 'questionsNotListed';

  static List<String> get notListed => [
    for (final q in Database.getSetting<List>(notListedKey) ?? const []) '$q',
  ];

  static Future<void> notList(String message) =>
      Database.setSetting(notListedKey, [...notListed, message]);

  static AppointmentPrep? load() =>
      AppointmentPrep.fromJson(Database.getSetting<Map>(key));

  static Future<void> save(AppointmentPrep prep) =>
      Database.setSetting(key, prep.toJson());

  /// The day of the last appointment the user marked done.
  static DateTime? get lastAppointment =>
      DateTime.tryParse('${Database.getSetting<String>(lastKey)}');

  /// Where a new list starts: the last appointment, or 30 days back, but
  /// never before the first entry ([firstEntry]): "Since 6 Nov" read odd
  /// for a journal started on 29 Nov. Insights and the report count the
  /// same 30 days, so the first dates agree.
  static DateTime defaultSince({DateTime? firstEntry}) {
    final last = lastAppointment;
    if (last != null) return last;
    final now = clock.now();
    final back = DateTime(now.year, now.month, now.day - (defaultDays - 1));
    if (firstEntry == null) return back;
    final first = DateTime(firstEntry.year, firstEntry.month, firstEntry.day);
    return first.isAfter(back) ? first : back;
  }

  /// Marks the appointment done today: the next list starts from here.
  static Future<void> done() async {
    final now = clock.now();
    await Database.setSetting(
      lastKey,
      DateTime(now.year, now.month, now.day).toIso8601String(),
    );
    await Database.setSetting(key, null);
  }

  /// Ideas for questions, added only when tapped (`prep.q_*`).
  static const List<String> questionIdeas = [
    'q_cause',
    'q_sooner',
    'q_medicines',
    'q_tests',
    'q_next',
  ];

  /// Shown before "Show all": the important points, at least 3, at most 5.
  static const int minShown = 3;
  static const int maxShown = 5;

  /// Most complaints and questions suggested in all.
  static const int maxComplaints = 10;
  static const int maxQuestions = 5;

  /// How many of [points] show before "Show all": the important ones (and
  /// the user's own), between [minShown] and [maxShown].
  static int shownCount(List<PrepPoint> points) {
    final important = points
        .where((p) => p.top || p.kind == PrepKind.own)
        .length;
    final n = important.clamp(minShown, maxShown);
    return n > points.length ? points.length : n;
  }

  /// The points shown before "Show all" (also in the large-text view and
  /// at the top of the report).
  static List<PrepPoint> shown(List<PrepPoint> points) =>
      points.take(shownCount(points)).toList();

  // ------------------------------------------------------------ words

  static final RegExp _sentence = RegExp(r'[^.!?…\n ]+[.!?…]*');

  /// [text] in whole sentences, each with its own end mark.
  static List<String> sentencesOf(String text) => [
    for (final m in _sentence.allMatches(text))
      if (m.group(0)!.trim() case final s when s.isNotEmpty) s,
  ];

  /// Questions about the app itself, its privacy or how it works: for the
  /// app, not for the doctor ("is this private??", "Met welk algoritme, en
  /// waar staat de sleutel?", "Kan ik dat ergens in de app zien?").
  static final RegExp _aboutApp = RegExp(
    r'\b(the app|this app|de app|deze app|in the app|in de app|telltale|'
    r'private|privacy|priv[eé]|encrypt\w*|versleutel\w*|algorithm|algoritme|'
    r'sleutel|csv|export\w*|back.?up|icloud|server|wachtwoord|password|'
    r'stored|opgeslagen|anyone else see|iemand anders .*zien|'
    r'make a note|note (it|this|that) (down|somewhere)|somewhere (to|i can) '
    r'(note|log|track|write)|ergens (noteren|bijhouden|opschrijven|zien)|'
    r'bijhouden in|can i (log|track|see|add)|kan ik (dat|dit|het)? ?'
    r'(ergens )?(zien|bijhouden|noteren|toevoegen|terugzien))\b',
    caseSensitive: false,
  );

  /// Words from someone else quoted in an entry, or someone else's
  /// complaint: "my mum asked what i was typing", "Mijn dochtertje heeft
  /// koorts".
  static final RegExp _otherPerson = RegExp(
    r"\b(my|mn|m'n|mijn|ma|our|onze?)\s+(little\s+|kleine\s+)?(mum|mom|mam|"
    r'mama|mother|moeder|dad|pap|papa|father|vader|wife|vrouw|husband|man|'
    r'partner|vriend|vriendin|friend|boyfriend|girlfriend|sister|zus|zusje|'
    r'brother|broer|broertje|daughter|dochter|dochtertje|son|zoon|zoontje|'
    r'kid|kids|child|kind|kindje|baby|teacher|boss|baas|collega|colleague|'
    r'neighbour|buurman|buurvrouw|gp|huisarts|doctor|dokter)\b',
    caseSensitive: false,
  );

  static final RegExp _remark = RegExp(
    r'\b(asked|said|says|thinks|told|reckons|vroeg|zei|zegt|vindt|denkt|'
    r'zeggen|vroegen)\b',
    caseSensitive: false,
  );

  /// A sentence about someone else rather than the user: another person's
  /// remark ("my mum asked what i was typing") or complaint ("Mijn
  /// dochtertje van 2 heeft koorts").
  static bool _aboutSomeoneElse(String sentence) {
    final m = _otherPerson.firstMatch(sentence);
    if (m == null) return false;
    if (_remark.hasMatch(sentence)) return true;
    // Someone else is what the sentence is about: it starts with them.
    return sentence.substring(0, m.start).trim().isEmpty;
  }

  /// The user's own words about complaint [topic] in [words] (an entry's
  /// messages): the whole sentences of the latest message that name it,
  /// never another complaint's sentence, a question, someone else's
  /// remark or a question about the app. When a sentence names several of the entry's
  /// complaints ([others]), only its part about [topic]. Null when no
  /// sentence names it.
  static String? quoteFor(String words, Topic topic, List<Topic> others) {
    final messages = words
        .split(ComplaintTimeline.messageBreak)
        .map((m) => m.trim())
        .where((m) => m.isNotEmpty)
        .toList();
    bool aboutOther(String s) => others.any(
      (o) =>
          ComplaintCounts.isComplaint(o) &&
          ComplaintCounts.keyOf(o) != ComplaintCounts.keyOf(topic) &&
          ComplaintCounts.isAbout(s, o),
    );
    for (final message in messages.reversed) {
      final out = <String>[];
      for (final s in sentencesOf(message)) {
        // A question says nothing about how the complaint was, and the
        // user's own questions are points of their own already.
        if (!ComplaintCounts.isAbout(s, topic) ||
            s.trimRight().endsWith('?') ||
            _aboutApp.hasMatch(s) ||
            _aboutSomeoneElse(s)) {
          continue;
        }
        out.add(aboutOther(s) ? _partAbout(s, topic, aboutOther) : s);
        if (out.length == 2) break;
      }
      if (out.isNotEmpty) return out.map(_sentenceCase).join(' ');
    }
    return null;
  }

  /// The clauses of [sentence] about [topic], up to the next clause about
  /// another complaint: "I've a wee bit of a headache as well." from "My
  /// knees are sore and I've a wee bit of a headache as well, and ma
  /// tablets make me dizzy".
  static String _partAbout(
    String sentence,
    Topic topic,
    bool Function(String) aboutOther,
  ) {
    final spans = ComplaintFinder.clauses(sentence);
    final kept = <String>[];
    var inside = false;
    for (final (a, b) in spans) {
      final c = sentence.substring(a, b).trim();
      if (ComplaintCounts.isAbout(c, topic)) {
        inside = true;
        kept.add(c);
      } else if (inside && !aboutOther(c)) {
        kept.add(c);
      } else if (inside) {
        break;
      }
    }
    if (kept.isEmpty) return sentence;
    var text = kept
        .join(', ')
        .replaceFirst(
          RegExp(r'^(and|en|but|maar)\s+', caseSensitive: false),
          '',
        );
    if (!RegExp(r'[.!?…]$').hasMatch(text)) text = '$text.';
    return text;
  }

  static String _sentenceCase(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  static final RegExp _questionWord = RegExp(
    r",\s*(should|can|could|is|are|do|does|did|will|would|what|how|why|when|"
    r'where|which|mag|moet|kan|kun|zou|wat|hoe|waarom|wanneer|waar|welke|'
    r'heb|ben|is)\b',
    caseSensitive: false,
  );

  /// The questions the user wrote themselves in [text] ("Should I worry
  /// about...?"), one per question: a short follow-up ("Paracetamol of
  /// zo?") stays with the question before it, and a short question that
  /// points back ("Mag ik daar iets voor nemen?") keeps the sentence it
  /// points to. Questions about the app are left out.
  static List<String> questionsIn(String text) {
    final out = <String>[];
    for (final message in text.split(ComplaintTimeline.messageBreak)) {
      String? previous;
      // Index in [out] of the question just before, if it was kept.
      int? lastKept;
      var lastWasQuestion = false;
      for (final s in sentencesOf(message)) {
        if (!s.endsWith('?')) {
          previous = s;
          lastWasQuestion = false;
          continue;
        }
        var q = s.replaceFirst(RegExp(r'\?+$'), '?');
        // "Hoofdpijn weer, kan koffie...?": the question part, unless the
        // part before the comma is a question too.
        final m = _questionWord.firstMatch(q);
        if (m != null &&
            m.start > 0 &&
            !_startsQuestion.hasMatch(q.substring(0, m.start))) {
          q = _sentenceCase(q.substring(m.start + 1).trim());
        }
        final words = q.split(RegExp(r'\s+')).length;
        // "Paracetamol of zo?" goes with the question before it.
        if (lastWasQuestion && words <= 3) {
          if (lastKept != null) out[lastKept] = '${out[lastKept]} $q';
          continue;
        }
        lastWasQuestion = true;
        lastKept = null;
        if (_aboutApp.hasMatch(q) || _aboutSomeoneElse(q) || words < 3) {
          continue;
        }
        if (words <= 6 &&
            previous != null &&
            RegExp(
              r'\b(daar|dat|dit|het|it|that|this|them|those|die|ervoor|er)\b',
              caseSensitive: false,
            ).hasMatch(q) &&
            !_aboutApp.hasMatch(previous) &&
            !_aboutSomeoneElse(previous)) {
          q = '${_sentenceCase(previous)} $q';
        }
        lastKept = out.length;
        out.add(q);
      }
    }
    return out;
  }

  static final RegExp _startsQuestion = RegExp(
    r'^\s*(should|can|could|is|are|do|does|did|will|would|what|how|why|when|'
    r'where|which|mag|moet|kan|kun|zou|wat|hoe|waarom|wanneer|waar|welke)\b',
    caseSensitive: false,
  );

  /// A reply that leaves the question to a doctor or pharmacist (or says
  /// it can't answer): the question stays on the list.
  static final RegExp _leftToDoctor = RegExp(
    r"\b(can't (answer|say|tell)|can not (answer|say)|cannot (answer|say)|"
    r"app can't|kan (ik|de app) (dat |dit |je )?(niet|geen)|"
    r'ask (your|a|the) (gp|doctor|pharmacist)|tell (your|a) (gp|doctor)|'
    r'check with (your|a)|worth (mentioning|asking|checking)|'
    r'book an appointment|make an appointment|maak een afspraak|'
    r'vraag (het )?(je|de|aan je|aan de) (huisarts|apotheker|apotheek|arts)|'
    r'bespreek (het|dit|dat) met|discuss (it|this) with|'
    r'meld (het|dit) bij|altijd goed om het te melden)',
    caseSensitive: false,
  );

  /// Questions a doctor answers, whatever the app said: whether to worry
  /// or be seen, what it could be, a medicine with another medicine or
  /// condition.
  static final RegExp _forTheDoctor = RegExp(
    r"\b(worr\w*|zorgen|serious|ernstig|could (this|it) be|kan (dit|het) .*zijn|"
    r'looked at|checked|see (a|the|my) (gp|doctor|physio)|naar de (huisarts|'
    r'dokter)|wait|wachten|warning signs|signalen|signs|is (this|it|that|dit|'
    r"dat) (still|nog)|babyblues|baby blues|should i be|moet ik (me|daarmee)|"
    r"wi' my|with my|met mijn|met mn|en mijn|and my|naast mijn)\b",
    caseSensitive: false,
  );

  /// Words that say the user still wants the doctor to answer.
  static final RegExp _stillHas = RegExp(
    r'\b(for my (gp|doctor)|ask my (gp|doctor)|voor (mijn|mn|de) huisarts|'
    r'aan (mijn|mn|de) huisarts|navragen|bring it up|vragen bij)\b',
    caseSensitive: false,
  );

  /// The reply to the message that holds [question], from [exchanges].
  static String? _replyTo(String question, List<PrepExchange> exchanges) {
    for (final e in exchanges) {
      if (e.said.contains(question) ||
          question.contains(e.said.trim()) ||
          sentencesOf(e.said).any(question.contains)) {
        return e.reply;
      }
    }
    return null;
  }

  /// Whether the app already answered [question] in [reply]: the start of
  /// the reply (after "Compared with your last entries") gives the answer
  /// instead of passing it to a doctor.
  static bool answered(String question, String? reply) {
    if (reply == null || reply.trim().isEmpty) return false;
    if (_forTheDoctor.hasMatch(question)) return false;
    final start = sentencesOf(reply)
        .where(
          (s) => !RegExp(
            r'^(compared with|vergeleken met|\w+ \w*: (new|nieuw|continuing|'
            r'loopt door|back again|terug))',
            caseSensitive: false,
          ).hasMatch(s),
        )
        .take(2)
        .join(' ');
    return start.isNotEmpty && !_leftToDoctor.hasMatch(start);
  }

  static final RegExp _worse = RegExp(
    r'\b(worse|worsening|getting worse|more painful|erger|slechter|'
    r'verergerd|meer pijn)\b',
    caseSensitive: false,
  );

  /// Points from the entries since [since] up to [to] (now), most
  /// important first:
  /// 1. urgent advice;
  /// 2. the user's own questions for the doctor;
  /// 3. complaints that came back or got worse;
  /// 4. the rest (other complaints, readings, medicines).
  ///
  /// Left out: questions about the app, questions the app answered
  /// ([repliesOf]) unless the user still has them, entries about someone
  /// else, remarks from other people, and messages in [notListed] (the
  /// user said no to "add it to your list?").
  static List<PrepPoint> suggest({
    required Iterable<Chat> chats,
    required DateTime since,
    DateTime? to,
    required String Function(Chat) textOf,
    required ({String kind, String words})? Function(Chat) alarmOf,
    required Translate translate,
    String? locale,
    List<Reading> readings = const [],
    List<MedicineUse> medicines = const [],
    List<({DateTime at, String name, bool asNeeded})> doses = const [],
    List<PrepExchange> Function(Chat)? repliesOf,
    Iterable<String> notListed = const [],
  }) {
    final end = to ?? clock.now();
    final start = DateTime(since.year, since.month, since.day);
    // The same day format as Insights and the report ("29 Nov").
    final day = DateFormat('d MMM', locale);
    final care = translate;
    String t(String k, [Map<String, String>? args]) =>
        care('prep.$k', args: args);
    final helpLine = t('point_help');
    final alarms = <PrepPoint>[];
    final questionPoints = <PrepPoint>[];
    final worse = <PrepPoint>[];
    final rest = <PrepPoint>[];
    final seen = <String>{};
    void add(
      List<PrepPoint> to,
      PrepKind kind,
      String text, {
      bool top = false,
    }) {
      if (!seen.add(text)) return;
      to.add(PrepPoint(id: newId(), text: text, kind: kind, top: top));
    }

    // Not the user's own: a question about the app, someone else's entry.
    final inPeriod = [
      for (final c in chats)
        if (!c.createdAt.isBefore(start) &&
            !c.createdAt.isAfter(end) &&
            !ComplaintCounts.isAppQuestion(c) &&
            !QuestionRouter.isDataQuestionEntry(c) &&
            !ComplaintCounts.isAboutSomeoneElse(c) &&
            alarmOf(c)?.kind != 'child')
          c,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));

    // 1. Urgent advice: a doctor needs to hear about it, in the sentences
    // that raised it.
    final safety = SafetyService();
    for (final c in inPeriod) {
      final a = alarmOf(c);
      if (a == null) continue;
      final sentences = sentencesOf(a.words);
      final raised = [
        for (final s in sentences)
          if (safety.assess(s) != SafetyLevel.none) s,
      ];
      final words = (raised.isEmpty ? sentences.take(2) : raised.take(2)).join(
        ' ',
      );
      add(
        alarms,
        PrepKind.alarm,
        [
          t('point_alarm', {'date': day.format(c.createdAt), 'words': words}),
          if (a.kind == 'crisis') helpLine,
        ].join('\n'),
        top: true,
      );
    }

    // 2. The user's own questions for the doctor, newest last; not the ones
    // the app answered, unless asked again or kept "for my GP".
    final all = <({Chat chat, String question})>[];
    final declined = notListed;
    for (final c in inPeriod) {
      if (alarmOf(c) != null) continue;
      for (final q in questionsIn(textOf(c))) {
        if (declined.any(
          (d) => d.toLowerCase().contains(
            q.replaceFirst(RegExp(r'\?+$'), '').toLowerCase(),
          ),
        )) {
          continue;
        }
        all.add((chat: c, question: q));
      }
    }
    final kept = <String>[];
    final askedAt = <String, DateTime>{};
    for (final (i, x) in all.indexed) {
      final later = all.skip(i + 1).map((y) => y.question).toList();
      final again = later.any((q) => _similar(q, x.question));
      final text = textOf(x.chat);
      final still =
          again ||
          _stillHas.hasMatch(text) ||
          inPeriod
              .where((c) => c.createdAt.isAfter(x.chat.createdAt))
              .any((c) => _stillHas.hasMatch(textOf(c)));
      final exchanges = repliesOf?.call(x.chat) ?? const <PrepExchange>[];
      if (!still && answered(x.question, _replyTo(x.question, exchanges))) {
        continue;
      }
      if (again) continue; // the later one is listed
      if (!kept.contains(x.question)) kept.add(x.question);
      askedAt[x.question] = x.chat.createdAt;
    }
    for (final q in kept.reversed.take(maxQuestions).toList().reversed) {
      // "Shld i worry?" with what it is about: the complaint, its side,
      // how long and when.
      final withContext = QuestionContext.withContext(
        q,
        at: askedAt[q] ?? end,
        chats: chats,
        textOf: textOf,
        translate: translate,
        locale: locale,
        onlyWithoutSubject: true,
      );
      add(
        questionPoints,
        PrepKind.question,
        t('point_question', {'question': withContext}),
        top: true,
      );
    }

    // 3 and 4. Each complaint once: on how many days, how bad on the
    // user's own scale, and the user's own words about it only.
    final log = SymptomLog(
      inPeriod,
      from: start,
      to: end,
      textOf: textOf,
      alarmed: (c) => alarmOf(c) != null,
      translate: translate,
      locale: locale,
      doses: doses,
    );
    final timeline = ComplaintTimeline(
      inPeriod,
      textOf: textOf,
      alarmed: (c) => alarmOf(c) != null,
    );
    final episodes = <String, int>{};
    for (final e in timeline.episodes) {
      episodes[e.key] = (episodes[e.key] ?? 0) + 1;
    }
    final summaries = ReadingSummary.of(readings);
    final hasPressure = summaries.any(
      (s) => s.kind == ReadingKind.bloodPressure,
    );
    var n = 0;
    for (final c in log.complaints) {
      if (c.key.startsWith('alarm|')) continue;
      final mine = log.filter(key: c.key).where((m) => !m.alarm).toList();
      if (mine.isEmpty) continue;
      final topics = [
        for (final m in mine)
          for (final k in ComplaintCounts.entryKeys(
            m.entry,
            label: (x) => x.label((k) => translate(k)),
            text: m.words,
          ))
            if (k.key == c.key) k.topic,
      ];
      // A blood pressure is a reading, listed under "Reading".
      if (hasPressure &&
          topics.isNotEmpty &&
          topics.every((t) => _pressure.hasMatch(t.tag))) {
        continue;
      }
      final days = {
        for (final m in mine) DateTime(m.at.year, m.at.month, m.at.day),
      }.length;
      final ratings = [for (final m in mine.reversed) ?m.severityOf(c.key)];
      final worst = ratings.fold<int?>(
        null,
        (a, b) => a == null || b > a ? b : a,
      );
      String? words;
      for (final m in mine) {
        // Newest first: the last time it was written about.
        final topic = [
          for (final k in ComplaintCounts.entryKeys(
            m.entry,
            label: (x) => x.label((k) => translate(k)),
            text: m.words,
          ))
            if (k.key == c.key) k.topic,
        ].firstOrNull;
        if (topic == null) continue;
        words = quoteFor(m.words, topic, m.entry.topics);
        if (words != null) break;
      }
      final cameBack = (episodes[c.key.split('|').last] ?? 0) >= 2;
      final gotWorse =
          (ratings.length >= 2 && ratings.last > ratings.first) ||
          (words != null && _worse.hasMatch(words));
      final base = c.key.split('|').last;
      final low = base == 'mood' || base == 'crisis';
      final text = [
        [
          t(days == 1 ? 'point_complaint_one' : 'point_complaint', {
            'name': log.nameOf(c.key),
            'days': '$days',
            'entries': '${mine.length}',
            'first': day.format(mine.last.at),
            'last': day.format(mine.first.at),
          }),
          // "It started a week or two ago", in the first entry about it.
          if (ComplaintTimeline.statedFor(
                c.key.split('|').last,
                mine.last.words,
              )
              case final stated?)
            t('point_started', {'duration': stated.label(translate)}),
          if (worst != null) t('point_worst', {'severity': '$worst'}),
          if (words != null) t('point_words', {'words': words}),
        ].join(' '),
        // Under low mood, always where to get help now.
        if (low) helpLine,
      ].join('\n');
      final important = cameBack || gotWorse;
      add(important ? worse : rest, PrepKind.complaint, text, top: important);
      if (++n == maxComplaints) break;
    }

    // Readings written in the journal.
    for (final s in summaries) {
      final lang = (locale ?? 'en').split(RegExp('[_-]')).first;
      add(
        rest,
        PrepKind.reading,
        t('point_reading', {
          'kind': translate('readings.kind_${s.kind.name}'),
          'count': s.count == 1
              ? translate('readings.count_one')
              : translate(
                  'readings.count_other',
                  args: {'count': '${s.count}'},
                ),
          'average': Readings.number(s.average, languageCode: lang),
          'unit': translate('readings.unit_${s.kind.name}'),
        }),
      );
    }

    // Medicines: how they went, for "is it working?" and side effects.
    for (final u in medicines) {
      final m = u.medicine;
      if (m.kind == MedicineKind.scheduled && u.planned > 0) {
        add(
          rest,
          PrepKind.medicine,
          t('point_scheduled', {
            'name': m.label,
            'taken': '${u.takenPlanned}',
            'planned': '${u.planned}',
            'date': day.format(u.countedFrom ?? start),
          }),
        );
      } else if (m.kind == MedicineKind.asNeeded && u.doses > 0) {
        add(
          rest,
          PrepKind.medicine,
          // "Taken 3 times on 2 days": every count with its unit.
          t('point_as_needed.${u.days == 1 ? 'one' : 'other'}', {
            'name': m.label,
            'times': pluralOf(care, 'levels.count_times', u.doses),
            'days': '${u.days}',
          }),
        );
      }
    }
    return [...alarms, ...questionPoints, ...worse, ...rest];
  }

  static final RegExp _pressure = RegExp(
    r'blood pressure|bloeddruk',
    caseSensitive: false,
  );

  /// Two questions that ask the same ("could this be bowel cancer?").
  static bool _similar(String a, String b) {
    Set<String> words(String s) => {
      for (final w in TextUtils.normalize(s).split(' '))
        if (w.length > 3) w,
    };
    final x = words(a), y = words(b);
    if (x.isEmpty || y.isEmpty) return false;
    final shared = x.intersection(y).length;
    return shared / (x.length < y.length ? x.length : y.length) >= 0.7;
  }

  /// A fresh list from [suggested], keeping the user's own points and
  /// edits of [old]: the suggestions are rebuilt, the rest stays.
  static List<PrepPoint> merge(List<PrepPoint> old, List<PrepPoint> suggested) {
    final own = [
      for (final p in old)
        if (p.kind == PrepKind.own) p,
    ];
    return [...suggested, ...own];
  }
}
