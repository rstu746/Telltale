import 'dart:async';
import 'package:advice_log/services/timings.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/services/symptom_details.dart';
import 'package:advice_log/services/body_map/body_marks.dart';
import 'package:advice_log/services/body_map/map_questions.dart';
import 'package:advice_log/services/symptom_log.dart';
import 'package:advice_log/services/appointment_prep.dart';
import 'package:advice_log/services/data_answers.dart';
import 'package:advice_log/services/question_context.dart';
import 'package:advice_log/services/question_router.dart';
import 'package:flutter/foundation.dart';
import 'package:clock/clock.dart';
import 'package:intl/intl.dart';
import 'package:advice_log/services/tag_labels.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/models/classification.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/chat_with_messages.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/message.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/alarm_review.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/entry_settling.dart';
import 'package:advice_log/services/complaint_severity.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:advice_log/services/complaint_finder.dart';
import 'package:advice_log/services/conditions.dart';
import 'package:advice_log/services/entry_receipt.dart';
import 'package:advice_log/services/entry_change.dart';
import 'package:advice_log/services/entry_corrections.dart';
import 'package:advice_log/services/entry_pieces.dart';
import 'package:advice_log/services/medicine_mentions.dart';
import 'package:advice_log/services/piece_edits.dart';
import 'package:advice_log/services/patterns/quick_things.dart';
import 'package:advice_log/services/patterns/spotted_patterns.dart';
import 'package:advice_log/services/patterns/things.dart';
import 'package:advice_log/services/user_words.dart';
import 'package:advice_log/services/good_day.dart';
import 'package:advice_log/services/training_soreness.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/services/journal_exercise.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/first_line.dart';
import 'package:advice_log/services/llm/ai_engine_router.dart';
import 'package:advice_log/services/crisis_follow_up.dart';
import 'package:advice_log/services/mood_support.dart';
import 'package:advice_log/services/packs/migraine.dart';
import 'package:advice_log/services/patterns/thing_reader.dart';
import 'package:advice_log/services/period_summary.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/services/levels.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:advice_log/services/similarity_service.dart';

/// The reply to a message failed. The message is stored in [chatId] (a new
/// entry when it was the first), ready for ChatRepository.retryReply.
class ReplyFailedException implements Exception {
  const ReplyFailedException(this.chatId, this.cause);

  final String chatId;
  final Object cause;

  @override
  String toString() => 'Reply failed for $chatId: $cause';
}

class ChatTurnResult {
  final ChatWithMessages chat;
  final List<RelatedEntry> related;
  final SafetyLevel safety;

  /// Which assistant produced the reply.
  final AiMode mode;

  const ChatTurnResult({
    required this.chat,
    required this.related,
    required this.safety,
    required this.mode,
  });
}

/// One turn as it passes through the steps of [ChatRepository]: what the
/// user sent, and what each step found for the next.
class ChatTurn {
  ChatTurn({
    required this.chat,
    required this.userMessage,
    required this.languageCode,
    this.isNewEntry = false,
    this.earlier,
    this.keysBefore = const {},
    this.onPartial,
    this.retry = false,
    this.replaces,
  });

  /// The entry, as the steps change it.
  Chat chat;
  final Message userMessage;
  final String languageCode;

  /// Whether this is the entry's first message.
  final bool isNewEntry;

  /// The earlier entry a first message continues ("ankle is better").
  final Chat? earlier;

  /// The complaints the entry had before this message.
  final Set<String> keysBefore;
  final void Function(String partial)? onPartial;

  /// Answering again after the reply failed.
  final bool retry;

  /// The first reply this one takes the place of: the entry's words were
  /// corrected.
  final String? replaces;

  String get content => userMessage.content;

  /// How the earlier entry is going, when this message updates it.
  FollowUpOutcome? outcome;

  /// The entry's messages, this one included.
  List<Message> history = const [];
  SafetyLevel safety = SafetyLevel.none;

  /// How urgent this message alone is.
  SafetyLevel alarmNow = SafetyLevel.none;
  List<RecentEntry> recent = const [];
  List<RelatedEntry> related = const [];
  AssistantReply? reply;
  String? courseNote;
  String? readingsNote;

  /// Where to get support, when low mood keeps coming back (once a day).
  String? moodNote;

  /// The entries with a remark about suicide or self-harm this reply is
  /// the check on, and whether it has the crisis lines.
  List<String> crisis = const [];
  bool crisisInReply = false;

  /// What the user wrote in the entry, oldest first.
  List<String> get userWords => [
    for (final m in history)
      if (m.isByUser) m.content,
  ];
}

class ChatRepository {
  ChatRepository(
    this._assistant,
    this._settings, {
    AiMode Function()? aiMode,
    String? Function()? healthContext,
    this._onEntryLogged,
    this._onEntryDeleted,
    SafetyService? safety,
    SimilarityService? similarity,
  }) : _aiMode = aiMode ?? (() => AiMode.guided),
       _healthContext = healthContext ?? (() => null),
       _safety = safety ?? SafetyService(),
       _similarity = similarity ?? SimilarityService();

  final AiMode Function() _aiMode;

  /// Summary of recent device health data (Apple Health / Health Connect).
  final String? Function() _healthContext;

  /// Called once a new entry is classified (e.g. to plan a follow-up).
  final void Function(Chat chat)? _onEntryLogged;

  /// Called after an entry is deleted (e.g. to cancel its follow-up).
  final Future<void> Function(String chatId)? _onEntryDeleted;

  final AssistantService _assistant;
  final SettingsRepository _settings;
  final SafetyService _safety;
  final SimilarityService _similarity;

  /// The assistant that will answer the next message.
  AiMode get aiMode => _aiMode();

  /// Whether a language model (on-device or cloud) is available.
  bool get hasModel => _assistant.hasModel;
  String get modelName => _assistant.modelName;

  // ----------------------------------------------------------------- queries

  Future<List<Chat>> getAllChats() async => Database.getAllChats();

  Future<List<Chat>> searchChats(String query) async =>
      Database.searchChats(query);

  Future<ChatWithMessages> getChatWithMessages(String chatId) async {
    final chat = Database.getChatById(chatId);
    if (chat == null) {
      throw Exception('Chat not found');
    }
    final messages = Database.getMessagesForChat(chatId);
    return ChatWithMessages(chat: chat, messages: messages);
  }

  /// The urgent-help banner stays for the whole entry once something
  /// alarming was described, until the user says it wasn't an emergency
  /// (AlarmReview).
  SafetyLevel safetyFor(ChatWithMessages chat) => _safety.assessAll(
    chat.messages.where((m) => m.isByUser).map((m) => m.content),
    clearedUpTo: AlarmReview.clearedUpTo(chat.chat.id),
  );

  /// The dated note on an entry whose alarm the user cleared ("On 3 Dec
  /// you marked the alarm in this entry as not an emergency"). Shown on
  /// the entry, never in the report.
  String? alarmNote(String chatId, {String? locale}) {
    final r = AlarmReview.of(chatId);
    if (r == null ||
        r.status != AlarmStatus.no && r.status != AlarmStatus.dismissed) {
      return null;
    }
    return _assistant.alarmNote(
      dismissed: r.status == AlarmStatus.dismissed,
      date: DateFormat('d MMM y', locale).format(r.at),
    );
  }

  /// "This wasn't an emergency": the alarm in the entry's messages so far
  /// comes off the report, the list for the doctor and the counts; a
  /// dated note stays on the entry. A remark about suicide or self-harm
  /// is never cleared.
  Future<ChatWithMessages> dismissAlarm(String chatId) async {
    final own = Database.getMessagesForChat(
      chatId,
    ).where((m) => m.isByUser).length;
    await AlarmReview.dismiss(chatId, own);
    return getChatWithMessages(chatId);
  }

  /// The complaints of the entries since [since] on one timeline, read
  /// with what the user wrote in each ("still", "again").
  ComplaintTimeline timeline({DateTime? since}) => ComplaintTimeline(
    [
      for (final c in Database.getAllChats())
        if (since == null || c.createdAt.isAfter(since)) c,
    ],
    textOf: userWords,
    alarmed: isAlarm,
  );

  /// What the user wrote in [chat], message by message: the timeline reads
  /// this in the chat, Insights and the report alike, so they agree
  /// ("still", "again"). Each complaint is judged by the message that first
  /// named it ("sleep is still a disaster" in the second message); a
  /// next-day "Update: …" note doesn't count, but an entry the user
  /// starts with "Update:" does.
  String userWords(Chat chat) => PeriodFacts.ownMessages(
    Database.getMessagesForChat(chat.id),
  ).map((m) => m.content.trim()).join(ComplaintTimeline.messageBreak);

  /// The rating the user gave [chat]'s main complaint, typed or tapped; null
  /// when they gave none (never the app's estimate from the words).
  int? givenSeverity(Chat chat) =>
      ComplaintSeverity.givenFor(chat, userWords(chat));

  static final RegExp _scaleQuestion = RegExp(
    r'\b(1|one|een)\s*(-|–|to|tot|and|en)\s*10\b|\bout of (10|ten)\b|'
    r'/\s*10\b|\bscale\b|\bschaal\b|\buit de 10\b|\bvan de 10\b',
    caseSensitive: false,
  );

  /// Whether [reply] asked for a rating from 1 to 10, so a bare number in
  /// the next message is that rating ("On a scale from 1 to 10...", "op
  /// een schaal van 1 tot 10"). Not any "10" ("10 minutes", "2010").
  @visibleForTesting
  static bool asksForScale(String reply) => _scaleQuestion.hasMatch(reply);

  /// Whether urgent help was advised in [chat] (it then stands on its own
  /// on the timeline).
  bool isAlarm(Chat chat) => alarmOf(chat) != null;

  /// The readings written in [entries] ("bloeddruk 148/92", "pols 71"),
  /// each with its entry's time, oldest first. Nothing is stored for them:
  /// they are read from what the user wrote. A child's are left out.
  List<Reading> readingsIn(Iterable<Chat> entries) => Readings.fromEntries(
    entries,
    textOf: userWords,
    skip: (c) => _safety.aboutChild(userWords(c)),
  );

  /// The user's readings in their entries other than [chatId], up to now,
  /// oldest first: what a new reading is compared with.
  List<Reading> earlierReadings(String chatId) {
    final now = clock.now();
    return [
      for (final r in readingsIn([
        for (final c in Database.getAllChats())
          if (c.id != chatId) c,
      ]))
        if (!r.at!.isAfter(now)) r,
    ];
  }

  /// Entries in which something alarming was described, for the doctor
  /// report.
  List<Chat> alarmsIn(Iterable<Chat> entries) => [
    for (final c in entries)
      if (alarmOf(c) != null) c,
  ];

  /// What was alarming in [chat]: "emergency", "crisis" or "child" (a child
  /// who needs a doctor today), with the user's own words that raised it.
  ({String kind, String words})? alarmOf(Chat chat) {
    final said = [
      for (final m in Database.getMessagesForChat(chat.id))
        if (m.isByUser) m.content,
    ];
    // An alarm the user said they no longer have, or wasn't an emergency.
    final clearedUpTo = AlarmReview.clearedUpTo(chat.id);
    for (final (i, text) in said.indexed) {
      final level = _safety.assessAll([
        text,
      ], clearedUpTo: i < clearedUpTo ? 1 : 0);
      if (level == SafetyLevel.crisis) return (kind: 'crisis', words: text);
      if (level == SafetyLevel.emergency) {
        return (kind: 'emergency', words: text);
      }
    }
    final all = said.join('\n');
    if (_safety.aboutChild(all) && _safety.childNeedsDoctorToday(all)) {
      return (
        kind: 'child',
        words: said.firstWhere(
          _safety.childNeedsDoctorToday,
          orElse: () => said.first,
        ),
      );
    }
    return null;
  }

  /// Entries of the last few days with a remark about suicide or self-harm
  /// that the app hasn't checked in about yet, newest first; not [except].
  List<Chat> crisisToCheck({String? except, DateTime? now}) {
    final at = now ?? clock.now();
    final done = CrisisFollowUp.checked;
    return [
      for (final c in Database.getAllChats())
        if (c.id != except &&
            CrisisFollowUp.due(c, at, done: done) &&
            alarmOf(c)?.kind == 'crisis')
          c,
    ]..sort((a, b) => b.lastActivity.compareTo(a.lastActivity));
  }

  /// The user said how they are after such a remark (Today's card): the
  /// update goes in that entry, and the app doesn't ask again.
  Future<void> answerCrisisCheck(String chatId, String note) async {
    await addFollowUp(chatId, note);
    await CrisisFollowUp.markChecked([chatId]);
  }

  /// The first reply of [chatId] is on screen. When it asks how they are
  /// after such a remark, or gives the crisis lines, that counts as
  /// checked from now on: never because it was only stored.
  Future<void> crisisCheckShown(String chatId) async {
    final check = EntryCorrections.crisisCheckOf(chatId);
    if (!check.inReply) return;
    final done = CrisisFollowUp.checked;
    final open = check.about.where((id) => !done.contains(id));
    if (open.isNotEmpty) await CrisisFollowUp.markChecked(open);
  }

  static String _today() {
    final now = clock.now();
    return '${now.year}-${now.month}-${now.day}';
  }

  /// Which support line is due for low mood in [chat] ("days" or
  /// "weeks"), at most once a day. A corrected entry ([replaces]) that had
  /// it keeps it, as long as its words still ask for it.
  String? _moodSupportDue(Chat chat, String words, {String? replaces}) {
    final had = replaces != null && _assistant.saysMoodSupport(replaces);
    if (!had && Database.getSetting<String>(MoodSupport.dayKey) == _today()) {
      return null;
    }
    // Seen from the entry's own day.
    final at = replaces == null ? clock.now() : chat.createdAt;
    final since = at.subtract(MoodSupport.period);
    final until = Days.add(Days.start(at), 1);
    return MoodSupport.due(
      now: (at, words),
      earlier: [
        for (final c in Database.getAllChats())
          if (c.id != chat.id &&
              c.createdAt.isAfter(since) &&
              c.createdAt.isBefore(until))
            (c.createdAt, userWords(c)),
      ],
    );
  }

  /// What a first reply gave about support, once it is stored.
  Future<void> _keepCare(ChatTurn turn) async {
    final id = turn.chat.id;
    if (turn.crisis.isNotEmpty ||
        EntryCorrections.crisisCheckOf(id).about.isNotEmpty) {
      await EntryCorrections.setCrisisCheck(
        id,
        turn.crisis,
        inReply: turn.crisisInReply,
      );
    }
    if (turn.moodNote != null) {
      await Database.setSetting(MoodSupport.dayKey, _today());
    } else if (turn.replaces case final old?
        when _assistant.saysMoodSupport(old) &&
            Database.getSetting<String>(MoodSupport.dayKey) == _today()) {
      // Today's line went with the corrected words: it can come back.
      await Database.setSetting(MoodSupport.dayKey, null);
    }
  }

  /// Which remarks a first reply checks on. A corrected entry keeps the
  /// check it had, unless what was written then is no such remark any more.
  List<String> _crisisFor(ChatTurn turn) {
    final id = turn.chat.id;
    if (turn.isNewEntry) {
      return [for (final c in crisisToCheck(except: id)) c.id];
    }
    if (turn.replaces == null) return const [];
    return [
      for (final about in EntryCorrections.crisisCheckOf(id).about)
        if (Database.getChatById(about) case final c
            when c == null || alarmOf(c)?.kind == 'crisis')
          about,
    ];
  }

  /// What reads like a complaint but is not one: a good night ("slept
  /// pretty well") is not poor sleep, and muscles sore from training
  /// ("legs are sore from the gym") are noted as muscle soreness, not leg
  /// or back pain, until the user answers the card that asks (the pain
  /// topics are kept aside for that). Read from everything the user wrote
  /// in the entry, so a bad night or real pain in another message keeps
  /// the complaint.
  Future<Chat> _notComplaints(Chat chat, String languageCode) async {
    final words = userWords(chat);
    final sleptWell = GoodDay.sleptWell(words);
    // Once the user said it is pain or an injury, it stays a complaint.
    final sore =
        !SorenessCheck.isPain(chat.id) && TrainingSoreness.describes(words);
    if (!sleptWell && !sore) return chat;
    if (sore) {
      await SorenessCheck.rememberSetAside(chat.id, [
        for (final t in chat.topics)
          if (t.domain == HealthDomain.pain || t.domain == HealthDomain.injury)
            t,
      ]);
    }
    final poorSleep = {
      '',
      'Poor sleep',
      TagLabels.localize('Poor sleep', languageCode),
    };
    final soreness = TagLabels.localize('Muscle soreness', languageCode);
    final kept = <Topic>[
      for (final t in chat.topics)
        if (!(sleptWell &&
                t.domain == HealthDomain.sleep &&
                poorSleep.contains(t.tag)) &&
            !(sore &&
                (t.domain == HealthDomain.pain ||
                    t.domain == HealthDomain.injury)) &&
            t.domain != HealthDomain.general)
          t,
      if (sore &&
          !chat.topics.any(
            (t) => t.domain == HealthDomain.fitness && t.tag == soreness,
          ))
        Topic(HealthDomain.fitness, soreness),
    ];
    if (kept.length == chat.topics.length && kept.every(chat.topics.contains)) {
      return chat;
    }
    final main = kept.firstOrNull ?? const Topic(HealthDomain.general, '');
    final updated = chat.copyWith(
      domainId: main.domain.id,
      tag: main.tag,
      otherTopics: kept.skip(1).toList(),
    );
    await Database.updateChat(updated);
    return updated;
  }

  /// Adds a good day ("felt calm all day", "goede dag") and training
  /// ("great run", "gym session") to [chat]; on an entry with no complaint
  /// it becomes the main topic.
  Future<Chat> _noteGood(Chat chat, String content, String languageCode) async {
    if (!chat.isClassified || chat.classificationConfirmed) return chat;
    chat = await _notComplaints(chat, languageCode);
    // "Went for a PB and rolled my ankle": not a good day.
    final good = ComplaintFinder.describesIncident(content)
        ? null
        : GoodDay.labelFor(content);
    final found = JournalExercise.find(content);
    // A day of bricklaying counts as moving (Exercise tab), but it is work,
    // not sport or training: no fitness topic on the entry.
    final done = [
      for (final d in found)
        if (d.$1 != Activity.work) d,
    ];
    final onlyWork = found.isNotEmpty && done.isEmpty;
    // The activity by name ("Walking", "Football"), not "Workout".
    final activityTag = TagLabels.localize(
      done.firstOrNull?.$1.tag ?? 'Workout',
      languageCode,
    );
    final generic = {
      'Workout',
      TagLabels.localize('Workout', languageCode),
      '',
    };
    if (onlyWork &&
        chat.topics.length > 1 &&
        chat.topics.any(
          (t) => t.domain == HealthDomain.fitness && generic.contains(t.tag),
        )) {
      final kept = [
        for (final t in chat.topics)
          if (!(t.domain == HealthDomain.fitness && generic.contains(t.tag))) t,
      ];
      chat = chat.copyWith(
        domainId: kept.first.domain.id,
        tag: kept.first.tag,
        otherTopics: kept.skip(1).toList(),
      );
      await Database.updateChat(chat);
    }
    if (done.isNotEmpty &&
        chat.topics.any(
          (t) => t.domain == HealthDomain.fitness && generic.contains(t.tag),
        )) {
      final named = [
        for (final t in chat.topics)
          t.domain == HealthDomain.fitness && generic.contains(t.tag)
              ? Topic(HealthDomain.fitness, activityTag)
              : t,
      ];
      chat = chat.copyWith(
        tag: named.first.tag,
        otherTopics: named.skip(1).toList(),
      );
      await Database.updateChat(chat);
    }
    final add = <Topic>[
      if (done.isNotEmpty && !chat.hasDomain(HealthDomain.fitness))
        Topic(HealthDomain.fitness, activityTag),
      if (good != null && !chat.hasDomain(HealthDomain.wellbeing))
        Topic(HealthDomain.wellbeing, TagLabels.localize(good, languageCode)),
    ];
    if (add.isEmpty) return chat;
    final noComplaint = chat.domain == HealthDomain.general;
    var topics = noComplaint
        ? [...add, ...chat.otherTopics]
        : [...chat.topics, ...add];
    // "Feeling pretty good today, gym and a walk": the entry is about the
    // good day; the training goes with it, not the other way round.
    final onlyGood = topics.every(
      (t) =>
          t.domain == HealthDomain.fitness ||
          t.domain == HealthDomain.wellbeing ||
          t.domain == HealthDomain.general,
    );
    if (good != null && onlyGood) {
      topics = [
        ...topics.where((t) => t.domain == HealthDomain.wellbeing),
        ...topics.where((t) => t.domain != HealthDomain.wellbeing),
      ];
    }
    final updated = chat.copyWith(
      domainId: topics.first.domain.id,
      tag: topics.first.tag,
      otherTopics: topics.skip(1).toList(),
    );
    await Database.updateChat(updated);
    return updated;
  }

  /// Remembers what the user corrected in an entry for the next ones: a
  /// body part they call pain rather than an injury (or the other way),
  /// and which complaints are part of a long-term condition.
  Future<void> _learnFrom(Chat before, Chat after) async {
    final kindBefore = {
      for (final t in before.topics)
        if (t.domain == HealthDomain.pain || t.domain == HealthDomain.injury)
          ComplaintCounts.keyOf(t): t.domain,
    };
    for (final t in after.topics) {
      final key = ComplaintCounts.keyOf(t);
      final was = kindBefore[key];
      if (was != null && was != t.domain) {
        await Conditions.rememberKind(
          key,
          t.domain == HealthDomain.pain ? HealthDomain.pain : null,
        );
      }
      final linked = after.conditionLinks[key];
      if (linked != before.conditionLinks[key]) {
        await Conditions.rememberLink(key, linked);
      }
    }
  }

  /// Applies the user's earlier corrections and condition links to
  /// [chat]'s complaints (not when they set this entry's topics themselves).
  Future<Chat> _applyLearned(
    Chat chat,
    String content,
    String languageCode,
  ) async {
    if (!chat.isClassified || chat.classificationConfirmed) return chat;
    final learned = Conditions.apply(
      chat.topics,
      content,
      languageCode: languageCode,
    );
    // The user's own words, taught on the receipt ("my cramps" are
    // Period cramps).
    final topics = UserWords.apply(learned.topics, content);
    final links = {...learned.links, ...chat.conditionLinks};
    final same =
        topics.length == chat.topics.length &&
        [
          for (var i = 0; i < topics.length; i++) topics[i] == chat.topics[i],
        ].every((b) => b) &&
        links.length == chat.conditionLinks.length;
    if (same) return chat;
    final updated = chat.copyWith(
      domainId: topics.first.domain.id,
      tag: topics.first.tag,
      otherTopics: topics.skip(1).toList(),
      conditionLinks: links,
    );
    await Database.updateChat(updated);
    return updated;
  }

  /// Text used to compare entries: title, tag and everything the user wrote.
  Map<String, String> entryDocuments() {
    return {
      for (final chat in Database.getAllChats())
        chat.id: [
          chat.title,
          chat.tag ?? '',
          // Follow-up notes ("Update: better today") are the same in every
          // entry and would make unrelated entries look alike.
          ...PeriodFacts.ownMessages(
            Database.getMessagesForChat(chat.id),
          ).map((m) => m.content),
        ].join(' '),
    };
  }

  /// Other entries from the last [days] days, newest first, so the
  /// assistant can connect today's messages ("still tired") with earlier
  /// ones ("slept badly, I have a cold").
  List<RecentEntry> recentEntries(
    String chatId, {
    int days = 3,
    int limit = 5,
    DateTime? now,
  }) {
    final since = (now ?? clock.now()).subtract(Duration(days: days));
    final chats =
        Database.getAllChats()
            .where((c) => c.id != chatId && c.createdAt.isAfter(since))
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return [
      for (final c in chats.take(limit))
        RecentEntry(
          id: c.id,
          at: c.createdAt,
          tag: c.tag,
          text: AssistantService.shorten(
            c.summary ??
                Database.getMessagesForChat(c.id)
                    .where((m) => m.isByUser)
                    .map((m) => m.content.trim())
                    .join(' / '),
            220,
          ),
        ),
    ];
  }

  List<RelatedEntry> findRelated(String chatId) {
    final chat = Database.getChatById(chatId);
    if (chat == null) return const [];
    final docs = entryDocuments();
    return _similarity.findRelated(
      current: chat,
      currentText: docs[chat.id] ?? chat.title,
      candidates: Database.getAllChats().where((c) => c.id != chatId).toList(),
      documents: docs,
    );
  }

  // ------------------------------------------------------------- mutations

  Future<Chat> addChat(String title, {DateTime? at}) async {
    return await Database.createChat(title: title, createdAt: at);
  }

  Future<Message> addMessage(
    String chatId,
    String content, {
    String? inResponseToId,
    DateTime? at,
  }) async {
    return Database.createMessage(
      chatId: chatId,
      content: content,
      isByUser: true,
      inResponseToId: inResponseToId,
      timestamp: at,
    );
  }

  Future<Message> addAIResponse(
    String chatId,
    String content, {
    required String inResponseToId,
  }) async {
    return Database.createMessage(
      chatId: chatId,
      content: content,
      isByUser: false,
      inResponseToId: inResponseToId,
    );
  }

  /// Runs one conversational turn: stores the user's message, classifies the
  /// entry (first message only), looks up related entries and gets a reply.
  ///
  /// Creates a new entry when [chatId] is null; [at] dates a new entry on
  /// a missed day written later (it is then never an update of another).
  ///
  /// Never waits for a model: the entry is classified by the built-in
  /// lists and answered with the built-in reply, the same as without a
  /// model installed. What the models add (a complaint the lists missed,
  /// the things for the patterns, the order of the detail questions) comes
  /// later, in the background ([refined]). [onPartial] is kept for callers
  /// that show a reply while it is written.
  Future<ChatTurnResult> sendMessage({
    String? chatId,
    required String content,
    required String languageCode,
    void Function(String partial)? onPartial,
    DateTime? at,
    List<String> things = const [],
  }) => Timings.measure(
    TimingKind.save,
    () => Database.alongside(
      () => _sendMessage(
        chatId: chatId,
        content: content,
        languageCode: languageCode,
        onPartial: onPartial,
        at: at,
        things: things,
      ),
      chatId: chatId,
    ),
  );

  Future<ChatTurnResult> _sendMessage({
    String? chatId,
    required String content,
    required String languageCode,
    void Function(String partial)? onPartial,
    DateTime? at,
    List<String> things = const [],
  }) async {
    final isNewEntry = chatId == null;
    final backdated = isNewEntry && at != null;
    final earlier = isNewEntry && !backdated
        ? await _updateTarget(content, Database.getAllChats())
        : null;
    final chat = chatId == null
        ? await addChat(
            AssistantService.fallbackTitle(content),
            at: backdated ? at : null,
          )
        : Database.getChatById(chatId);
    if (chat == null) throw Exception('Chat not found');
    // Tapped on the Write sheet ("little water", "short night"): kept with
    // the entry before anything reads it, so the patterns and questions
    // know.
    if (isNewEntry && things.isNotEmpty) {
      await EntryThings.setTapped(chat.id, things);
    }

    // The complaints the entry already had, to tell which a later message
    // adds.
    final keysBefore = {for (final t in chat.topics) ComplaintCounts.keyOf(t)};
    final userMessage = await addMessage(
      chat.id,
      content,
      at: backdated ? at : null,
    );
    if (isNewEntry) await FirstLine.stored(content);
    // "energie 1/10", "slaap 4/10": the day's levels, not a complaint's
    // severity. Not for a child's entry: the check-in is the user's own.
    if (!_safety.aboutChild(content)) {
      final levels = Levels.read(content);
      await CheckInRepository().saveLevels(
        userMessage.timestamp,
        mood: levels.mood,
        energy: levels.energy,
        sleep: levels.sleep,
      );
    }
    try {
      return await _answer(
        chat,
        userMessage,
        isNewEntry: isNewEntry,
        earlier: earlier,
        keysBefore: keysBefore,
        languageCode: languageCode,
        onPartial: onPartial,
      );
    } catch (e) {
      // The entry and the message stay; "Try again" answers that message
      // (retryReply), so nothing is left without a reply or stored twice.
      throw ReplyFailedException(chat.id, e);
    }
  }

  /// "Ankle is way better today" continues the entry about the ankle: it
  /// gets an entry of its own (the day counts, questions get answered),
  /// linked to the earlier one, which records the update.
  Future<Chat?> _updateTarget(String content, List<Chat> candidates) async =>
      _safety.assess(content) == SafetyLevel.none &&
          !_safety.aboutChild(content)
      ? await _assistant.updateTarget(content, candidates)
      : null;

  /// Whether the last message is the user's and still has no reply. A
  /// follow-up note ("Update: better today") never gets one.
  static bool awaitsReply(List<Message> messages) {
    final last = messages.lastOrNull;
    if (last == null || !last.isByUser) return false;
    final first = messages.where((m) => m.isByUser).length == 1;
    return !PeriodFacts.isNote(last, first: first);
  }

  /// Answers the last message of [chatId] again after its reply failed,
  /// without storing the message a second time. Steps that already ran
  /// (classification, the update on an earlier entry) are not repeated.
  Future<ChatTurnResult> retryReply({
    required String chatId,
    required String languageCode,
    void Function(String partial)? onPartial,
  }) => Database.alongside(
    () => _retryReply(
      chatId: chatId,
      languageCode: languageCode,
      onPartial: onPartial,
    ),
    chatId: chatId,
  );

  Future<ChatTurnResult> _retryReply({
    required String chatId,
    required String languageCode,
    void Function(String partial)? onPartial,
  }) async {
    final chat = Database.getChatById(chatId);
    if (chat == null) throw Exception('Chat not found');
    final messages = Database.getMessagesForChat(chatId);
    final last = messages.lastOrNull;
    if (last == null || !awaitsReply(messages)) {
      // Already answered: nothing to do.
      final current = await getChatWithMessages(chatId);
      return ChatTurnResult(
        chat: current,
        related: findRelated(chatId),
        safety: safetyFor(current),
        mode: aiMode,
      );
    }
    final isNewEntry = messages.where((m) => m.isByUser).length == 1;
    final continues = chat.continuesId == null
        ? null
        : Database.getChatById(chat.continuesId!);
    final earlier = !isNewEntry
        ? null
        : chat.isClassified
        ? continues
        : await _updateTarget(last.content, [
            for (final c in Database.getAllChats())
              if (c.id != chatId) c,
          ]);
    try {
      return await _answer(
        chat,
        last,
        isNewEntry: isNewEntry,
        earlier: earlier,
        keysBefore: isNewEntry
            ? const {}
            : {for (final t in chat.topics) ComplaintCounts.keyOf(t)},
        languageCode: languageCode,
        onPartial: onPartial,
        retry: true,
      );
    } catch (e) {
      throw ReplyFailedException(chatId, e);
    }
  }

  /// The steps of a turn once the user's message is stored, in order. Each
  /// reads and adds to the [ChatTurn] the earlier ones left.
  late final List<({String name, Future<void> Function(ChatTurn) run})> _steps =
      [
        // Classify a first message, or add what a later one says.
        (name: 'classify', run: _classifyStep),
        // What the user taught the app, good things, things to watch.
        (name: 'learn', run: _learnStep),
        // How urgent the entry and this message are.
        (name: 'safety', run: _safetyStep),
        // The answer itself.
        (name: 'reply', run: _replyStep),
        // Lines around it: going on or back again, readings kept.
        (name: 'timeline', run: _timelineStep),
        // Store the reply and what the card under it asks.
        (name: 'persist', run: _persistStep),
      ];

  /// The names of the steps of a turn, in the order they run.
  @visibleForTesting
  List<String> get turnSteps => [for (final s in _steps) s.name];

  /// Runs the step [name] of a turn on its own.
  @visibleForTesting
  Future<void> runTurnStep(String name, ChatTurn turn) =>
      _steps.firstWhere((s) => s.name == name).run(turn);

  /// The rest of a turn once [userMessage] is stored: classify or update
  /// the entry, then reply.
  Future<ChatTurnResult> _answer(
    Chat chat,
    Message userMessage, {
    required bool isNewEntry,
    required Chat? earlier,
    required Set<String> keysBefore,
    required String languageCode,
    void Function(String partial)? onPartial,
    bool retry = false,
  }) async {
    final turn = ChatTurn(
      chat: chat,
      userMessage: userMessage,
      isNewEntry: isNewEntry,
      earlier: earlier,
      keysBefore: keysBefore,
      languageCode: languageCode,
      onPartial: onPartial,
      retry: retry,
    );
    for (final step in _steps) {
      await step.run(turn);
    }
    return ChatTurnResult(
      chat: await getChatWithMessages(turn.chat.id),
      related: turn.related,
      safety: turn.safety,
      mode: switch (turn.reply?.location) {
        null => AiMode.guided,
        _ => AiMode.onDevice,
      },
    );
  }

  /// A first message classifies the entry (and records the update on an
  /// earlier one it continues); a later one can add complaints or a rating.
  Future<void> _classifyStep(ChatTurn turn) async {
    final chat = turn.chat;
    final earlier = turn.earlier;
    // On a retry of a first message that was already classified, the
    // update on the earlier entry was recorded then.
    if (turn.retry && chat.isClassified && earlier != null) {
      turn.outcome = PeriodFacts.outcomeOfText(turn.content);
    }
    if (turn.retry && turn.isNewEntry && chat.isClassified) {
      // Classified before the reply failed: nothing to add.
    } else if (!chat.isClassified) {
      await _classifyFirst(turn);
    } else if (!await _classifyAfterAnswer(turn)) {
      await _updateTopics(turn);
    }
  }

  /// The first reply asked something and this message answers it: the
  /// entry is classified again from everything the user wrote, instead of
  /// keeping the guess from the first message ("good breakfast, off to the
  /// gym" then "my knee was sore afterwards" is about the knee). Not when
  /// the user set the topics, urgent help was advised, or it is about a
  /// child: those keep the first classification and only add to it.
  /// Returns whether it classified.
  Future<bool> _classifyAfterAnswer(ChatTurn turn) async {
    var chat = turn.chat;
    if (chat.classificationConfirmed) return false;
    final messages = Database.getMessagesForChat(chat.id);
    if (!EntrySettling.answering(messages)) return false;
    final words = [
      for (final m in PeriodFacts.ownMessages(messages)) m.content,
    ];
    if (_safety.assessAll(words) != SafetyLevel.none ||
        _safety.aboutChild(words.join('\n'))) {
      return false;
    }
    final c = await _assistant.classify(
      words.join('\n'),
      languageCode: turn.languageCode,
      useModel: false,
    );
    // A rating asked for in the first reply ("7 van de 10") wins.
    final question = messages.lastWhere((m) => !m.isByUser).content;
    final rated = _assistant.ratedSeverity(
      turn.content,
      askedScale: asksForScale(question),
    );
    final topics = await _leadFirst(
      before: chat.topics,
      found: [Topic(c.domain, c.tag), ...c.others],
      firstWords: words.first,
      answer: turn.content,
      languageCode: turn.languageCode,
    );
    chat = chat.copyWith(
      domainId: topics.first.domain.id,
      tag: topics.first.tag,
      severity: rated ?? c.severity ?? chat.severity,
      symptoms: c.symptoms,
      otherTopics: Classification.cleanOthers(
        topics.first.domain,
        topics.skip(1).toList(),
        mainTag: topics.first.tag,
      ),
    );
    final earlier = chat.continuesId == null
        ? null
        : Database.getChatById(chat.continuesId!);
    if (earlier != null) chat = _sameEpisode(chat, earlier, turn.languageCode);
    await Database.updateChat(chat);
    // What the user taught the app applies to the first message too.
    turn.chat = await _applyLearned(chat, words.first, turn.languageCode);
    _onEntryLogged?.call(turn.chat);
    return true;
  }

  /// The topics after the answer, the main one first. The complaint the
  /// user led with stays the main one ("tummy feels swollen", then "ankles
  /// are puffy too": the tummy). When the first message had no clear
  /// complaint (a good breakfast, "my foot hurts" without the part), the
  /// first complaint the answer names leads, not a fixed order of
  /// categories ("legs are aching, and I'm a bit tired": the legs).
  Future<List<Topic>> _leadFirst({
    required List<Topic> before,
    required List<Topic> found,
    required String firstWords,
    required String answer,
    required String languageCode,
  }) async {
    bool clear(Topic t) {
      final k = ComplaintCounts.keyOf(t);
      return k != 'body:pain' && k != 'body:injury';
    }

    String key(Topic t) => ComplaintCounts.keyOf(t);
    final lead = before.firstOrNull;
    Topic? first;
    if (lead != null &&
        ComplaintCounts.countsIn(lead, firstWords) &&
        clear(lead)) {
      first = found.firstWhere((t) => key(t) == key(lead), orElse: () => lead);
    } else {
      final named = [
        for (final t in await _assistant.topicsIn(
          answer,
          languageCode: languageCode,
        ))
          if (ComplaintCounts.countsIn(t, answer)) key(t),
      ];
      for (final k in named) {
        final match = found.where((t) => key(t) == k).firstOrNull;
        if (match != null) {
          first = match;
          break;
        }
      }
      first ??= found.firstWhere(
        (t) => ComplaintCounts.countsIn(t, answer),
        orElse: () => found.first,
      );
    }
    return [
      first,
      for (final t in found)
        if (key(t) != key(first)) t,
    ];
  }

  Future<void> _classifyFirst(ChatTurn turn) async {
    final earlier = turn.earlier;
    final classification = await _assistant.classify(
      turn.content,
      languageCode: turn.languageCode,
      useModel: false,
    );
    var chat = turn.chat.copyWith(
      domainId: classification.domain.id,
      tag: classification.tag,
      severity: classification.severity,
      symptoms: classification.symptoms,
      title: classification.title ?? turn.chat.title,
      otherTopics: classification.others,
      continuesId: earlier?.id,
    );
    // The same episode keeps what it was: "ankle is better, still a bit
    // puffy" after a sprain is the injury, and part of a condition if the
    // first entry was.
    if (earlier != null) chat = _sameEpisode(chat, earlier, turn.languageCode);
    await Database.updateChat(chat);
    turn.chat = chat;
    if (earlier != null) {
      turn.outcome = await _recordUpdate(earlier, turn.content);
    }
    _onEntryLogged?.call(chat);
  }

  /// Later messages can add a topic ("and now my head hurts too") or give
  /// the severity; topics the user set themselves stay as they are.
  Future<void> _updateTopics(ChatTurn turn) async {
    var chat = turn.chat;
    final content = turn.content;
    final languageCode = turn.languageCode;
    final earlierWords = [
      for (final m in Database.getMessagesForChat(chat.id))
        if (m.isByUser && m.content != content) m.content,
    ];
    final aboutChild = _safety.aboutChild(
      [...earlierWords, content].join('\n'),
    );
    // After an alarm, later messages describe the alarm ("I feel a bit
    // sick and my neck is stiff" after a sudden headache, "stress
    // toch?"), not new complaints.
    final alarmed = _safety.assessAll(earlierWords) == SafetyLevel.emergency;
    final newTopics = chat.classificationConfirmed || aboutChild
        ? const <Topic>[]
        : Classification.cleanOthers(chat.domain, mainTag: chat.tag, [
            ...chat.otherTopics,
            if (_safety.assess(content) == SafetyLevel.crisis)
              Topic(
                HealthDomain.mental,
                TagLabels.localize('Suicidal thoughts', languageCode),
              ),
            if (!alarmed)
              ...await _assistant.topicsIn(
                content,
                languageCode: languageCode,
                context: earlierWords.join('\n'),
              ),
          ]);
    // A rating given later ("7 van de 10") replaces the first estimate.
    final previous = Database.getMessagesForChat(
      chat.id,
    ).where((m) => !m.isByUser).lastOrNull;
    final askedScale = asksForScale(previous?.content ?? '');
    final rated = _assistant.ratedSeverity(content, askedScale: askedScale);
    final worded = _assistant.estimateSeverity(content);
    final severity = aboutChild
        ? null
        : rated ??
              (worded != null && worded > (chat.severity ?? 0)
                  ? worded
                  : chat.severity);
    final complaints = [
      for (final t in newTopics)
        if (t.domain != HealthDomain.nutrition &&
            t.domain != HealthDomain.medication &&
            t.domain != HealthDomain.fitness)
          t,
    ];
    if (!chat.classificationConfirmed &&
        chat.domain == HealthDomain.general &&
        complaints.isNotEmpty &&
        !aboutChild) {
      // "Where is this stored? ... Stiff neck this morning": the
      // complaint becomes the main topic (coffee or lunch don't).
      final main = complaints.first;
      chat = chat.copyWith(
        domainId: main.domain.id,
        tag: main.tag,
        severity: severity,
        otherTopics: [
          for (final t in newTopics)
            if (t != main) t,
        ],
      );
      await Database.updateChat(chat);
    } else if (newTopics.length > chat.otherTopics.length ||
        severity != chat.severity) {
      chat = chat.copyWith(
        severity: severity,
        otherTopics: newTopics.length > chat.otherTopics.length
            ? newTopics
            : null,
      );
      await Database.updateChat(chat);
    }
    turn.chat = chat;
  }

  /// What the user taught the app, good things and things to watch.
  Future<void> _learnStep(ChatTurn turn) async {
    // A back ache they call pain stays pain, and complaints they linked to
    // a long-term condition stay linked.
    turn.chat = await _applyLearned(turn.chat, turn.content, turn.languageCode);
    // A complaint the words don't name is a guess: dotted on the receipt
    // and counted nowhere until the user taps it.
    turn.chat = await _splitGuesses(turn.chat);
    // Good things count too: a good day, a calm mood, training. Not on an
    // entry where urgent help was advised ("headache came on suddenly at
    // the gym" is not a workout to count).
    if (_safety.assessAll([
          for (final m in Database.getMessagesForChat(turn.chat.id))
            if (m.isByUser) m.content,
        ]) ==
        SafetyLevel.none) {
      turn.chat = await _noteGood(turn.chat, turn.content, turn.languageCode);
    }
  }

  /// [chat]'s complaints the user's words don't name, moved out of its
  /// topics into its guesses (not when they set the topics themselves).
  Future<Chat> _splitGuesses(Chat chat) async {
    if (!chat.isClassified || chat.classificationConfirmed) return chat;
    final words = userWords(chat);
    // Nothing is held back from an entry a safety rule picks up.
    if (_safety.assessAll(words.split(ComplaintTimeline.messageBreak)) !=
        SafetyLevel.none) {
      return chat;
    }
    final split = TopicConfidence.split(
      chat.topics,
      words,
      guesses: chat.guessTopics,
    );
    if (split.sure.length == chat.topics.length &&
        split.guesses.length == chat.guesses.length &&
        split.dropped.isEmpty) {
      return chat;
    }
    final updated = chat.copyWith(
      otherTopics: split.sure.skip(1).toList(),
      guessTopics: split.guesses,
    );
    await Database.updateChat(updated);
    return updated;
  }

  /// The banner covers the whole entry once something alarming was said;
  /// the fixed urgent reply itself is for the message that raises it.
  Future<void> _safetyStep(ChatTurn turn) async {
    turn.history = Database.getMessagesForChat(turn.chat.id);
    turn.safety = _safety.assessAll(
      turn.userWords,
      clearedUpTo: AlarmReview.clearedUpTo(turn.chat.id),
    );
    turn.alarmNow = _safety.assess(turn.content);
    // "I had chest pain yesterday": asked whether they have it now.
    if (turn.alarmNow == SafetyLevel.emergency &&
        _safety.unsureAll(_uncleared(turn.chat.id, turn.userWords)) != null) {
      await AlarmReview.ask(turn.chat.id, turn.userWords.length);
    }
  }

  /// [said] without the messages whose alarm the user cleared.
  List<String> _uncleared(String chatId, List<String> said) =>
      said.skip(AlarmReview.clearedUpTo(chatId)).toList();

  /// A plain update ("ankle is way better") gets a short note saying where
  /// it went; a question in it gets a real answer.
  Future<void> _replyStep(ChatTurn turn) async {
    final chat = turn.chat;
    turn.recent = recentEntries(chat.id);
    turn.related = findRelated(chat.id);
    // Entries already listed as recent aren't repeated in the prompt.
    final recentIds = {for (final r in turn.recent) r.id};
    final outcome = turn.outcome;
    // The day after a remark about suicide or self-harm: the first reply
    // of a new entry asks gently how they are, with the crisis lines.
    turn.crisis = _crisisFor(turn);
    final check =
        turn.safety == SafetyLevel.none &&
        (turn.crisis.isNotEmpty ||
            // Stored before the app kept which remark it was about.
            EntryCorrections.crisisCheckOf(chat.id).about.isEmpty &&
                (turn.replaces?.contains(_assistant.crisisCheck()) ?? false));
    turn.crisisInReply = check || turn.safety == SafetyLevel.crisis;
    // "How many headache days this month?": answered from the journal.
    final data =
        turn.alarmNow == SafetyLevel.none &&
            turn.safety == SafetyLevel.none &&
            await _assistant.isDataQuestion(turn.content, useModel: false)
        ? await dataReply(turn.content, languageCode: turn.languageCode)
        : null;
    // The check goes first, whatever the reply is about.
    AssistantReply checked(String text) =>
        AssistantReply(check ? '${_assistant.crisisCheck()}\n\n$text' : text);
    turn.reply = data != null
        ? checked(data)
        : outcome != null && !AnswerLibrary.isQuestion(turn.content)
        ? checked(_assistant.updateReply(outcome, turn.earlier!.title))
        : await _assistant.reply(
            chat: chat,
            history: turn.history,
            profile: _settings.getProfile(),
            related: turn.related
                .where((r) => !recentIds.contains(r.chat.id))
                .toList(),
            safety: turn.alarmNow,
            languageCode: turn.languageCode,
            onPartial: turn.onPartial,
            healthContext: _healthContext(),
            recent: turn.recent,
            crisisCheck: check,
            earlierReadings: earlierReadings(chat.id),
            // The receipt is the built-in reply: saving never waits for
            // the model, and a model's reply added questions and advice
            // of its own, and misread what was written.
            useModel: false,
          );
    // Low mood on several days or for weeks: where to get support, once a
    // day. Not with an urgent reply, which has the crisis lines.
    final words = turn.userWords.join('\n');
    final mood = turn.safety == SafetyLevel.none && !_safety.aboutChild(words)
        ? _moodSupportDue(chat, words, replaces: turn.replaces)
        : null;
    if (mood != null) {
      turn.moodNote = _assistant.moodSupport(
        mood,
        parent: MoodSupport.aboutParent(
          [words, for (final r in turn.recent) r.text].join('\n'),
        ),
      );
    }
  }

  /// A new entry: is each complaint going on from the last entries, back
  /// again, or new? A later message can add a complaint ("en mijn pols ook
  /// weer"): it gets the same comparison. Readings in the message
  /// ("bloeddruk 148/92, pols 71") are confirmed in one line.
  Future<void> _timelineStep(ChatTurn turn) async {
    final chat = turn.chat;
    final items =
        timeline(
          since: (turn.replaces == null ? clock.now() : chat.createdAt)
              .subtract(const Duration(days: 30)),
        ).byEntry[chat.id]?.values ??
        const <TimelineItem>[];
    final compared = turn.isNewEntry
        ? items
        : [
            for (final i in items)
              if (!turn.keysBefore.contains(i.key)) i,
          ];
    turn.courseNote = turn.alarmNow == SafetyLevel.none && compared.isNotEmpty
        ? _assistant.courseNote(compared, turn.languageCode)
        : null;
    // So the user sees the readings were kept as numbers. Not where
    // urgent help was advised, and not a child's.
    turn.readingsNote =
        turn.safety == SafetyLevel.none &&
            !isAlarm(chat) &&
            !_safety.aboutChild(turn.userWords.join('\n'))
        ? _assistant.readingsNote(
            turn.content,
            turn.languageCode,
            earlier: earlierReadings(chat.id),
          )
        : null;
  }

  /// The reply with its notes.
  static String _replyText(ChatTurn turn) => [
    ?turn.courseNote,
    // A question at the end of the reply stays the last thing.
    if (turn.reply!.text.trimRight().endsWith('?')) ?turn.moodNote,
    turn.reply!.text,
    if (!turn.reply!.text.trimRight().endsWith('?')) ?turn.moodNote,
    // Not twice when the reply is that note already.
    if (turn.readingsNote != null &&
        !turn.reply!.text.contains(turn.readingsNote!))
      turn.readingsNote!,
  ].join('\n\n');

  /// Stores the reply with its notes, and what the card under it asks.
  Future<void> _persistStep(ChatTurn turn) async {
    final chat = turn.chat;
    await addAIResponse(
      chat.id,
      _replyText(turn),
      inResponseToId: turn.userMessage.key.toString(),
    );
    await _keepCare(turn);
    await Database.updateChat(
      chat.copyWith(updatedAt: clock.now(), clearSummary: true),
    );
    // A question passed over in two entries is not asked again.
    if (turn.safety == SafetyLevel.none) {
      final saved = Database.getChatById(chat.id);
      if (saved != null) {
        await Clarifier.noteOffered(chat.id, openQuestions(saved));
        // In the background: saving never waits for the model. The first
        // question is from the built-in set and shows at once.
        unawaited(
          _pickDetails(
            saved,
          ).catchError((Object e) => debugPrint('Detail pick failed: $e')),
        );
      }
    }
    // What the built-in lists could not read, the models read later.
    _refineLater(chat.id, turn.languageCode);
  }

  // ------------------------------------------------- background refinement

  final StreamController<String> _refined = StreamController.broadcast();

  /// The ids of entries the models refined in the background after they
  /// were saved (a complaint the built-in lists missed, a clearer label):
  /// a screen showing one reads it again.
  Stream<String> get refined => _refined.stream;

  /// The entries waiting to be refined, each with its language, in the
  /// order saved; an entry is in it once.
  final Map<String, String> _toRefine = {};
  Future<void>? _refining;

  /// Completes when no refinement is queued or running (for tests).
  @visibleForTesting
  Future<void> get refinementIdle async {
    while (_refining != null) {
      await _refining;
    }
  }

  /// Queues [chatId] for [_refine] when a model is there to read it.
  /// Returns at once: saving never waits for a model.
  void _refineLater(String chatId, String languageCode) {
    if (!_assistant.hasModel && !_assistant.canUnderstand) return;
    final chat = Database.getChatById(chatId);
    if (chat == null || !_needsRefining(chat)) return;
    _toRefine[chatId] = languageCode;
    _startRefining();
  }

  /// One entry at a time: the model reads one thing at a time anyway, and
  /// entries saved meanwhile wait their turn.
  void _startRefining() {
    if (_refining != null) return;
    // After the turn has returned, not on its way.
    _refining = Future(_refineQueued).whenComplete(() {
      _refining = null;
      if (_toRefine.isNotEmpty) _startRefining();
    });
  }

  Future<void> _refineQueued() async {
    while (_toRefine.isNotEmpty) {
      final chatId = _toRefine.keys.first;
      final languageCode = _toRefine.remove(chatId)!;
      try {
        if (await _refine(chatId, languageCode)) _refined.add(chatId);
      } catch (e) {
        debugPrint('Refining entry $chatId failed: $e');
      }
    }
  }

  /// Whether the built-in lists left something in [chat] to the models:
  /// no complaint read at all, or a bare "Pain" or "Injury". Not when the
  /// user set the topics, a safety rule picks the entry up, it is about a
  /// child, or it is a question rather than a journal entry.
  bool _needsRefining(Chat chat) {
    if (!chat.isClassified ||
        chat.classificationConfirmed ||
        !ComplaintCounts.isJournalEntry(chat)) {
      return false;
    }
    final said = [
      for (final m in PeriodFacts.ownMessages(
        Database.getMessagesForChat(chat.id),
      ))
        m.content,
    ];
    if (said.isEmpty ||
        _safety.assessAll(said) != SafetyLevel.none ||
        _safety.aboutChild(said.join('\n'))) {
      return false;
    }
    return chat.domain == HealthDomain.general || chat.topics.any(_bare);
  }

  /// "Pain" or "Injury" with no body part: the built-in lists knew it
  /// hurt, not what.
  static bool _bare(Topic t) {
    final key = ComplaintCounts.keyOf(t);
    return key == 'body:pain' || key == 'body:injury';
  }

  /// The models read [chatId] again, with everything the user wrote in it,
  /// and what they found is added (see [mergeRefined]). Returns whether
  /// the entry changed. If the entry changed while they read (another
  /// message, an answer, a correction), nothing is written: the next
  /// message is refined in its own turn.
  Future<bool> _refine(String chatId, String languageCode) async {
    final before = Database.getChatById(chatId);
    if (before == null || !_needsRefining(before)) return false;
    final said = [
      for (final m in PeriodFacts.ownMessages(
        Database.getMessagesForChat(chatId),
      ))
        m.content,
    ];
    final found = await Timings.measure(
      TimingKind.refine,
      () => _assistant.classify(said.join('\n'), languageCode: languageCode),
    );
    final chat = Database.getChatById(chatId);
    if (chat == null ||
        !_needsRefining(chat) ||
        chat.updatedAt != before.updatedAt ||
        !_sameTopics(chat.topics, before.topics) ||
        userWords(chat) != userWords(before)) {
      return false;
    }
    final topics = mergeRefined(
      chat.topics,
      [Topic(found.domain, found.tag), ...found.others],
      guesses: chat.guessTopics,
      // What the user set on the receipt stays as they set it.
      pinned: EntryCorrections.pinned(chatId),
    );
    if (topics == null) return false;
    var updated = chat.copyWith(
      domainId: topics.first.domain.id,
      tag: topics.first.tag,
      otherTopics: topics.skip(1).toList(),
    );
    await Database.updateChat(updated);
    // What the user taught the app applies here too, and a complaint the
    // words don't name is a dotted guess, as on saving.
    updated = await _applyLearned(updated, said.join('\n'), languageCode);
    updated = await _splitGuesses(updated);
    _onEntryLogged?.call(updated);
    return true;
  }

  static bool _sameTopics(List<Topic> a, List<Topic> b) =>
      a.length == b.length &&
      [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((s) => s);

  /// [current] with the complaints in [found] it doesn't have yet: on an
  /// entry without a complaint they lead; a bare "Pain" or "Injury" makes
  /// way for the first one that says what hurts (a body part, a
  /// headache); any others are added. Nothing is ever taken out, and a
  /// complaint already dotted as a guess ([guesses]) is not added again.
  /// Null when nothing changes.
  @visibleForTesting
  static List<Topic>? mergeRefined(
    List<Topic> current,
    List<Topic> found, {
    List<Topic> guesses = const [],
    Set<String> pinned = const {},
  }) {
    final have = {
      for (final t in [...current, ...guesses]) ComplaintCounts.keyOf(t),
    };
    final added = <Topic>[];
    for (final t in found) {
      final key = ComplaintCounts.keyOf(t);
      if (!ComplaintCounts.isComplaint(t) || _bare(t) || !have.add(key)) {
        continue;
      }
      added.add(t);
    }
    if (added.isEmpty) return null;
    final kept = [
      for (final t in current)
        if (t.domain != HealthDomain.general) t,
    ];
    if (kept.isEmpty || current.first.domain == HealthDomain.general) {
      return [...added, ...kept];
    }
    // A complaint the user changed something of keeps its name.
    final bareAt = kept.indexWhere(
      (t) => _bare(t) && !pinned.contains(ComplaintCounts.keyOf(t)),
    );
    final clearer = added.indexWhere(
      (t) =>
          t.domain == HealthDomain.headache &&
              ComplaintCounts.keyOf(t) == 'headache' ||
          Complaint.isBodyDomain(t.domain),
    );
    if (bareAt >= 0 && clearer >= 0) {
      kept[bareAt] = added.removeAt(clearer);
    }
    return [...kept, ...added];
  }

  /// With the on-device model, in the background: which of the vetted
  /// detail questions about [chat] to ask second. Only when there is a
  /// choice to make (more open questions than room); the first question
  /// always comes from the fixed order, so nothing on screen changes.
  Future<void> _pickDetails(Chat chat) async {
    final engine = _assistant.model;
    if (engine == null || SymptomDetails.pickOf(chat.id) != null) return;
    final open = [
      for (final q in openQuestions(chat))
        if (q.kind == ClarifyKind.detail) q,
    ];
    if (open.isEmpty) return;
    if (!Clarifier.hasDetailChoice(chat)) return;
    final candidates = <String, List<String>>{};
    final contextKeys = <String>{};
    for (final q in open) {
      if (q.what == DetailQuestion.context) {
        contextKeys.add(q.key);
      }
    }
    // Every vetted question still open for the complaints, not only the
    // first two: the model may choose among all of them.
    final items =
        timeline(
          since: chat.createdAt.subtract(const Duration(days: 14)),
        ).byEntry[chat.id] ??
        const {};
    for (final t in chat.topics) {
      if (!SymptomDetails.asksAbout(t)) continue;
      final key = ComplaintCounts.keyOf(t);
      final course = switch (items[key]?.course) {
        Course.continuing => DetailCourse.ongoing,
        Course.recurring => DetailCourse.back,
        _ => DetailCourse.fresh,
      };
      candidates[key] = [
        for (final q in SymptomDetails.questionsFor(
          t,
          course: course,
          words: SymptomDetails.wordsOf(chat.id),
        ))
          if (!SymptomDetails.skippedTooOften(key, q.id)) q.id,
      ];
    }
    await Timings.measure(
      TimingKind.detailPick,
      () => SymptomDetails.pick(
        engine,
        chat,
        userWords(chat),
        candidates: candidates,
        contextKeys: contextKeys,
      ),
    );
  }

  /// The earlier entry records how it is going ("Update: ..."), for the
  /// follow-up counts in Insights and the doctor report.
  Future<FollowUpOutcome> _recordUpdate(Chat earlier, String content) async {
    final note = await addMessage(
      earlier.id,
      '${PeriodFacts.noteMarker}Update: $content',
    );
    // A rating in the update belongs to today's entry, never to the
    // earlier day: that day keeps the rating it was given.
    await Database.updateChat(
      earlier.copyWith(updatedAt: clock.now(), clearSummary: true),
    );
    return PeriodFacts.outcomeOf([note]) ?? FollowUpOutcome.same;
  }

  /// Whether the on-device model can write a whole-period summary.
  bool get canSummarizePeriod => _assistant.canSummarizePeriod;

  Future<String?> summarizePeriod(
    String digest, {
    required String languageCode,
    String Function(int maxChars)? shorter,
  }) => _assistant.summarizePeriod(
    digest: digest,
    languageCode: languageCode,
    shorter: shorter,
  );

  /// Day-after updates ("better", "same", "worse") per entry.
  Map<String, FollowUpOutcome> followUpOutcomes(Iterable<Chat> chats) => {
    for (final c in chats)
      if (PeriodFacts.outcomeOf(Database.getMessagesForChat(c.id))
          case final outcome?)
        c.id: outcome,
  };

  /// Every update ("better", "same", "worse") on [chats], also several on
  /// one entry.
  List<FollowUpOutcome> allFollowUpOutcomes(Iterable<Chat> chats) => [
    for (final c in chats)
      ...PeriodFacts.outcomesOf(Database.getMessagesForChat(c.id)),
  ];

  /// Records how an entry is going a day later ("Update: better today") as
  /// a message in that entry, without an assistant reply.
  Future<void> addFollowUp(String chatId, String note) =>
      Database.alongside(() async {
        final chat = Database.getChatById(chatId);
        if (chat == null) return;
        await addMessage(chatId, note);
        await Database.updateChat(chat.copyWith(updatedAt: clock.now()));
      }, chatId: chatId);

  /// The user agreed with, or corrected, the suggested classification.
  Future<ChatWithMessages> confirmClassification(
    String chatId, {
    HealthDomain? domain,
    String? tag,
    List<Topic>? others,
    Map<String, String>? links,
  }) async {
    final chat = Database.getChatById(chatId);
    if (chat == null) throw Exception('Chat not found');
    final updated = chat.copyWith(
      domainId: domain?.id,
      tag: (tag == null || tag.trim().isEmpty) ? null : tag.trim(),
      classificationConfirmed: true,
      otherTopics: others == null
          ? null
          : Classification.cleanOthers(
              domain ?? chat.domain,
              others,
              mainTag: tag ?? chat.tag,
              max: HealthDomain.values.length * 2,
            ),
      conditionLinks: links,
    );
    await Database.updateChat(updated);
    await _learnFrom(chat, updated);
    return getChatWithMessages(chatId);
  }

  /// The receipt of [chat]: exactly what was stored from it. A question
  /// to the app gets no chips.
  EntryReceipt receiptFor(Chat chat) {
    final items =
        timeline(
          since: chat.createdAt.subtract(const Duration(days: 30)),
        ).byEntry[chat.id] ??
        const <String, TimelineItem>{};
    return EntryReceipt.of(
      chat,
      words: userWords(chat),
      timeline: items,
      earlierReadings: _safety.aboutChild(userWords(chat))
          ? const []
          : earlierReadings(chat.id),
      question:
          QuestionRouter.isPureQuestion(chat) ||
          !ComplaintCounts.isJournalEntry(chat),
      severitySkipped: EntryCorrections.severitySkipped(chat.id),
    );
  }

  // ------------------------------------------------- pieces of an entry

  /// Every piece of [chat] the user can see, tap and change, from where
  /// each is kept. [asks] are its open questions: the detail and day ones
  /// become empty, highlighted pieces.
  EntryPieces piecesFor(
    Chat chat, {
    List<ClarifyQuestion> asks = const [],
    EntryReceipt? receipt,
  }) {
    final r = receipt ?? receiptFor(chat);
    return EntryPieces.of(
      receipt: r,
      details: SymptomDetails.forChat(chat.id),
      tapped: EntryThings.tapped(chat.id),
      wordThings: r.question ? const [] : BuiltInThings.inText(userWords(chat)),
      modelThings: EntryThings.all()[chat.id]?.things ?? const [],
      removedThings: EntryCorrections.removedThings(chat.id),
      asks: asks,
    );
  }

  /// How [chatId]'s pieces stand now, to undo the next edit.
  EntrySnapshot snapshotOf(String chatId) {
    final chat = Database.getChatById(chatId);
    if (chat == null) throw Exception('Chat not found');
    final meds = getIt.isRegistered<MedicineRepository>()
        ? getIt<MedicineRepository>()
        : null;
    final doseIds = EntryCorrections.doses(chatId).toSet();
    return EntrySnapshot(
      chat: chat.copyWith(),
      details: SymptomDetails.rawOf(chatId),
      taps: EntryThings.tapped(chatId),
      corrections: EntryCorrections.rawOf(chatId),
      answered: Clarifier.answered(chatId),
      doses: [
        for (final d in meds?.doses() ?? const [])
          if (doseIds.contains(d.id))
            (medicineId: d.medicineId, at: d.at, doseId: d.id),
      ],
    );
  }

  /// Puts [chatId]'s pieces back as [s] had them ("Undo").
  Future<ChatWithMessages> restorePieces(EntrySnapshot s) async {
    final id = s.chat.id;
    await Database.updateChat(s.chat);
    await SymptomDetails.restore(id, s.details);
    await EntryThings.setTapped(id, s.taps);
    // Doses marked from the entry since are taken back; ones taken back
    // are marked again.
    if (getIt.isRegistered<MedicineRepository>()) {
      final meds = getIt<MedicineRepository>();
      final before = {for (final d in s.doses) d.doseId};
      for (final d in EntryCorrections.doses(id)) {
        if (!before.contains(d)) await meds.undo(d);
      }
      var corrections = s.corrections;
      for (final d in s.doses) {
        if (meds.doses().any((x) => x.id == d.doseId)) continue;
        final m = meds.byId(d.medicineId);
        if (m == null) continue;
        final dose = await meds.take(m, at: d.at);
        corrections = {
          ...?corrections,
          'dose': [
            for (final x in (corrections?['dose'] as List?) ?? const [])
              if (x != d.doseId) x,
            dose.id,
          ],
        };
      }
      await EntryCorrections.restore(id, corrections);
    } else {
      await EntryCorrections.restore(id, s.corrections);
    }
    await Clarifier.restoreAnswered(id, s.answered);
    _piecesChanged();
    return getChatWithMessages(id);
  }

  /// One change to one piece of [chatId], stored where that piece lives:
  /// the entry (complaints, how bad), [SymptomDetails] (what a complaint
  /// was like), [EntryThings] (what was tapped for the day), the
  /// medicines list (a dose), or [EntryCorrections] (what the words alone
  /// get wrong). Journal, Patterns, History and the doctor's report all
  /// read from there. Never waits for a model.
  Future<ChatWithMessages> editPiece(
    String chatId,
    PieceEdit edit, {
    String languageCode = 'en',
  }) async {
    await _applyEdit(chatId, edit, languageCode: languageCode);
    _piecesChanged();
    return getChatWithMessages(chatId);
  }

  /// A new entry from the Write sheet: its words stored as any entry
  /// ([sendMessage]), then what was tapped joins them, stored where each
  /// kind of piece lives. One entry; nothing waits for a model.
  Future<ChatTurnResult> saveEntry({
    required String content,
    required String languageCode,
    EntryDraft draft = const EntryDraft([]),
    DateTime? at,
    List<String> things = const [],
    void Function(String partial)? onPartial,
  }) async {
    final result = await sendMessage(
      content: content,
      languageCode: languageCode,
      at: at,
      things: things,
      onPartial: onPartial,
    );
    if (draft.isEmpty) return result;
    await applyDraft(result.chat.id, draft, languageCode: languageCode);
    return ChatTurnResult(
      chat: await getChatWithMessages(result.chat.id),
      related: result.related,
      safety: result.safety,
      mode: result.mode,
    );
  }

  /// What was tapped on the Write sheet, after the words were stored.
  Future<void> applyDraft(
    String chatId,
    EntryDraft draft, {
    String languageCode = 'en',
  }) async {
    for (final e in draft.edits) {
      await _applyEdit(chatId, e, languageCode: languageCode, fromDraft: true);
    }
    _piecesChanged();
  }

  /// Patterns count again with the change.
  void _piecesChanged() {
    SpottedPatterns.invalidate();
    SpottedLinks.changed.value++;
  }

  /// The entry's own topic for [t] (same complaint key), if it has one.
  static Topic? _topicIn(Chat chat, Topic t) {
    final key = ComplaintCounts.keyOf(t);
    return chat.topics
        .where((x) => ComplaintCounts.keyOf(x) == key)
        .firstOrNull;
  }

  Future<void> _applyEdit(
    String chatId,
    PieceEdit edit, {
    String languageCode = 'en',
    bool fromDraft = false,
  }) async {
    final chat = Database.getChatById(chatId);
    if (chat == null) throw Exception('Chat not found');
    switch (edit) {
      case SetSeverity(:final topic, :final value):
        final own = _topicIn(chat, topic);
        if (own == null) return;
        await correctItem(chatId, ReceiptCorrection(own, severity: value));
        await EntryCorrections.pin(chatId, ComplaintCounts.keyOf(own));
      case SkipSeverity():
        await EntryCorrections.skipSeverity(chatId);
      case SetDetail(
        :final topic,
        :final question,
        :final option,
        :final text,
        :final marks,
      ):
        final own = _topicIn(chat, topic);
        if (own == null) return;
        final key = ComplaintCounts.keyOf(own);
        await SymptomDetails.record(
          chat,
          key,
          question,
          option,
          text: text,
          marks: marks,
        );
        await Clarifier.markAnswered(chatId, 'detail:$key:$question');
        if (question == MapQuestions.painWhere && marks.isNotEmpty) {
          // "Pain" placed on the knee is knee pain, as when asked.
          final placed = await _placePain(chatId, own, marks, languageCode);
          await EntryCorrections.pin(chatId, ComplaintCounts.keyOf(placed));
        } else {
          await EntryCorrections.pin(chatId, key);
        }
      case RemoveDetail(:final topic, :final question):
        final key = ComplaintCounts.keyOf(topic);
        await SymptomDetails.remove(chatId, key, question);
        // Taken off on purpose: not asked about again in this entry.
        await Clarifier.markAnswered(chatId, 'detail:$key:$question');
        await EntryCorrections.pin(chatId, key);
      case SetThing(:final kind, :final choice):
        final quick = QuickThings.all.where((k) => k.id == kind).firstOrNull;
        final picked = QuickThings.choice(choice);
        if (quick == null || picked == null) return;
        await EntryThings.setTapped(chatId, [
          for (final c in EntryThings.tapped(chatId))
            if (QuickThings.kindOf(c) != kind) c,
          choice,
        ]);
        // The other answer the words gave ("little water" when the user
        // says plenty) no longer counts; this one does.
        final others = {
          for (final c in quick.choices)
            for (final t in c.things)
              if (!picked.things.contains(t)) t,
        };
        await EntryCorrections.removeThings(chatId, others);
        await EntryCorrections.keepThings(chatId, picked.things);
      case RemoveThing(:final kind, :final thingKey):
        if (kind != null) {
          final quick = QuickThings.all.where((k) => k.id == kind).firstOrNull;
          if (quick == null) return;
          await EntryThings.setTapped(chatId, [
            for (final c in EntryThings.tapped(chatId))
              if (QuickThings.kindOf(c) != kind) c,
          ]);
          await EntryCorrections.removeThings(chatId, {
            for (final c in quick.choices) ...c.things,
          });
        } else if (thingKey != null) {
          await EntryCorrections.removeThings(chatId, [thingKey]);
        }
      case AddComplaint(:final topic):
        if (EntryDraft.isFreeText(topic)) return;
        await _addComplaint(chat, topic);
      case RemoveComplaint(:final topic):
        final own = _topicIn(chat, topic);
        if (own == null) return;
        await correctItem(chatId, ReceiptCorrection(own, remove: true));
      case AddMedicine(:final name, :final medicineId):
        if (medicineId != null && getIt.isRegistered<MedicineRepository>()) {
          final meds = getIt<MedicineRepository>();
          final m = meds.byId(medicineId);
          if (m != null) {
            // Marked taken at the time of the entry: it counts for that
            // day, on the medicines list and in the report.
            final dose = await meds.take(m, at: chat.createdAt);
            await EntryCorrections.addDose(chatId, dose.id);
          }
        }
        await EntryCorrections.addMedicine(chatId, name);
      case RemoveMedicine(:final name):
        await EntryCorrections.removeMedicine(chatId, name);
        if (getIt.isRegistered<MedicineRepository>()) {
          final meds = getIt<MedicineRepository>();
          final ids = EntryCorrections.doses(chatId).toSet();
          for (final d in meds.doses()) {
            if (!ids.contains(d.id)) continue;
            final m = meds.byId(d.medicineId);
            if (m == null ||
                !(MedicineMentions.same(m.name, name) ||
                    MedicineMentions.same(m.label, name))) {
              continue;
            }
            await meds.undo(d.id);
            await EntryCorrections.removeDose(chatId, d.id);
          }
        }
      case SetActivity(:final activity, :final minutes):
        await EntryCorrections.setActivity(chatId, activity, minutes: minutes);
      case RemoveActivity(:final activity):
        await EntryCorrections.removeActivity(chatId, activity);
      case AddReading(:final reading):
        await EntryCorrections.addReading(chatId, reading);
      case RemoveReading(:final reading):
        await EntryCorrections.removeReading(chatId, reading);
      case SetReadingContext(
        :final reading,
        :final time,
        :final position,
        :final arm,
      ):
        await EntryCorrections.setReadingContext(
          chatId,
          reading,
          time: time,
          position: position,
          arm: arm,
        );
      case AnswerAsk(:final question, :final answer):
        await answerQuestion(
          chatId,
          question,
          answer,
          languageCode: languageCode,
        );
        if (question.kind == ClarifyKind.detail) {
          await EntryCorrections.pin(chatId, question.key);
        }
    }
  }

  /// [t] added to [chat] when it doesn't have that complaint yet: first
  /// when the entry had none.
  Future<void> _addComplaint(Chat chat, Topic t) async {
    if (_topicIn(chat, t) != null) return;
    final kept = [
      for (final x in chat.topics)
        if (x.domain != HealthDomain.general) x,
    ];
    final topics = [...kept, t];
    await Database.updateChat(
      chat.copyWith(
        domainId: topics.first.domain.id,
        tag: topics.first.tag,
        otherTopics: topics.skip(1).toList(),
        guessTopics: [
          for (final g in chat.guessTopics)
            if (ComplaintCounts.keyOf(g) != ComplaintCounts.keyOf(t)) g,
        ],
        classificationConfirmed: true,
      ),
    );
  }

  /// A dotted guess on the receipt, kept ([keep]) as a complaint of the
  /// entry or left out. Either way the user decided: it stays so.
  Future<ChatWithMessages> settleGuess(
    String chatId,
    Topic guess, {
    required bool keep,
  }) async {
    final chat = Database.getChatById(chatId);
    if (chat == null) throw Exception('Chat not found');
    final updated = chat.copyWith(
      otherTopics: [
        ...chat.otherTopics,
        if (keep && !chat.topics.contains(guess)) guess,
      ],
      guessTopics: [
        for (final g in chat.guessTopics)
          if (g != guess) g,
      ],
      classificationConfirmed: true,
    );
    await Database.updateChat(updated);
    return getChatWithMessages(chatId);
  }

  /// One change from the receipt's corrections sheet: another name, out
  /// of the entry, part of a long-term condition or not, a severity. The
  /// entry is the one place every screen reads, so the journal, Patterns,
  /// the lists and the reports all follow. With [ReceiptCorrection.phrase]
  /// the new name is remembered for the user's own words.
  Future<ChatWithMessages> correctItem(
    String chatId,
    ReceiptCorrection change,
  ) async {
    final chat = Database.getChatById(chatId);
    if (chat == null) throw Exception('Chat not found');
    final topics = [...chat.topics];
    final links = {...chat.conditionLinks};
    final ratings = {...chat.ratings};
    final oldKey = ComplaintCounts.keyOf(change.topic);
    final at = topics.indexWhere((t) => ComplaintCounts.keyOf(t) == oldKey);
    var key = oldKey;
    if (change.remove) {
      if (at >= 0) topics.removeAt(at);
      links.remove(oldKey);
      ratings.remove(oldKey);
    } else {
      if (change.renamed case final renamed? when at >= 0) {
        topics[at] = renamed;
        key = ComplaintCounts.keyOf(renamed);
        if (links.remove(oldKey) case final l?) links[key] = l;
        if (ratings.remove(oldKey) case final r?) ratings[key] = r;
      }
      if (change.condition case final c?) {
        if (c.isEmpty) {
          links.remove(key);
        } else {
          links[key] = c;
        }
      }
      if (change.severity case final v?) ratings[key] = v.clamp(0, 10);
    }
    if (topics.isEmpty) topics.add(const Topic(HealthDomain.general, ''));
    final main = topics.first;
    final updated = chat.copyWith(
      domainId: main.domain.id,
      tag: main.tag,
      otherTopics: topics.skip(1).toList(),
      conditionLinks: links,
      ratings: ratings,
      // The main complaint's severity is the entry's too.
      severity: at == 0 && change.severity != null ? change.severity : null,
      classificationConfirmed: true,
    );
    await Database.updateChat(updated);
    await _learnFrom(chat, updated);
    if (change.phrase case final phrase? when change.renamed != null) {
      await UserWords.remember(phrase, change.renamed!, instead: change.topic);
    }
    return getChatWithMessages(chatId);
  }

  /// A first entry that continues [earlier] keeps what that one was: a
  /// complaint stays the injury (or the pain) it was there, and keeps its
  /// link to a long-term condition.
  static Chat _sameEpisode(Chat chat, Chat earlier, String languageCode) {
    if (!chat.isClassified) return chat;
    bool body(HealthDomain d) =>
        d == HealthDomain.pain || d == HealthDomain.injury;
    final kinds = {
      for (final t in earlier.topics)
        if (body(t.domain)) ComplaintCounts.keyOf(t): t.domain,
    };
    // "Still there day 2": the migraine attack goes on, named or not.
    final attack = earlier.topics
        .where((t) => MigraineWords.migraine.hasMatch(t.tag))
        .firstOrNull;
    final own = attack != null && !chat.topics.any(ComplaintCounts.isComplaint)
        ? [
            attack,
            for (final t in chat.topics)
              if (t.domain != HealthDomain.general) t,
          ]
        : chat.topics;
    final topics = [
      for (final t in own)
        if (body(t.domain) &&
            kinds[ComplaintCounts.keyOf(t)] != null &&
            kinds[ComplaintCounts.keyOf(t)] != t.domain)
          Conditions.switchKind(
            t,
            kinds[ComplaintCounts.keyOf(t)]!,
            languageCode,
          )
        else
          t,
    ];
    final keys = {for (final t in topics) ComplaintCounts.keyOf(t)};
    return chat.copyWith(
      domainId: topics.first.domain.id,
      tag: topics.first.tag,
      otherTopics: topics.skip(1).toList(),
      conditionLinks: {
        for (final e in earlier.conditionLinks.entries)
          if (keys.contains(e.key)) e.key: e.value,
        ...chat.conditionLinks,
      },
    );
  }

  /// The questions still open for [chat]: is a complaint part of a
  /// long-term condition, did something happen to it.
  ///
  /// None on an entry where urgent help was advised: a calm "is it part
  /// of your IBS?" under "your local emergency number" sends mixed signals.
  List<ClarifyQuestion> openQuestions(Chat chat) {
    final said = [
      for (final m in Database.getMessagesForChat(chat.id))
        if (m.isByUser) m.content,
    ];
    if (_safety.assessAll(
          said,
          clearedUpTo: AlarmReview.clearedUpTo(chat.id),
        ) !=
        SafetyLevel.none) {
      return const [];
    }
    final items =
        timeline(
          since: chat.createdAt.subtract(const Duration(days: 14)),
        ).byEntry[chat.id] ??
        const {};
    // Two at most in all, safety and "what were you doing?" first.
    return Clarifier.capped(chat.id, [
      // A thing on the day, when a link with a complaint is one day short.
      ...Clarifier.dayThingQuestions(chat, userWords(chat)),
      ...Clarifier.questionsFor(
        chat,
        userWords(chat),
        continuing: {
          for (final e in items.entries)
            if (e.value.course != Course.fresh) e.key,
        },
      ),
      // What the complaint is like, and for one that keeps coming back,
      // what the user was doing when it started.
      ...Clarifier.detailQuestions(
        chat,
        courses: {
          for (final e in items.entries)
            e.key: (
              course: switch (e.value.course) {
                Course.fresh => DetailCourse.fresh,
                Course.continuing => DetailCourse.ongoing,
                Course.recurring => DetailCourse.back,
              },
              since: e.value.episodeStart,
            ),
        },
      ),
    ]);
  }

  /// "You mentioned chest pain. Do you have it now?": under the reply to
  /// an alarm that may be over ("I had chest pain yesterday"). The banner
  /// stays until they answer.
  List<ClarifyQuestion> alarmQuestions(Chat chat) {
    if (!AlarmReview.pending(chat.id)) return const [];
    final said = [
      for (final m in Database.getMessagesForChat(chat.id))
        if (m.isByUser) m.content,
    ];
    final what = _safety.unsureAll(_uncleared(chat.id, said));
    if (what == null) return const [];
    final topic =
        chat.topics.firstOrNull ??
        Topic(
          what == 'chest' ? HealthDomain.heart : HealthDomain.respiratory,
          '',
        );
    return [ClarifyQuestion(ClarifyKind.alarmNow, topic, const [], what: what)];
  }

  /// The answer to a question about the user's own journal ("how many
  /// triptan days this month?"), from every entry, reading, check-in and
  /// dose; null when [text] is not such a question.
  String? dataAnswer(String text, {String languageCode = 'en'}) {
    final now = clock.now();
    // "Highest blood pressure this week and how often ibuprofen": each
    // question answered, in the order asked.
    final queries = QuestionRouter.dataQueries(
      text,
      now: now,
      lastVisit: AppointmentPreps.lastAppointment,
    );
    if (queries.isEmpty) return null;
    final chats = Database.getAllChats();
    final answers = DataAnswers(
      chats: chats,
      textOf: userWords,
      translate: _assistant.translate,
      locale: languageCode,
      readings: readingsIn(chats),
      checkIns: Database.getAllCheckIns(),
      doses: SymptomLog.dosesFor(DateTime(2000), now),
      medicineNames: getIt.isRegistered<MedicineRepository>()
          ? [for (final m in getIt<MedicineRepository>().all()) m.name]
          : const [],
    );
    return {for (final q in queries) answers.answer(q)}.join('\n\n');
  }

  /// [dataAnswer], and an answer to every other question in [text] ("…and
  /// is it worse after track or after long runs?"): a vetted answer where
  /// there is one, else "I can't answer that. Add it to your list?" with
  /// the card under it.
  Future<String?> dataReply(String text, {String languageCode = 'en'}) async {
    final data = dataAnswer(text, languageCode: languageCode);
    if (data == null) return null;
    final others = QuestionRouter.otherQuestions(
      text,
      now: clock.now(),
      lastVisit: AppointmentPreps.lastAppointment,
    );
    final parts = [data];
    var unanswered = false;
    for (final q in others) {
      final a = await _assistant.otherQuestionAnswer(q, languageCode);
      if (a == null) {
        unanswered = true;
      } else if (!parts.contains(a)) {
        parts.add(a);
      }
    }
    if (unanswered) parts.add(_assistant.cantAnswer());
    return parts.join('\n\n');
  }

  /// Whether [text] is a question about the user's own data or about the
  /// app: answered with or without a plan, like anything about safety.
  Future<bool> isFreeQuestion(String text) async {
    if (await _assistant.isDataQuestion(text, useModel: false)) return true;
    final app = await _assistant.answerFor(text, 'en');
    return app != null && app.isAboutTheApp;
  }

  /// Under "I can't answer that" for a medical question: "Add it to your
  /// list?", until it is answered.
  List<ClarifyQuestion> listQuestions(Chat chat) {
    // Any health question the reply passed on to the GP: on its own, in
    // an entry about a complaint ("my knee hurts, should I ice it?") or
    // next to a question about the journal.
    final messages = Database.getMessagesForChat(chat.id);
    final last = messages.lastIndexWhere((m) => !m.isByUser);
    if (last < 0 || !_assistant.isCantAnswer(messages[last].content)) {
      return const [];
    }
    final asked = messages.take(last).where((m) => m.isByUser).length - 1;
    if (asked < 0) return const [];
    final q = ClarifyQuestion(
      ClarifyKind.addToList,
      chat.topics.first,
      const [],
      what: '$asked',
    );
    return Clarifier.answered(chat.id).contains(q.id) ? const [] : [q];
  }

  /// "Add it to your list?" answered: yes puts the question on the
  /// appointment list with what it is about; no leaves it off.
  Future<void> _answerAddToList(
    Chat chat,
    ClarifyQuestion q,
    ClarifyAnswer a,
    String languageCode,
  ) async {
    final own = Database.getMessagesForChat(
      chat.id,
    ).where((m) => m.isByUser).toList();
    final index = int.tryParse(q.what ?? '') ?? own.length - 1;
    if (index < 0 || index >= own.length) return;
    final message = own[index];
    final inResponseTo = own.last.key.toString();
    if (a != ClarifyAnswer.addYes) {
      await AppointmentPreps.notList(message.content);
      await addAIResponse(
        chat.id,
        _assistant.notAddedToList(),
        inResponseToId: inResponseTo,
      );
      return;
    }
    final parts = QuestionRouter.split(message.content);
    // Next to a question about the journal, only the one the app couldn't
    // answer goes on the list.
    final others = [
      for (final q in QuestionRouter.otherQuestions(
        message.content,
        now: message.timestamp,
      ))
        if (await _assistant.otherQuestionAnswer(q, languageCode) == null) q,
    ];
    var question =
        (others.isNotEmpty
                ? others.join('? ')
                : parts.question.isEmpty
                ? message.content
                : parts.question)
            .trim();
    if (question.isNotEmpty) {
      question = question[0].toUpperCase() + question.substring(1);
    }
    final point = QuestionContext.withContext(
      question,
      at: message.timestamp,
      chats: Database.getAllChats(),
      textOf: userWords,
      translate: _assistant.translate,
      locale: languageCode,
    );
    final prep = AppointmentPreps.load();
    if (prep != null && !prep.points.any((p) => p.text == point)) {
      await AppointmentPreps.save(
        prep.copyWith(
          points: [
            PrepPoint(
              id: AppointmentPreps.newId(),
              text: point,
              kind: PrepKind.question,
              top: true,
            ),
            ...prep.points,
          ],
        ),
      );
    }
    // Without a list yet, the list is made from the entries when it is
    // first opened, and this question is on it (AppointmentPreps.suggest).
    await addAIResponse(
      chat.id,
      _assistant.addedToList(point),
      inResponseToId: inResponseTo,
    );
  }

  /// The user answered [q]: the entry changes and the answer is remembered.
  /// For the panic question, the app answers too: "noted as panic" with the
  /// signs that need the emergency number, or "then please don't wait".
  Future<ChatWithMessages> answerQuestion(
    String chatId,
    ClarifyQuestion q,
    ClarifyAnswer a, {
    String languageCode = 'en',
  }) async {
    final chat = Database.getChatById(chatId);
    if (chat == null) throw Exception('Chat not found');
    await Clarifier.apply(chat, q, a, languageCode: languageCode);
    if (q.what == MapQuestions.painWhere && a.marks.isNotEmpty) {
      await _placePain(chatId, q.topic, a.marks, languageCode);
    }
    if (q.kind == ClarifyKind.addToList) {
      await _answerAddToList(chat, q, a, languageCode);
    }
    if (q.kind == ClarifyKind.alarmNow) {
      // Yes: the emergency advice. No: logged without an alarm, with a
      // dated note on the entry.
      final own = Database.getMessagesForChat(
        chatId,
      ).where((m) => m.isByUser).toList();
      final yes = a == ClarifyAnswer.alarmYes;
      await AlarmReview.answerNow(chatId, yes: yes, userMessages: own.length);
      await addAIResponse(
        chatId,
        _assistant.alarmNowAnswer(yes: yes),
        inResponseToId: own.isEmpty ? '' : own.last.key.toString(),
      );
    }
    if (q.kind == ClarifyKind.soreness) {
      final messages = Database.getMessagesForChat(chatId);
      final own = messages.where((m) => m.isByUser).toList();
      final inResponseTo = own.isEmpty ? '' : own.last.key.toString();
      if (a == ClarifyAnswer.painOrInjury) {
        // Pain after all: one question about what it is like; the advice
        // comes with the answer, as for any complaint.
        final updated = Database.getChatById(chatId)!;
        final names = [
          for (final t in updated.topics)
            if (ComplaintCounts.isComplaint(t)) t.label((k) => k).toLowerCase(),
        ];
        await addAIResponse(
          chatId,
          _assistant.sorenessIsPain(names, languageCode),
          inResponseToId: inResponseTo,
        );
      } else {
        await addAIResponse(
          chatId,
          _assistant.sorenessAnswer(unsure: a == ClarifyAnswer.notSure),
          inResponseToId: inResponseTo,
        );
      }
    }
    return getChatWithMessages(chatId);
  }

  /// "Pain" or "Injury" placed on the body map: the complaint becomes
  /// that part's ("Knee pain"), as the Fix on the receipt would, and its
  /// answers move with it. What the marks already say (the side of a
  /// knee, where in the back) is kept for the new complaint too, without
  /// asking. The chest is left as it is.
  Future<Topic> _placePain(
    String chatId,
    Topic topic,
    List<BodyMark> marks,
    String languageCode,
  ) async {
    final refined = MapQuestions.refined(topic, marks, languageCode);
    if (refined == null) return topic;
    final from = ComplaintCounts.keyOf(topic);
    final to = ComplaintCounts.keyOf(refined);
    if (from == to) return topic;
    await SymptomDetails.moveKey(chatId, from, to);
    await correctItem(chatId, ReceiptCorrection(topic, renamed: refined));
    final chat = Database.getChatById(chatId);
    if (chat == null) return refined;
    for (final (question, answer) in MapQuestions.implied(refined, marks)) {
      await SymptomDetails.record(chat, to, question, answer, marks: marks);
    }
    return refined;
  }

  /// [severity] only when the user set it: it is then their rating of the
  /// main complaint, also when the app had estimated the same number.
  Future<ChatWithMessages> updateDetails(
    String chatId, {
    String? title,
    int? severity,
  }) async {
    final chat = Database.getChatById(chatId);
    if (chat == null) throw Exception('Chat not found');
    await Database.updateChat(
      chat.copyWith(
        title: (title == null || title.trim().isEmpty) ? null : title.trim(),
        severity: severity,
        ratings: severity != null && chat.isClassified
            ? {
                ...chat.ratings,
                ComplaintCounts.keyOf(chat.topics.first): severity.clamp(0, 10),
              }
            : null,
      ),
    );
    return getChatWithMessages(chatId);
  }

  // ------------------------------------------- another date for an entry

  /// Corrects [chatId]: another date and time ([at]: not in the future,
  /// and as far back as an entry can be written), other first [words], or
  /// both. Everything read per day or from the words (History, the day,
  /// streaks, reports) follows, and so does what was stored from them.
  Future<ChatWithMessages> changeEntry(
    String chatId, {
    DateTime? at,
    String? words,
    String languageCode = 'en',
  }) => Database.oneAtATime(
    () =>
        _changeEntry(chatId, at: at, words: words, languageCode: languageCode),
  );

  Future<ChatWithMessages> _changeEntry(
    String chatId, {
    required DateTime? at,
    required String? words,
    required String languageCode,
  }) async {
    final chat = Database.getChatById(chatId);
    if (chat == null) throw Exception('Chat not found');
    final text = words?.trim();
    final first = Database.getMessagesForChat(
      chatId,
    ).where((m) => m.isByUser).firstOrNull;
    if (text != null && (text.isEmpty || first == null)) {
      throw ArgumentError.value(words, 'words', 'an entry needs words');
    }
    final newDate = at != null && at != chat.createdAt;
    if (newDate && !EntryMove.allowed(chat, at, clock.now())) {
      throw ArgumentError.value(at, 'at', 'not a day this entry can have');
    }
    final newWords = text != null && text != first!.content;
    if (!newDate && !newWords) return getChatWithMessages(chatId);
    return _change(chatId, {
      if (newDate) 'at': at.toIso8601String(),
      if (newWords) 'words': text,
      'lang': languageCode,
    });
  }

  /// Runs one [change] of an entry. How everything was is kept until it is
  /// done: put back when it fails, or by [finishChanges] when the app was
  /// closed halfway.
  Future<ChatWithMessages> _change(
    String chatId,
    Map<String, Object?> change,
  ) async {
    final chat = Database.getChatById(chatId)!;
    final to = DateTime.tryParse('${change['at']}');
    final before = EntryRecord.of(
      chatId,
      days: {
        for (final m in Database.getMessagesForChat(chatId))
          Days.start(m.timestamp),
        if (to != null)
          for (final m in Database.getMessagesForChat(chatId))
            Days.start(m.timestamp.add(to.difference(chat.createdAt))),
        ?(to == null ? null : Days.start(to)),
      },
    );
    await EntryCorrections.setPending(chatId, {...change, 'was': before});
    try {
      await _runChange(chatId, change);
    } catch (_) {
      await EntryRecord.restore(chatId, before);
      await _changeDone(chatId);
      rethrow;
    }
    await _changeDone(chatId);
    await _afterChange(
      chatId,
      wasToday: _isToday(chat.createdAt),
      reworded: change['words'] != null,
      languageCode: '${change['lang'] ?? 'en'}',
    );
    return getChatWithMessages(chatId);
  }

  /// Nothing is left to finish or put back: the old words go, from the
  /// files too.
  Future<void> _changeDone(String chatId) async {
    await EntryCorrections.setPending(chatId, null);
    await Database.dropOldWords();
    _piecesChanged();
  }

  Future<void> _runChange(String chatId, Map<String, Object?> change) async {
    final lang = '${change['lang'] ?? 'en'}';
    if (DateTime.tryParse('${change['at']}') case final at?) {
      final chat = Database.getChatById(chatId)!;
      final notes = _dateNotes(chat, lang);
      final linked = EntryLinks.around(chatId);
      await EntryMove.run(chat, at, now: clock.now(), safety: _safety);
      await _replaceNotes(chatId, notes, lang);
      // It can't be an update of an entry that comes later: its reply said
      // it was.
      for (final c in linked) {
        final now = Database.getChatById(c.id);
        if (now != null && c.continuesId != null && now.continuesId == null) {
          await _answerAgain(now, lang);
        }
      }
    }
    if (change['words'] case final String words) {
      await _reword(chatId, words, lang);
    }
  }

  /// Puts [words] in the place of the entry's first ones and reads it
  /// again as a new entry is read: complaints, levels, the first reply
  /// with its safety advice. Medicines, exercise and readings are always
  /// read from the words. What the user set by hand stays: complaints they
  /// rated, answered about, added or agreed with, and what they took off
  /// does not come back.
  Future<void> _reword(String chatId, String words, String lang) async {
    final before = Database.getChatById(chatId)!;
    final messages = Database.getMessagesForChat(chatId);
    final first = messages.firstWhere((m) => m.isByUser);
    final old = first.content;
    final earlier = before.continuesId == null
        ? null
        : Database.getChatById(before.continuesId!);
    final note = earlier == null ? null : EntryLinks.noteIn(earlier, before);

    // What the old words gave by themselves, to tell what the user changed.
    final asRead = await _readAgain(before, lang);

    first.content = words;
    await first.save();
    final checkIns = CheckInRepository();
    if (!_safety.aboutChild(old)) {
      final l = Levels.read(old);
      await checkIns.takeBackLevels(
        first.timestamp,
        mood: l.mood,
        energy: l.energy,
        sleep: l.sleep,
        said: EntryMove.levelsOn(first.timestamp, _safety),
      );
    }
    if (!_safety.aboutChild(words)) {
      final l = Levels.read(words);
      await checkIns.addMissingLevels(
        first.timestamp,
        mood: l.mood,
        energy: l.energy,
        sleep: l.sleep,
      );
    }
    // An alarm the user put aside was about the old words.
    if (_safety.assess(words) != SafetyLevel.none) {
      await AlarmReview.restore(chatId, null);
    }
    // "Do you have it now?" was about the old words.
    if (AlarmReview.pending(chatId) &&
        _safety.assessAll(
              PeriodFacts.ownMessages(messages).map((m) => m.content),
            ) ==
            SafetyLevel.none) {
      await AlarmReview.restore(chatId, null);
    }
    // A remark that was not there before is checked on again.
    if (_safety.assess(words) == SafetyLevel.crisis &&
        _safety.assess(old) != SafetyLevel.crisis) {
      await CrisisFollowUp.markDue(chatId);
    }

    // Still an update of the earlier entry, or not any more.
    var goesOn = earlier;
    if (earlier != null) {
      final target =
          _safety.assess(words) == SafetyLevel.none &&
              !_safety.aboutChild(words)
          ? await _assistant.updateTarget(words, [
              earlier,
            ], now: before.createdAt)
          : null;
      if (target == null) {
        goesOn = null;
        await note?.delete();
      } else if (note != null) {
        note.content = EntryLinks.noteOf(words);
        await note.save();
      }
    }

    final read = await _readAgain(
      Chat.fromJson({...before.toJson(), 'continuesId': goesOn?.id}),
      lang,
    );
    final chat = await _keepOwn(
      before,
      asRead: asRead.chat,
      read: read.chat,
      title: asRead.titles.contains(before.title)
          ? read.titles.first
          : before.title,
      aboutChild: _safety.aboutChild(words),
    );
    await Database.updateChat(chat);
    // What a model read in the old words; it reads the new ones in turn.
    if (EntryThings.all().containsKey(chatId)) {
      await EntryThings.save(chatId, 0, const []);
    }

    await _answerAgain(chat, lang);
    await _laterUpdates(chat, was: before, lang: lang);
  }

  /// Writes the first reply of [chat] again, for its first words and the
  /// entry it goes on with as they are now.
  Future<void> _answerAgain(Chat chat, String lang) async {
    final messages = Database.getMessagesForChat(chat.id);
    final first = messages.firstWhere((m) => m.isByUser);
    final reply = messages.where((m) => !m.isByUser).firstOrNull;
    final earlier = chat.continuesId == null
        ? null
        : Database.getChatById(chat.continuesId!);
    final turn =
        ChatTurn(
            chat: chat,
            userMessage: first,
            languageCode: lang,
            earlier: earlier,
            retry: true,
            replaces: reply?.content ?? '',
          )
          ..outcome = earlier == null
              ? null
              : PeriodFacts.outcomeOfText(first.content);
    await _safetyStep(turn);
    turn.history = [first];
    await _replyStep(turn);
    await _timelineStep(turn);
    if (reply == null) {
      await addAIResponse(
        chat.id,
        _replyText(turn),
        inResponseToId: first.key.toString(),
      );
    } else {
      reply.content = _replyText(turn);
      await reply.save();
    }
    await _keepCare(turn);
  }

  /// The entries that went on with [chat]: still updates of it after its
  /// words changed (then their reply names it as it is now), or not.
  Future<void> _laterUpdates(
    Chat chat, {
    required Chat was,
    required String lang,
  }) async {
    Set<String> keys(Chat c) => {
      for (final t in c.topics) ComplaintCounts.keyOf(t),
    };
    for (final later in EntryLinks.around(chat.id)) {
      if (later.continuesId != chat.id) continue;
      final words = Database.getMessagesForChat(
        later.id,
      ).where((m) => m.isByUser).firstOrNull?.content;
      if (words == null) continue;
      final still =
          keys(chat).containsAll(keys(was)) ||
          await _assistant.updateTarget(words, [chat], now: later.createdAt) !=
              null;
      if (!still) {
        await EntryLinks.cut(chat, later);
      } else if (chat.title == was.title) {
        continue;
      }
      await _answerAgain(Database.getChatById(later.id)!, lang);
    }
  }

  /// The entry [chat] as its words are read now, stored, without anything
  /// the user set; and the titles the app can have given it, first the one
  /// a new entry gets.
  Future<({Chat chat, List<String> titles})> _readAgain(
    Chat chat,
    String lang,
  ) async {
    final own = [
      for (final m in PeriodFacts.ownMessages(
        Database.getMessagesForChat(chat.id),
      ))
        m.content,
    ];
    // An entry of the user's own that later mentions a child stays theirs.
    final all = own.join('\n');
    final words = _safety.aboutChild(all) && !_safety.aboutChild(own.first)
        ? own.first
        : all;
    final c = await _assistant.classify(
      words,
      languageCode: lang,
      useModel: false,
    );
    // An entry is named after its first message, whatever is added later.
    final alone = own.length == 1
        ? c
        : await _assistant.classify(
            own.first,
            languageCode: lang,
            useModel: false,
          );
    final titles = [
      ?alone.title,
      AssistantService.fallbackTitle(own.first),
      ?c.title,
    ];
    var read = Chat(
      id: chat.id,
      title: titles.first,
      createdAt: chat.createdAt,
      updatedAt: chat.updatedAt,
      visible: chat.visible,
      domainId: c.domain.id,
      tag: c.tag,
      severity: c.severity,
      symptoms: c.symptoms,
      continuesId: chat.continuesId,
    ).copyWith(otherTopics: c.others);
    final earlier = chat.continuesId == null
        ? null
        : Database.getChatById(chat.continuesId!);
    if (earlier != null) read = _sameEpisode(read, earlier, lang);
    await Database.updateChat(read);
    read = await _applyLearned(read, words, lang);
    read = await _splitGuesses(read);
    if (_safety.assessAll(own) == SafetyLevel.none) {
      read = await _noteGood(read, words, lang);
    }
    return (chat: read, titles: titles);
  }

  /// [read] (the new words) with what the user set on [before], whose old
  /// words were read as [asRead].
  Future<Chat> _keepOwn(
    Chat before, {
    required Chat asRead,
    required Chat read,
    required String title,
    required bool aboutChild,
  }) async {
    String key(Topic t) => ComplaintCounts.keyOf(t);
    Iterable<Topic> real(Iterable<Topic> l) =>
        l.where((t) => t.domain != HealthDomain.general);
    final had = {for (final t in before.topics) key(t)};
    final decided = before.classificationConfirmed;
    // A later message named it: the first words don't take it away.
    final later = PeriodFacts.ownMessages(
      Database.getMessagesForChat(before.id),
    ).skip(1).map((m) => m.content).join('\n');
    final own = {
      ...before.ratings.keys,
      ...EntryCorrections.pinned(before.id),
      for (final d in SymptomDetails.forChat(before.id)) d.key,
      if (decided) ...had,
      if (later.isNotEmpty)
        for (final t in before.topics)
          if (ComplaintCounts.isAbout(later, t)) key(t),
    };
    // Taken off, given another name, or a guess answered with "no".
    final off = {
      if (decided) ...[
        for (final t in real(asRead.topics))
          if (!had.contains(key(t))) key(t),
        for (final g in asRead.guessTopics)
          if (!had.contains(key(g)) &&
              !before.guessTopics.any((b) => key(b) == key(g)))
            key(g),
      ],
    };
    final kept = [
      for (final t in real(before.topics))
        if (own.contains(key(t))) t,
    ];
    final keptKeys = {for (final t in kept) key(t)};
    final fresh = [
      for (final t in real(read.topics))
        if (!keptKeys.contains(key(t)) && !off.contains(key(t))) t,
    ];
    // The order the user agreed with, else that of the words.
    final topics = decided
        ? [...kept, ...fresh]
        : [
            for (final t in real(read.topics))
              if (keptKeys.contains(key(t)))
                kept.firstWhere((k) => key(k) == key(t))
              else if (!off.contains(key(t)))
                t,
            for (final t in kept)
              if (!read.topics.any((r) => key(r) == key(t))) t,
          ];
    // "About a child", a question about the journal: no complaint, but what
    // the entry is. A child's entry is that first of all, so nothing in it
    // counts for the user.
    final what = read.topics.first;
    final general = what.domain == HealthDomain.general;
    if (topics.isEmpty || general && (aboutChild || !decided && kept.isEmpty)) {
      topics.insert(0, general ? what : const Topic(HealthDomain.general, ''));
    }
    final keys = {for (final t in topics) key(t)};
    return Chat(
      id: before.id,
      title: title,
      createdAt: before.createdAt,
      updatedAt: clock.now(),
      visible: before.visible,
      domainId: topics.first.domain.id,
      tag: topics.first.tag,
      classificationConfirmed: decided,
      severity: before.ratings[key(topics.first)] ?? read.severity,
      symptoms: read.symptoms,
      continuesId: read.continuesId,
      ratings: before.ratings,
    ).copyWith(
      otherTopics: topics.skip(1).toList(),
      guessTopics: [
        for (final g in read.guessTopics)
          if (!keys.contains(key(g)) && !off.contains(key(g))) g,
      ],
      conditionLinks: {
        for (final e in {
          ...read.conditionLinks,
          ...before.conditionLinks,
        }.entries)
          if (keys.contains(e.key)) e.key: e.value,
      },
    );
  }

  /// At app start: a change the app was closed in the middle of is put
  /// back as it was, and then done again.
  Future<void> finishChanges() => Database.oneAtATime(_finishChanges);

  Future<void> _finishChanges() async {
    for (final MapEntry(key: id, value: change)
        in EntryCorrections.pending().entries) {
      try {
        if (Database.getChatById(id) == null) {
          await EntryCorrections.setPending(id, null);
          continue;
        }
        if (change['was'] case final Map was) {
          await EntryRecord.restore(id, was.cast<String, Object?>());
        }
        await _change(id, {...change}..remove('was'));
      } catch (e) {
        debugPrint('Entry change not finished: $e');
      }
    }
  }

  static bool _isToday(DateTime d) => Days.start(d) == Days.start(clock.now());

  /// The nudge of the next morning belongs to an entry of today, and to
  /// what it is about now.
  Future<void> _afterChange(
    String chatId, {
    required bool wasToday,
    required bool reworded,
    required String languageCode,
  }) async {
    final chat = Database.getChatById(chatId);
    if (chat == null) return;
    final today = _isToday(chat.createdAt);
    if (wasToday && (!today || reworded)) await _onEntryDeleted?.call(chatId);
    if (today && (!wasToday || reworded)) _onEntryLogged?.call(chat);
    // What the built-in lists can't read in the new words, as on saving.
    if (reworded) _refineLater(chatId, languageCode);
  }

  /// The lines of the first reply that depend on the date: "Your headache
  /// is back. Last time was 20 Dec."
  List<String> _dateNotes(Chat chat, String languageCode) {
    final items =
        timeline(
          since: chat.createdAt.subtract(const Duration(days: 30)),
        ).byEntry[chat.id]?.values ??
        const <TimelineItem>[];
    return [if (items.isNotEmpty) ?_assistant.courseNote(items, languageCode)];
  }

  Future<void> _replaceNotes(
    String chatId,
    List<String> before,
    String languageCode,
  ) async {
    final note = before.firstOrNull;
    final reply = Database.getMessagesForChat(
      chatId,
    ).where((m) => !m.isByUser).firstOrNull;
    if (note == null || reply == null || !reply.content.startsWith(note)) {
      return;
    }
    final now = _dateNotes(
      Database.getChatById(chatId)!,
      languageCode,
    ).firstOrNull;
    final rest = reply.content.substring(note.length).trimLeft();
    final text = [?now, if (rest.isNotEmpty) rest].join('\n\n');
    if (text.isEmpty || text == reply.content) return;
    reply.content = text;
    await reply.save();
  }

  /// Generates and stores a summary for reports.
  Future<ChatWithMessages> summarize(
    String chatId, {
    required String languageCode,
  }) async {
    final current = await getChatWithMessages(chatId);
    final summary = await _assistant.summarize(
      chat: current.chat,
      history: current.messages,
      languageCode: languageCode,
    );
    await Database.updateChat(current.chat.copyWith(summary: summary));
    return getChatWithMessages(chatId);
  }

  /// Summaries built from the user's own words, for entries without one.
  Map<String, String> fallbackSummaries() => {
    for (final chat in Database.getAllChats())
      chat.id: AssistantService.localSummary(
        Database.getMessagesForChat(chat.id),
      ),
  };

  /// After a change of it that is under way, so nothing puts it back.
  Future<void> deleteChat(String chatId) => Database.oneAtATime(() async {
    await Database.deleteChat(chatId);
    await _onEntryDeleted?.call(chatId);
  });
}
