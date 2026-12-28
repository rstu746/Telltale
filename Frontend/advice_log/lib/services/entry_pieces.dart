import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/body_map/body_marks.dart';
import 'package:advice_log/services/body_map/map_questions.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/entry_receipt.dart';
import 'package:advice_log/services/patterns/quick_things.dart';
import 'package:advice_log/services/patterns/things.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/symptom_details.dart';

/// What one piece of an entry is.
enum PieceKind {
  /// A complaint ("Headache").
  complaint,

  /// How bad a complaint was (0–10, said in words).
  severity,

  /// What a complaint was like, from the vetted questions: where, what it
  /// felt like, what came with it, when it started, how long it lasts,
  /// what the user was doing ([SymptomDetails]).
  detail,

  /// A thing of the day: water, sleep, coffee, a skipped meal ([QuickThings]
  /// and the things the words or the model read).
  thing,
  medicine,
  activity,
  reading,
}

/// One piece of an entry, as the receipt shows it: something the user can
/// see, tap and change. A piece with an [ask] is still empty: one of the
/// app's questions ("How bad? —"), highlighted until answered or skipped.
class EntryPiece {
  const EntryPiece({
    required this.id,
    required this.kind,
    this.topic,
    this.question,
    this.value,
    this.text,
    this.severity,
    this.thingKey,
    this.medicine,
    this.activity,
    this.minutes,
    this.reading,
    this.ask,
    this.askSeverity = false,
    this.fromModel = false,
    this.marks = const [],
  });

  /// Stable across rebuilds: what animates in, and what stays put.
  final String id;
  final PieceKind kind;

  /// The complaint the piece belongs to.
  final Topic? topic;

  /// Where on the head or body map, for a "where" detail marked there.
  final List<BodyMark> marks;

  /// A [DetailQuestion.id] for details; the [QuickThing.id] for a thing of
  /// the day that is one of the quick ones.
  final String? question;

  /// The detail's option id, or the [QuickChoice.id] of a thing.
  final String? value;

  /// The user's own words for "Something else…".
  final String? text;
  final int? severity;

  /// A thing of the day the words or the model read that is not one of
  /// the quick ones ("late_meal").
  final String? thingKey;
  final String? medicine;
  final Activity? activity;
  final int? minutes;
  final Reading? reading;

  /// The question this empty piece stands for.
  final ClarifyQuestion? ask;

  /// "How bad? —": the receipt's own question.
  final bool askSeverity;

  /// Read in the background by the on-device model.
  final bool fromModel;

  bool get isAsk => ask != null || askSeverity;

  String? get key => topic == null ? null : ComplaintCounts.keyOf(topic!);
}

/// Something that can be added to an entry: a detail of a complaint the
/// entry doesn't have yet, or another kind of piece.
class AddOption {
  const AddOption(this.kind, {this.topic, this.question});

  final PieceKind kind;
  final Topic? topic;

  /// The [DetailQuestion.id], or the [QuickThing.id] for a thing.
  final String? question;

  String get id => '${kind.name}:${question ?? ''}';
}

/// One complaint with its pieces.
class ComplaintPieces {
  const ComplaintPieces({
    required this.item,
    required this.pieces,
    required this.addable,
  });

  /// The complaint as the receipt stores it.
  final ReceiptItem item;

  /// How bad, then what it was like (asked ones highlighted, last).
  final List<EntryPiece> pieces;

  /// What is relevant for this complaint and still missing.
  final List<AddOption> addable;

  Topic get topic => item.topic!;
  String get key => ComplaintCounts.keyOf(topic);
}

/// Every piece of one entry, from where each is kept: the complaints and
/// their ratings in the entry, what they were like in [SymptomDetails],
/// the day's things in [EntryThings] (and the words), medicines, exercise
/// and readings from the words with what was changed on the receipt
/// ([EntryCorrections]). Nothing here is stored twice.
class EntryPieces {
  const EntryPieces({
    required this.complaints,
    required this.day,
    required this.medicines,
    required this.activities,
    required this.readings,
    required this.addable,
  });

  final List<ComplaintPieces> complaints;

  /// Things of the day.
  final List<EntryPiece> day;
  final List<EntryPiece> medicines;
  final List<EntryPiece> activities;
  final List<EntryPiece> readings;

  /// Entry-wide pieces that can be added: a thing of the day not there
  /// yet, a medicine, exercise, a reading.
  final List<AddOption> addable;

  /// At most this many empty, highlighted pieces at once.
  static const int maxAsks = 2;

  /// The questions in [EntryPiece.ask] and [EntryPiece.askSeverity] now.
  List<EntryPiece> get asks => [
    for (final c in complaints)
      for (final p in c.pieces)
        if (p.isAsk) p,
    for (final p in day)
      if (p.isAsk) p,
  ];

  bool get isEmpty =>
      complaints.isEmpty &&
      day.isEmpty &&
      medicines.isEmpty &&
      activities.isEmpty &&
      readings.isEmpty;

  /// The first open question answered on the body map: the map opens by
  /// itself for it once the entry is saved.
  EntryPiece? get mapAsk => [
    for (final c in complaints)
      for (final p in c.pieces)
        if (p.isAsk && MapQuestions.uses(p.question)) p,
  ].firstOrNull;

  /// The detail questions whose answer says where.
  static const Set<String> whereQuestions = {
    'headache_where',
    'belly_where',
    'back_where',
    'neck_where',
    'joint_side',
    'rash_where',
    MapQuestions.painWhere,
  };

  /// The questions about [t] the user can answer by tapping, most telling
  /// first: what [SymptomDetails] asks about it, when in the day it came
  /// on, and what they were doing. None for what the alarm flow handles.
  static List<DetailQuestion> questionsFor(Topic t) {
    final asks = SymptomDetails.questionsFor(t);
    if (asks.isEmpty && !SymptomDetails.asksAbout(t)) return const [];
    return [
      for (final q in asks)
        if (q.id != SymptomDetails.started.id &&
            q.id != SymptomDetails.lasts.id)
          q,
      SymptomDetails.timeOfDay,
      SymptomDetails.started,
      if (asks.contains(SymptomDetails.lasts)) SymptomDetails.lasts,
      SymptomDetails.contextQuestion,
    ];
  }

  /// The quick kind and choice a thing key read in the words stands for:
  /// "little_water" → water / water_little.
  static ({QuickThing kind, QuickChoice choice})? quickOf(Set<String> keys) {
    ({QuickThing kind, QuickChoice choice})? best;
    var bestSize = 0;
    for (final k in QuickThings.all) {
      for (final c in k.choices) {
        if (c.things.isEmpty || !c.things.every(keys.contains)) continue;
        if (c.things.length > bestSize) {
          best = (kind: k, choice: c);
          bestSize = c.things.length;
        }
      }
    }
    return best;
  }

  /// Thing keys the exercise pieces already show.
  static const Set<String> _activityThings = {
    'running',
    'walking',
    'cycling',
    'swimming',
    'gym',
    'yoga',
    'team_sport',
    'exercise',
  };

  /// The pieces of an entry.
  ///
  /// [receipt] is what was stored from it; [details] what the user told
  /// about its complaints; [tapped] the quick choices tapped for its day;
  /// [wordThings] the things its words name and [modelThings] what the
  /// model read; [removedThings] the things taken off. [asks] are the open
  /// questions (detail and day ones are folded in; at most [maxAsks] are
  /// highlighted, "How bad?" first).
  static EntryPieces of({
    required EntryReceipt receipt,
    List<SymptomDetail> details = const [],
    List<String> tapped = const [],
    List<Thing> wordThings = const [],
    List<Thing> modelThings = const [],
    Set<String> removedThings = const {},
    List<ClarifyQuestion> asks = const [],
  }) {
    // The highlighted questions: the receipt's "How bad?" first, then the
    // detail and day questions, two at most.
    final main = receipt.complaints.firstOrNull;
    // "Where does it hurt?" for a pain that names no place goes first: the
    // place names the complaint.
    final folded = <({String? key, ClarifyQuestion? q})>[
      for (final q in asks)
        if (q.kind == ClarifyKind.detail && q.what == MapQuestions.painWhere)
          (key: q.key, q: q),
      if (receipt.followUp == ReceiptFollowUp.severity && main != null)
        (key: main.key, q: null),
      // Then where it is on the map, before the rest.
      for (final q in asks)
        if (q.kind == ClarifyKind.detail &&
            q.what != MapQuestions.painWhere &&
            MapQuestions.uses(q.what))
          (key: q.key, q: q),
      for (final q in asks)
        if ((q.kind == ClarifyKind.detail && !MapQuestions.uses(q.what)) ||
            q.kind == ClarifyKind.dayThing)
          (key: q.key, q: q),
    ].take(maxAsks).toList();

    final complaints = <ComplaintPieces>[];
    for (final item in receipt.complaints) {
      final key = item.key!;
      final topic = item.topic!;
      final pieces = <EntryPiece>[];
      if (item.severity != null) {
        pieces.add(
          EntryPiece(
            id: 'sev:$key',
            kind: PieceKind.severity,
            topic: topic,
            severity: item.severity,
          ),
        );
      } else if (folded.any((f) => f.q == null && f.key == key)) {
        pieces.add(
          EntryPiece(
            id: 'sev:$key',
            kind: PieceKind.severity,
            topic: topic,
            askSeverity: true,
          ),
        );
      }
      final told = <String, SymptomDetail>{
        for (final d in details)
          if (d.key == key && d.isKnown) d.question: d,
      };
      final order = [
        ...questionsFor(topic).map((q) => q.id),
        for (final q in told.keys)
          if (!questionsFor(topic).any((x) => x.id == q)) q,
      ];
      // A place answers more than one question (where, which side): the
      // receipt shows it once, under the first.
      final placed = <List<BodyMark>>[];
      bool samePlace(List<BodyMark> a, List<BodyMark> b) =>
          a.length == b.length && a.every(b.contains) && b.every(a.contains);
      for (final q in order) {
        final d = told[q];
        if (d == null) continue;
        if (d.marks.isNotEmpty) {
          if (placed.any((m) => samePlace(m, d.marks))) continue;
          placed.add(d.marks);
        }
        pieces.add(
          EntryPiece(
            id: 'detail:$key:$q',
            kind: PieceKind.detail,
            topic: topic,
            question: q,
            value: d.answer,
            text: d.text,
            marks: d.marks,
          ),
        );
      }
      for (final f in folded) {
        final q = f.q;
        if (q == null || q.kind != ClarifyKind.detail || q.key != key) continue;
        if (told.containsKey(q.what)) continue;
        pieces.add(
          EntryPiece(
            id: 'detail:$key:${q.what}',
            kind: PieceKind.detail,
            topic: topic,
            question: q.what,
            ask: q,
          ),
        );
      }
      final shown = {for (final p in pieces) p.question};
      complaints.add(
        ComplaintPieces(
          item: item,
          pieces: pieces,
          addable: [
            if (item.severity == null &&
                !pieces.any((p) => p.kind == PieceKind.severity))
              AddOption(PieceKind.severity, topic: topic),
            for (final q in questionsFor(topic))
              if (!shown.contains(q.id) && !told.containsKey(q.id))
                AddOption(PieceKind.detail, topic: topic, question: q.id),
          ],
        ),
      );
    }

    // The day: what was tapped, what the words say and what the model
    // read, one piece per quick kind, then the other things.
    final day = <EntryPiece>[];
    final byKind = <String, EntryPiece>{};
    for (final c in tapped) {
      final kind = QuickThings.kindOf(c);
      if (kind == null) continue;
      byKind[kind] = EntryPiece(
        id: 'thing:$kind',
        kind: PieceKind.thing,
        question: kind,
        value: c,
      );
    }
    final read = <String, bool>{
      for (final t in wordThings)
        if (!removedThings.contains(t.key)) t.key: false,
      for (final t in modelThings)
        if (!removedThings.contains(t.key)) t.key: true,
    };
    final readKeys = read.keys.toSet();
    final usedKeys = <String>{};
    for (final k in QuickThings.all) {
      if (byKind.containsKey(k.id)) {
        usedKeys.addAll(k.choices.expand((c) => c.things));
        continue;
      }
      final keys = {
        for (final c in k.choices)
          for (final t in c.things)
            if (readKeys.contains(t)) t,
      };
      final match = quickOf(keys);
      if (match == null || match.kind.id != k.id) continue;
      usedKeys.addAll(k.choices.expand((c) => c.things));
      byKind[k.id] = EntryPiece(
        id: 'thing:${k.id}',
        kind: PieceKind.thing,
        question: k.id,
        value: match.choice.id,
        fromModel: keys.every((t) => read[t] ?? false),
      );
    }
    for (final k in QuickThings.all) {
      if (byKind[k.id] case final p?) day.add(p);
    }
    for (final e in read.entries) {
      if (usedKeys.contains(e.key) || _activityThings.contains(e.key)) {
        continue;
      }
      if (BuiltInThings.categoryOf(e.key) == null) continue;
      day.add(
        EntryPiece(
          id: 'thing:${e.key}',
          kind: PieceKind.thing,
          thingKey: e.key,
          fromModel: e.value,
        ),
      );
    }
    for (final f in folded) {
      final q = f.q;
      if (q == null || q.kind != ClarifyKind.dayThing) continue;
      if (byKind.containsKey(q.what)) continue;
      day.add(
        EntryPiece(
          id: 'thing:${q.what}',
          kind: PieceKind.thing,
          question: q.what,
          topic: q.topic,
          ask: q,
        ),
      );
    }

    final medicines = [
      for (final i in receipt.items)
        if (i.kind == ReceiptKind.medicine)
          EntryPiece(
            id: 'med:${(i.name ?? '').toLowerCase()}',
            kind: PieceKind.medicine,
            medicine: i.name,
          ),
    ];
    final activities = [
      for (final i in receipt.items)
        if (i.kind == ReceiptKind.activity)
          EntryPiece(
            id: 'act:${i.activity!.id}',
            kind: PieceKind.activity,
            activity: i.activity,
            minutes: i.minutes,
          ),
    ];
    final readings = [
      for (final l in receipt.readings)
        EntryPiece(
          id: 'rd:${l.reading.kind.name}:${l.reading.value}/${l.reading.lower}',
          kind: PieceKind.reading,
          reading: l.reading,
        ),
    ];
    return EntryPieces(
      complaints: complaints,
      day: day,
      medicines: medicines,
      activities: activities,
      readings: readings,
      addable: [
        for (final k in QuickThings.all)
          if (!byKind.containsKey(k.id))
            AddOption(PieceKind.thing, question: k.id),
        const AddOption(PieceKind.medicine),
        const AddOption(PieceKind.activity),
        const AddOption(PieceKind.reading),
      ],
    );
  }
}
