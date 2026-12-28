import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/appointment_prep.dart';
import 'package:advice_log/services/medicine_mentions.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/text_utils.dart';

/// What a question is about, decided by fixed rules (no model):
///
/// 1. **About my data** ("how many triptan days this month?", "wanneer
///    nam ik voor het laatst ibuprofen?"): answered from the journal
///    ([dataQuery], DataAnswers).
/// 2. **About the app** ("does this leave the phone?"): a fixed written
///    answer from the answer library (kind "app").
/// 3. **Medical, with a vetted answer**: that answer with its source.
/// 4. **Medical, no vetted answer**: "I can't answer that. Add it to your
///    list?", and on yes the question goes onto the appointment list with
///    the complaint it is about.
///
/// A question that names no new symptom is never logged as a complaint:
/// its entry is tagged with one of the question tags and counts nowhere
/// ([isPureQuestion]). One that does ("is it normal my knee hurts after
/// running?") is logged as usual and the question is answered too.
/// Safety rules always run before any of this.
class QuestionRouter {
  QuestionRouter._();

  /// Tags of entries that are only a question, in English and Dutch.
  static const String appTag = 'App question';
  static const String dataTag = 'Data question';
  static const String questionTag = 'Question';

  static const Set<String> _appTags = {'App question', 'Vraag over de app'};
  static const Set<String> _dataTags = {
    'Data question',
    'Vraag over mijn gegevens',
  };
  static const Set<String> _questionTags = {'Question', 'Vraag'};

  static bool _tagged(Chat c, Set<String> tags) =>
      c.isClassified &&
      c.domain == HealthDomain.general &&
      tags.contains(c.tag?.trim()) &&
      c.otherTags.every((t) => t.trim().isEmpty);

  /// Whether entry [c] is only a question (about the app, the user's own
  /// data, or a medical question without a symptom): it is not a journal
  /// entry and counts on no screen. The receipt uses this to show a
  /// question as a question, not as something logged.
  static bool isPureQuestion(Chat c) =>
      _tagged(c, {..._appTags, ..._dataTags, ..._questionTags});

  static bool isAppQuestionEntry(Chat c) => _tagged(c, _appTags);
  static bool isDataQuestionEntry(Chat c) => _tagged(c, _dataTags);

  /// A medical question without a symptom ("shld i worry?").
  static bool isMedicalQuestionEntry(Chat c) => _tagged(c, _questionTags);

  // ------------------------------------------------------------ splitting

  static final RegExp _commaQuestion = RegExp(
    r",\s*(should|can|could|is|are|do|does|did|will|would|what|how|why|when|"
    r'where|which|mag|moet|kan|kun|zou|wat|hoe|waarom|wanneer|waar|welke)\b',
    caseSensitive: false,
  );

  /// [text] in what it states ("Hoofdpijn weer") and what it asks ("kan
  /// koffie helpen?"). A message that is all question has an empty
  /// statement; one without a question mark that still asks ("hoe vaak
  /// had ik hoofdpijn") is all question.
  static ({String statement, String question}) split(String text) {
    final statement = <String>[];
    final question = <String>[];
    for (final s in AppointmentPreps.sentencesOf(text)) {
      final asks =
          s.trim().endsWith('?') ||
          AnswerLibrary.isQuestion(s) && !s.trim().endsWith('.');
      if (!asks) {
        statement.add(s);
        continue;
      }
      final m = _commaQuestion.firstMatch(s);
      if (m != null && m.start > 0) {
        statement.add(s.substring(0, m.start));
        question.add(s.substring(m.start + 1).trim());
      } else {
        question.add(s);
      }
    }
    if (question.isEmpty && AnswerLibrary.isQuestion(text)) {
      return (statement: '', question: text.trim());
    }
    return (statement: statement.join(' '), question: question.join(' '));
  }

  /// Words that say the question is about something the user has now or
  /// keeps getting ("my knee hurts", "ik heb sinds gisteren..."), so the
  /// complaint in it is logged. "Should I mention the tingling?" names a
  /// complaint but reports nothing new.
  static final RegExp _reportsNow = RegExp(
    r"\b(hurts?|hurting|aches?|aching|is (so |really |very )?(sore|swollen|"
    r"painful|red|stiff|itchy|numb)|are (so |really )?(sore|swollen|stiff)|"
    r"today|tonight|right now|now|again|still|this morning|this week|"
    r"since (yesterday|this|last|monday|tuesday|wednesday|thursday|friday|"
    r"saturday|sunday)|i have|i've got|ive got|i got|i've had|i had|"
    r"i've been|i have been|i keep|i get|i feel|i felt|i'm feeling|im feeling|"
    r"i am|i'm|im|having|keep getting|for my|after (running|my run|the gym|"
    r"training|eating|work)|when i|every (morning|day|night|time)|"
    r"vandaag|vanavond|vannacht|vanochtend|nu|weer|nog steeds|nog altijd|"
    r"sinds|doet (\w+ ){0,3}(pijn|zeer)|doen (\w+ ){0,3}(pijn|zeer)|ik heb|heb ik|"
    r"ik had|ik voel|voel me|voel ik|ik krijg|ik ben|ben ik|voor mijn|"
    r"tegen mijn|als ik|na het (hardlopen|lopen|sporten|eten)|elke "
    r"(ochtend|dag|nacht|keer))\b",
  );

  /// Whether [question] reports something the user has (see
  /// [_reportsNow]), rather than only asking about it.
  static bool reportsNow(String question) =>
      _reportsNow.hasMatch(TextUtils.normalize(question.replaceAll('’', "'")));

  // ------------------------------------------------------ data questions

  static final RegExp _count = RegExp(
    r'\b(how many|how often|how much|number of|count|hoeveel|hoe vaak|'
    r'hoe veel|aantal)\b',
  );

  /// "What was my highest blood pressure this week?"
  static final RegExp _highest = RegExp(
    r"\b(what (was|were|is) (my|the) (highest|top|peak)|highest|"
    r"wat (was|is) (mijn|de) (hoogste|piek)|hoogste)\b",
  );

  static final RegExp _last = RegExp(
    r"\b(when did i last|when was (my|the) last|when have i last|"
    r"last time i|the last time|most recent|when did i (take|have|log|"
    r"write|use)|wanneer (heb|had|nam|was|gebruikte) ik .{0,40}"
    r"(laatst|het laatst)|voor het laatst|laatste keer|wanneer had ik|"
    r"wanneer nam ik)\b",
  );
  static final RegExp _value = RegExp(
    r'\b(what (was|is|were) my (last|latest|most recent)|my (last|latest) '
    r'(blood pressure|bp|pulse|heart rate|glucose|blood sugar|temperature|'
    r'reading|energy|mood)|wat (was|is) mijn (laatste|meest recente)|'
    r'mijn laatste (bloeddruk|meting|hartslag|pols|glucose|bloedsuiker|'
    r'temperatuur|energie|stemming))\b',
  );

  /// "Has my knee got better or worse?", "how does it compare to last
  /// month?": answered with the numbers of this period and the one before,
  /// never a verdict.
  static final RegExp _trend = RegExp(
    r'\b(better or worse|worse or better|(getting|got|gotten|gone|going) '
    r'(better|worse)|improv\w*|compar\w*|trend\w*|beter of (slechter|erger)|'
    r'(slechter|erger) of beter|(beter|slechter|erger) (geworden|gegaan)|'
    r'vooruit ?gegaan|achteruit ?gegaan|verbeter\w*|vergele\w*|vergelijk\w*)\b',
  );

  /// The period a trend is compared over: "compared to last month" is 30
  /// days against the 30 before, "this week" 7 against 7.
  static final RegExp _againstMonth = RegExp(
    r'\b(compar\w*|vergele\w*|vergelijk\w*|than|dan)\W+(\w+\W+){0,3}'
    r'(month|maand)\b',
  );
  static final RegExp _againstWeek = RegExp(
    r'\b(compar\w*|vergele\w*|vergelijk\w*|than|dan)\W+(\w+\W+){0,3}'
    r'(week|wk)\b',
  );

  static final RegExp _average = RegExp(
    r'\b(average|avg|mean|gemiddeld\w*|doorsnee|on average)\b',
  );

  /// Questions about what to do, not about what happened: "how many can I
  /// take?", "hoeveel mag ik per dag?".
  static final RegExp _clauseBreak = RegExp(
    r'[,;.?!]+|\b(and|en) (?=(what|how|wat|hoe|should|moet)\b)',
    caseSensitive: false,
  );

  static final RegExp _advice = RegExp(
    r"\b(can i|could i|should i|may i|shall i|am i allowed|is it ok|is it "
    r"safe|fine to|ok to|okay to|safe to|too many|too much|te veel|teveel|mag ik|kan ik|moet ik|zou ik|mag je|kun je|per day|a day|per dag|"
    r"daily|max|maximum|maximaal|normal|normaal|should|moet|mag|"
    r"how many (people|adults|children|days does|weeks does)|"
    r"hoeveel (mensen|dagen duurt|weken duurt))\b",
  );

  /// The user, or a time in the past: the question is about their journal.
  static final RegExp _mine = RegExp(
    r"\b(i|i've|ive|my|me|mine|ik|mijn|mn|m'n|heb ik|had ik|was ik|nam ik|"
    r"did i|have i|logged|wrote|noted|genoteerd|geschreven|ingevuld)\b",
  );

  static final RegExp _bloodPressure = RegExp(
    r'\b(blood ?pressure|bp|bloeddruk|bd|tension|hypertensie)\b',
  );
  static final RegExp _pulse = RegExp(
    r'\b(pulse|heart ?rate|hartslag|pols|polsslag|resting heart)\b',
  );
  static final RegExp _glucose = RegExp(
    r'\b(glucose|blood ?sugar|bloedsuiker|suiker|sugar levels?)\b',
  );
  static final RegExp _temperature = RegExp(
    r'\b(temperature|temp|temperatuur)\b',
  );
  static final RegExp _energy = RegExp(r'\b(energy|energie\w*)\b');
  static final RegExp _mood = RegExp(r'\b(mood|stemming|humeur)\b');
  static final RegExp _sleepLevel = RegExp(
    r'\b(sleep|slaap|nachtrust)( score| level| rating| cijfer)?\b',
  );
  static final RegExp _entries = RegExp(
    r'\b(entries|entry|notes|logs|logged|log|wrote|written|journal|'
    r'notities|notitie|geschreven|genoteerd|ingevuld|dagboek|berichten)\b',
  );

  /// Medicine classes a question may name, with the names that belong to
  /// them.
  static final Map<String, RegExp> medicineClasses = {
    'triptan': RegExp(
      r'\b(\w*triptan\w*|imigran|maxalt|zomig|relpax|almogran|suma|riza|zolmi)\b',
      caseSensitive: false,
    ),
    'painkiller': RegExp(
      r'\b(painkillers?|pain killers?|pijnstillers?|paracetamol|'
      r'acetaminophen|tylenol|panadol|ibuprofen|nurofen|advil|brufen|'
      r'naproxen|aleve|diclofenac|voltaren|aspirine?|ascal|codeine?|'
      r'tramadol)\b',
      caseSensitive: false,
    ),
  };

  static final RegExp _painkillerWord = RegExp(
    r'\b(painkillers?|pain killers?|pijnstillers?)\b',
  );

  /// A question about the user's own journal ("how many triptan days this
  /// month?", "hoe vaak had ik hoofdpijn deze maand?", "what was my last
  /// blood pressure?"), or null. [lastVisit] is the last appointment, for
  /// "since my last appointment".
  static DataQuery? dataQuery(
    String text, {
    required DateTime now,
    DateTime? lastVisit,
    String context = '',
  }) {
    final n = TextUtils.normalize(text.replaceAll('’', "'"));
    if (n.isEmpty) return null;
    // A clause without a period of its own takes the message's ("highest
    // blood pressure this week and how often ibuprofen": both this week).
    final period =
        _periodIn(n, now: now, lastVisit: lastVisit) ??
        (context.isEmpty
            ? null
            : _periodIn(
                TextUtils.normalize(context.replaceAll('’', "'")),
                now: now,
                lastVisit: lastVisit,
              ));
    final DataAsk ask;
    if (_trend.hasMatch(n)) {
      ask = DataAsk.trend;
    } else if (_value.hasMatch(n)) {
      ask = DataAsk.last;
    } else if (_last.hasMatch(n)) {
      ask = DataAsk.last;
    } else if (_highest.hasMatch(n)) {
      ask = DataAsk.highest;
    } else if (_average.hasMatch(n)) {
      ask = DataAsk.average;
    } else if (_count.hasMatch(n)) {
      ask = DataAsk.count;
    } else {
      return null;
    }
    if (_advice.hasMatch(n)) {
      // "How many days this week I needed paracetamol, and what should I
      // bring up?": the count is a question about the journal, the rest
      // is not.
      final clauses = text
          .split(_clauseBreak)
          .where((c) => c.trim().isNotEmpty)
          .toList();
      if (clauses.length < 2) return null;
      for (final c in clauses) {
        final q = dataQuery(c, now: now, lastVisit: lastVisit, context: text);
        if (q != null) return q;
      }
      return null;
    }
    if (!_mine.hasMatch(n) && period == null) return null;
    final reading = _readingIn(n);
    String? level;
    if (_energy.hasMatch(n)) {
      level = 'energy';
    } else if (_mood.hasMatch(n)) {
      level = 'mood';
    } else if (_sleepLevel.hasMatch(n) &&
        RegExp(r'\b(score|level|rating|cijfer|/10)\b').hasMatch(n)) {
      level = 'sleep';
    }
    final medicines = [
      for (final e in medicineClasses.entries)
        if (e.key == 'triptan' && e.value.hasMatch(n) ||
            e.key == 'painkiller' && _painkillerWord.hasMatch(n))
          e.key,
    ];
    final DataSubject subject;
    if (reading != null &&
        (ask != DataAsk.count || reading != ReadingKind.temperature)) {
      subject = DataSubject.reading;
    } else if (level != null && ask != DataAsk.count) {
      subject = DataSubject.level;
    } else if (medicines.isNotEmpty ||
        MedicineMentions.inText(text).isNotEmpty ||
        RegExp(
          r'\b(took|take|taken|nam|genomen|ingenomen|slikte|used)\b',
        ).hasMatch(n)) {
      subject = DataSubject.medicine;
    } else if (_entries.hasMatch(n) && !namesComplaint(n)) {
      subject = DataSubject.entries;
    } else {
      subject = DataSubject.complaint;
    }
    final fallback = ask == DataAsk.last
        ? (
            from: DateTime(2000),
            to: now,
            key: 'all',
            args: const <String, String>{},
          )
        : (
            from: _day(now).subtract(const Duration(days: 29)),
            to: now,
            key: 'last_days',
            args: const {'n': '30'},
          );
    final today = _day(now);
    final trendDays = ask != DataAsk.trend
        ? 0
        : _againstMonth.hasMatch(n)
        ? 30
        : _againstWeek.hasMatch(n)
        ? 7
        : period != null && period.key != 'all'
        ? today.difference(_day(period.from)).inDays + 1
        : 30;
    final p = ask == DataAsk.trend
        ? (
            from: today.subtract(Duration(days: trendDays - 1)),
            to: now,
            key: 'last_days',
            args: {'n': '$trendDays'},
          )
        : period ?? fallback;
    return DataQuery(
      ask: ask,
      subject: subject,
      text: text,
      subjectText: _subjectText(n),
      reading: subject == DataSubject.reading ? reading : null,
      level: subject == DataSubject.level ? level : null,
      medicineClasses: medicines,
      from: p.from,
      to: p.to,
      periodKey: p.key,
      periodArgs: p.args,
    );
  }

  /// [text] in clauses: "wat was mijn hoogste bloeddruk deze week en hoe
  /// vaak heb ik ibuprofen genomen" is two.
  static List<String> clausesOf(String text) => [
    for (final c in text.split(_clauseBreak))
      c.trim().replaceFirst(_lead, '').trim(),
  ].where((c) => c.isNotEmpty).toList();

  static final RegExp _lead = RegExp(
    r'^(and|also|plus|en|ook)\b\s*',
    caseSensitive: false,
  );

  /// Every question about the user's own journal in [text], each with its
  /// own subject; a message with one is [dataQuery] of the whole message.
  static List<DataQuery> dataQueries(
    String text, {
    required DateTime now,
    DateTime? lastVisit,
  }) {
    final whole = dataQuery(text, now: now, lastVisit: lastVisit);
    if (whole == null) return const [];
    final each = [
      for (final c in clausesOf(text))
        ?dataQuery(c, now: now, lastVisit: lastVisit, context: text),
    ];
    return each.length < 2 ? [whole] : each;
  }

  /// The questions in [text] that are not about the user's journal
  /// ("…and is it worse after track or after long runs").
  static List<String> otherQuestions(
    String text, {
    required DateTime now,
    DateTime? lastVisit,
  }) {
    final clauses = clausesOf(text);
    if (clauses.length < 2) return const [];
    return [
      for (final c in clauses)
        if (dataQuery(c, now: now, lastVisit: lastVisit, context: text) ==
                null &&
            (AnswerLibrary.isQuestion(c) ||
                _asks.hasMatch(TextUtils.normalize(c))))
          c,
    ];
  }

  /// A clause that starts like a question, written without "?" ("what I
  /// should bring up with her", "whats my pattern this wk").
  static final RegExp _asks = RegExp(
    r'^(what|whats|how|why|where|when|which|is|are|does|do|did|can|could|'
    r'should|will|would|wat|hoe|waarom|waar|wanneer|welke|kan|kun|mag|moet|'
    r'zou|klopt)\b',
  );

  /// "What should I bring up with her?": the appointment list answers it.
  static bool asksWhatToBringUp(String question) => RegExp(
    r'^(what|wat)\b.{0,40}\b(bring up|mention|ask|tell|raise|bespreken|'
    r'vragen|zeggen|noemen|aankaarten)\b',
  ).hasMatch(TextUtils.normalize(question));

  /// "What's my pattern?", "anything obvious?": the Patterns tab answers
  /// it, with its checks.
  static bool asksForPatterns(String question) => RegExp(
    r'\b(pattern\w*|patroon|patronen|trigger\w*|anything obvious|'
    r'iets opvallends|(worse|better|erger|slechter|beter) (after|na))\b',
  ).hasMatch(TextUtils.normalize(question));

  static ReadingKind? _readingIn(String n) {
    if (_bloodPressure.hasMatch(n)) return ReadingKind.bloodPressure;
    if (_pulse.hasMatch(n)) return ReadingKind.pulse;
    if (_glucose.hasMatch(n)) return ReadingKind.glucose;
    if (_temperature.hasMatch(n)) return ReadingKind.temperature;
    return null;
  }

  static bool namesComplaint(String n) => HealthDomain.values.any(
    (d) =>
        d != HealthDomain.general &&
        d.keywords.any(
          (k) =>
              k.length > 3 &&
              RegExp('\\b${RegExp.escape(TextUtils.normalize(k))}').hasMatch(n),
        ),
  );

  /// The words that say what is asked about, without the question and
  /// period words: "hoe vaak had ik hoofdpijn deze maand" → "hoofdpijn".
  static String _subjectText(String n) => n
      .replaceAll(_trend, ' ')
      .replaceAll(_periodWords, ' ')
      .replaceAll(_questionWords, ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static final RegExp _questionWords = RegExp(
    r"\b(how many|how often|how much|number of|when did i last|when did i|"
    r"when was|the last time|last time|most recent|what was|what is|average|"
    r"days?|times?|did|do|i|i've|ive|had|have|has|my|me|the|a|an|of|with|"
    r"was|were|in|on|get|got|log|logged|take|took|taken|last|latest|"
    r"hoeveel|hoe vaak|hoe veel|aantal|wanneer|voor het laatst|het laatst|"
    r"laatste keer|laatste|dagen|dag|keer|had|heb|ik|mijn|mn|de|het|een|met|"
    r"was|nam|genomen|gemiddeld\w*|wat|is)\b",
  );

  static final RegExp _periodWords = RegExp(
    r'\b(today|yesterday|this|last|past|week|weeks|month|months|year|since|'
    r'vandaag|gisteren|deze|dit|vorige|afgelopen|week|weken|maand|maanden|'
    r'jaar|sinds|\d+|appointment|afspraak|visit|bezoek|'
    r'jan\w*|feb\w*|mar\w*|maa\w*|apr\w*|may|mei|jun\w*|jul\w*|aug\w*|'
    r'sep\w*|oct\w*|okt\w*|nov\w*|dec\w*)\b',
  );

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  static const Map<String, int> _months = {
    'jan': 1,
    'feb': 2,
    'mar': 3,
    'maa': 3,
    'apr': 4,
    'may': 5,
    'mei': 5,
    'jun': 6,
    'jul': 7,
    'aug': 8,
    'sep': 9,
    'oct': 10,
    'okt': 10,
    'nov': 11,
    'dec': 12,
  };

  static int? _month(String word) {
    if (word.length < 3) return null;
    final m = _months[word.substring(0, 3)];
    if (m == null) return null;
    // "march", "maart", "mar", "dec": a month name, not "mark" or "decide".
    const full = {
      'january', 'januari', 'february', 'februari', 'march', 'maart', //
      'april', 'may', 'mei', 'june', 'juni', 'july', 'juli', 'august',
      'augustus', 'september', 'october', 'oktober', 'november',
      'december',
    };
    return word.length <= 4 || full.contains(word) ? m : null;
  }

  static final RegExp _sinceDate = RegExp(
    r'\b(?:since|sinds|from|vanaf)\s+(?:(\d{1,2})\s+([a-z]+)|([a-z]+)\s+(\d{1,2})'
    r'|(\d{1,2})[-/](\d{1,2}))\b',
  );
  static final RegExp _lastN = RegExp(
    r'\b(?:last|past|afgelopen|laatste)\s+(\d+)\s+(days?|weeks?|months?|'
    r'dagen|dag|weken|week|maanden|maand)\b',
  );

  static ({DateTime from, DateTime to, String key, Map<String, String> args})?
  _periodIn(String n, {required DateTime now, DateTime? lastVisit}) {
    final today = _day(now);
    ({DateTime from, DateTime to, String key, Map<String, String> args}) p(
      DateTime from,
      String key, {
      DateTime? to,
      Map<String, String> args = const {},
    }) => (from: from, to: to ?? now, key: key, args: args);

    if (RegExp(
          r'\b(since|sinds) (my|mijn|mn|the|de) (last )?(laatste )?'
          r'(appointment|visit|afspraak|bezoek|consult)',
        ).hasMatch(n) &&
        lastVisit != null) {
      return p(_day(lastVisit), 'since_visit');
    }
    final since = _sinceDate.firstMatch(n);
    if (since != null) {
      int? day, month;
      if (since.group(1) != null) {
        day = int.tryParse(since.group(1)!);
        month = _month(since.group(2)!);
      } else if (since.group(3) != null) {
        month = _month(since.group(3)!);
        day = int.tryParse(since.group(4)!);
      } else {
        day = int.tryParse(since.group(5)!);
        month = int.tryParse(since.group(6)!);
      }
      if (day != null && month != null && month >= 1 && month <= 12) {
        var from = DateTime(now.year, month, day);
        if (from.isAfter(now)) from = DateTime(now.year - 1, month, day);
        return p(from, 'since', args: {'date': '$day/$month'});
      }
    }
    final lastN = _lastN.firstMatch(n);
    if (lastN != null) {
      final count = int.parse(lastN.group(1)!);
      final unit = lastN.group(2)!;
      if (unit.startsWith('d')) {
        return p(
          today.subtract(Duration(days: count - 1)),
          'last_days',
          args: {'n': '$count'},
        );
      }
      if (unit.startsWith('w')) {
        return p(
          today.subtract(Duration(days: count * 7 - 1)),
          'last_weeks',
          args: {'n': '$count'},
        );
      }
      return p(
        DateTime(now.year, now.month - count, now.day + 1),
        'last_months',
        args: {'n': '$count'},
      );
    }
    final monday = today.subtract(Duration(days: today.weekday - 1));
    if (RegExp(r'\b(today|vandaag)\b').hasMatch(n)) return p(today, 'today');
    if (RegExp(r'\b(yesterday|gisteren)\b').hasMatch(n)) {
      return p(
        today.subtract(const Duration(days: 1)),
        'yesterday',
        to: today.subtract(const Duration(microseconds: 1)),
      );
    }
    if (RegExp(r'\b(last week|vorige week)\b').hasMatch(n)) {
      return p(
        monday.subtract(const Duration(days: 7)),
        'last_week',
        to: monday.subtract(const Duration(microseconds: 1)),
      );
    }
    // "This week" on a Monday means the week behind them, not one day:
    // the last 7 days, said as such.
    if (RegExp(
      r'\b(past week|afgelopen week|this week|deze week)\b',
    ).hasMatch(n)) {
      return p(
        today.subtract(const Duration(days: 6)),
        'last_days',
        args: const {'n': '7'},
      );
    }
    if (RegExp(r'\b(this month|deze maand)\b').hasMatch(n)) {
      return p(DateTime(now.year, now.month), 'this_month');
    }
    if (RegExp(r'\b(last month|vorige maand)\b').hasMatch(n)) {
      return p(
        DateTime(now.year, now.month - 1),
        'last_month',
        to: DateTime(
          now.year,
          now.month,
        ).subtract(const Duration(microseconds: 1)),
      );
    }
    if (RegExp(r'\b(past month|afgelopen maand)\b').hasMatch(n)) {
      return p(
        today.subtract(const Duration(days: 29)),
        'last_days',
        args: const {'n': '30'},
      );
    }
    if (RegExp(r'\b(this year|dit jaar)\b').hasMatch(n)) {
      return p(DateTime(now.year), 'this_year');
    }
    return null;
  }
}

/// What a data question asks for.
enum DataAsk { count, last, average, highest, trend }

/// What a data question is about.
enum DataSubject { complaint, medicine, reading, level, entries }

/// A question about the user's own journal, worked out by
/// [QuestionRouter.dataQuery].
class DataQuery {
  const DataQuery({
    required this.ask,
    required this.subject,
    required this.text,
    required this.subjectText,
    required this.from,
    required this.to,
    required this.periodKey,
    this.periodArgs = const {},
    this.reading,
    this.level,
    this.medicineClasses = const [],
  });

  final DataAsk ask;
  final DataSubject subject;

  /// The question as written.
  final String text;

  /// The question without its question and period words ("hoofdpijn").
  final String subjectText;

  final DateTime from;
  final DateTime to;

  /// The period's translation key under questions.period, with its
  /// arguments.
  final String periodKey;
  final Map<String, String> periodArgs;

  final ReadingKind? reading;

  /// "energy", "mood" or "sleep".
  final String? level;

  /// "triptan", "painkiller": classes named in the question.
  final List<String> medicineClasses;

  /// This query with another ask or period.
  DataQuery copyWith({
    DataAsk? ask,
    DateTime? from,
    DateTime? to,
    String? periodKey,
    Map<String, String>? periodArgs,
  }) => DataQuery(
    ask: ask ?? this.ask,
    subject: subject,
    text: text,
    subjectText: subjectText,
    from: from ?? this.from,
    to: to ?? this.to,
    periodKey: periodKey ?? this.periodKey,
    periodArgs: periodArgs ?? this.periodArgs,
    reading: reading,
    level: level,
    medicineClasses: medicineClasses,
  );

  @override
  String toString() =>
      'DataQuery($ask, $subject, $periodKey $periodArgs, '
      '"$subjectText"${reading == null ? '' : ', $reading'}'
      '${level == null ? '' : ', $level'}'
      '${medicineClasses.isEmpty ? '' : ', $medicineClasses'})';
}
