import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/stated_duration.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_severity.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:advice_log/services/entry_corrections.dart';
import 'package:advice_log/services/good_day.dart';
import 'package:advice_log/services/journal_exercise.dart';
import 'package:advice_log/services/medicine_mentions.dart';
import 'package:advice_log/services/reading_lines.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/packs/period.dart';
import 'package:advice_log/services/text_utils.dart';

/// What one chip on the receipt stands for.
enum ReceiptKind { complaint, guess, medicine, activity, period, goodDay }

/// Where a complaint stands: new, a new attack of something seen before,
/// going on since an earlier day, or part of a long-term condition.
enum EpisodeStatus { fresh, newAttack, continuing, condition }

/// The one thing the receipt may ask for.
enum ReceiptFollowUp { severity }

/// One stored item: a chip on the receipt.
class ReceiptItem {
  const ReceiptItem(
    this.kind, {
    this.topic,
    this.name,
    this.severity,
    this.status,
    this.since,
    this.stated,
    this.condition,
    this.activity,
    this.minutes,
  });

  final ReceiptKind kind;

  /// The complaint (complaints and guesses).
  final Topic? topic;

  /// A medicine's name as written, or a good day's label.
  final String? name;

  /// 0–10, as every screen reads it ([ComplaintSeverity.ofEntry]).
  final int? severity;

  final EpisodeStatus? status;

  /// When the episode started, for [EpisodeStatus.continuing].
  final DateTime? since;

  /// How long the user said a new complaint had been going on ("a week or
  /// two").
  final StatedDuration? stated;

  /// The long-term condition the complaint is part of.
  final String? condition;

  final Activity? activity;

  /// An activity's minutes; for the period item, its day ("day 2").
  final int? minutes;

  /// [ComplaintCounts.keyOf] of the complaint.
  String? get key => topic == null ? null : ComplaintCounts.keyOf(topic!);
}

/// The receipt that replaces the chat reply: exactly what was stored from
/// an entry. If it isn't on the receipt, it wasn't stored.
class EntryReceipt {
  const EntryReceipt({
    required this.at,
    required this.text,
    this.items = const [],
    this.guesses = const [],
    this.readings = const [],
    this.notLogged = const [],
    this.followUp,
    this.question = false,
  });

  /// When the entry was logged.
  final DateTime at;

  /// What the user wrote, message after message.
  final String text;

  /// Solid chips: these count.
  final List<ReceiptItem> items;

  /// Dotted chips ("Not sure: dizziness?"): counted nowhere until tapped.
  final List<ReceiptItem> guesses;

  final List<ReadingLine> readings;

  /// Symptoms the user said they don't have ("no chest pain").
  final List<String> notLogged;

  /// At most one chip asking for a missing field.
  final ReceiptFollowUp? followUp;

  /// A question to the app: no chips.
  final bool question;

  List<ReceiptItem> get complaints => [
    for (final i in items)
      if (i.kind == ReceiptKind.complaint) i,
  ];

  /// The receipt of [chat]. [words] is what the user wrote, message by
  /// message ([ComplaintTimeline.messageBreak] between them); [timeline]
  /// the entry's complaints on the timeline; [earlierReadings] what new
  /// readings are compared with.
  static EntryReceipt of(
    Chat chat, {
    required String words,
    Map<String, TimelineItem> timeline = const {},
    List<Reading> earlierReadings = const [],
    bool question = false,
    bool severitySkipped = false,
  }) {
    final plain = words.replaceAll(ComplaintTimeline.messageBreak, '\n');
    if (question) {
      return EntryReceipt(at: chat.createdAt, text: plain, question: true);
    }
    final complaints = <({String key, Topic topic})>[];
    for (final t in chat.topics) {
      if (!ComplaintCounts.isComplaint(t)) continue;
      final key = ComplaintCounts.keyOf(t);
      if (complaints.any((c) => c.key == key)) continue;
      complaints.add((key: key, topic: t));
    }
    // Only what the user rated. "Slightly dizzy" is no number, and has
    // already said how bad it was: that isn't asked again.
    final severity = ComplaintSeverity.ofEntry(
      chat,
      words,
      complaints,
      givenOnly: true,
    );
    final worded = ComplaintSeverity.ofEntry(chat, words, complaints);
    final items = <ReceiptItem>[
      for (final c in complaints)
        ReceiptItem(
          ReceiptKind.complaint,
          topic: c.topic,
          severity: severity[c.key],
          status: _status(chat, c.key, timeline[c.key]),
          since: timeline[c.key]?.course == Course.continuing
              ? timeline[c.key]!.episodeStart
              : null,
          stated: timeline[c.key]?.course == Course.continuing
              ? null
              : ComplaintTimeline.statedFor(c.key, words),
          condition: chat.conditionLinks[c.key],
        ),
    ];
    // The period item: a day, not a complaint ("no period yet" is none).
    if (Period.mentionsDay(plain) ||
        chat.topics.any((t) => Period.isDayTag(t.tag))) {
      items.add(
        ReceiptItem(ReceiptKind.period, minutes: Period.dayNumber(plain)),
      );
    }
    // What the user took off or added on the receipt counts too
    // ([EntryCorrections]).
    for (final name in EntryCorrections.medicinesOf(
      chat.id,
      MedicineMentions.inText(plain),
    )) {
      items.add(ReceiptItem(ReceiptKind.medicine, name: name));
    }
    for (final (activity, minutes) in EntryCorrections.activitiesOf(
      chat.id,
      JournalExercise.find(plain),
    )) {
      items.add(
        ReceiptItem(ReceiptKind.activity, activity: activity, minutes: minutes),
      );
    }
    final good = complaints.isEmpty ? GoodDay.labelFor(plain) : null;
    if (good != null) {
      items.add(ReceiptItem(ReceiptKind.goodDay, name: good));
    }
    final readings = ReadingLines.of(
      EntryCorrections.readingsOf(chat.id, Readings.find(plain)),
      earlier: earlierReadings,
    );
    final guesses = [
      for (final t in chat.guessTopics)
        if (!complaints.any((c) => c.key == ComplaintCounts.keyOf(t)))
          ReceiptItem(ReceiptKind.guess, topic: t),
    ];
    final notLogged = [
      for (final n in TextUtils.negatedSymptoms(plain))
        if (!complaints.any((c) => ComplaintCounts.isAbout(n, c.topic))) n,
    ];
    // One question at most, for a missing field. Never after a reading or
    // a good day (or a question, above).
    final main = items
        .where((i) => i.kind == ReceiptKind.complaint)
        .firstOrNull;
    final followUp =
        main != null &&
            worded[main.key] == null &&
            !severitySkipped &&
            readings.isEmpty &&
            good == null
        ? ReceiptFollowUp.severity
        : null;
    return EntryReceipt(
      at: chat.createdAt,
      text: plain,
      items: items,
      guesses: guesses,
      readings: readings,
      notLogged: notLogged,
      followUp: followUp,
    );
  }

  static EpisodeStatus _status(Chat chat, String key, TimelineItem? item) {
    if (chat.conditionLinks[key] != null) return EpisodeStatus.condition;
    return switch (item?.course) {
      Course.continuing => EpisodeStatus.continuing,
      Course.recurring => EpisodeStatus.newAttack,
      _ => EpisodeStatus.fresh,
    };
  }
}

/// Which complaints of an entry are sure and which are guesses: a
/// complaint the words don't name ("Not sure: dizziness?") is kept apart
/// and counted nowhere until the user taps it. The main complaint stays.
class TopicConfidence {
  /// [topics] split into the sure ones and the guesses, read against
  /// [words] (everything the user wrote in the entry). [guesses] made
  /// earlier are sure once the words name them. A complaint only named
  /// to say it isn't there ("no chest pain or dizziness") is dropped: it
  /// shows as "Not logged".
  static ({List<Topic> sure, List<Topic> guesses, List<Topic> dropped}) split(
    List<Topic> topics,
    String words, {
    List<Topic> guesses = const [],
  }) {
    final said = TextUtils.withoutNonComplaints(
      TextUtils.withoutNegatedLists(words),
    );
    final negated = TextUtils.negatedSymptoms(words);
    final sure = <Topic>[];
    // Its own words outside the "no ...": a Dizziness topic is not named
    // by "headache", though both are in the headache category.
    bool ownWords(Topic t) {
      final key = ComplaintCounts.keyOf(t);
      if (key.startsWith('body:')) return ComplaintCounts.isAbout(said, t);
      return [
        for (final w in TextUtils.normalize(t.tag).split(' '))
          if (w.length >= 4 && !_generic.contains(w)) w.substring(0, 4),
      ].any((stem) => RegExp('\\b$stem').hasMatch(said));
    }

    // Its category's words name it, unless another complaint of the same
    // category already took them: "headache" names the headache, not the
    // dizziness filed under the same category.
    bool named(Topic t) =>
        ComplaintCounts.isAbout(said, t) &&
        (!sure.any(
              (s) =>
                  s.domain == t.domain &&
                  ComplaintCounts.keyOf(s) != ComplaintCounts.keyOf(t),
            ) ||
            ownWords(t));

    bool denied(Topic t) =>
        negated.any((n) => ComplaintCounts.isAbout(n, t)) && !ownWords(t);
    final unsure = <Topic>[];
    final dropped = <Topic>[];
    for (final (i, t) in topics.indexed) {
      if (i == 0 ||
          !ComplaintCounts.isComplaint(t) ||
          ComplaintCounts.keyOf(t) == 'crisis') {
        sure.add(t);
      } else if (denied(t)) {
        dropped.add(t);
      } else if (named(t)) {
        sure.add(t);
      } else {
        unsure.add(t);
      }
    }
    for (final g in guesses) {
      if (sure.contains(g) || unsure.contains(g)) continue;
      if (denied(g)) continue;
      (named(g) ? sure : unsure).add(g);
    }
    return (sure: sure, guesses: unsure, dropped: dropped);
  }

  static const Set<String> _generic = {
    'pain',
    'ache',
    'aches',
    'problems',
    'upset',
    'feeling',
    'general',
  };
}

/// One change made on the receipt to one complaint.
class ReceiptCorrection {
  const ReceiptCorrection(
    this.topic, {
    this.renamed,
    this.remove = false,
    this.condition,
    this.severity,
    this.phrase,
  });

  /// The complaint as it was.
  final Topic topic;

  /// Its new name ("Period cramps, not Stomach upset").
  final Topic? renamed;

  final bool remove;

  /// The long-term condition it is part of; empty: none.
  final String? condition;

  /// 0–10.
  final int? severity;

  /// The user's own words for [renamed], to remember ("my cramps").
  final String? phrase;
}
