import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/body_map/body_marks.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/entry_corrections.dart';
import 'package:advice_log/services/readings.dart';

/// One change to one piece of an entry, from the receipt, History or the
/// Write sheet. Each is stored where that kind of piece already lives
/// (ChatRepository.editPiece).
sealed class PieceEdit {
  const PieceEdit();
}

/// How bad [topic] was, 0–10.
class SetSeverity extends PieceEdit {
  const SetSeverity(this.topic, this.value);
  final Topic topic;
  final int value;
}

/// "How bad? —" skipped: not asked again in this entry.
class SkipSeverity extends PieceEdit {
  const SkipSeverity();
}

/// What [topic] was like: [option] for [question] ([SymptomDetails]).
class SetDetail extends PieceEdit {
  const SetDetail(
    this.topic,
    this.question,
    this.option, {
    this.text,
    this.marks = const [],
  });
  final Topic topic;
  final String question;
  final String option;
  final String? text;

  /// Where on the head or body map, when it was marked there.
  final List<BodyMark> marks;
}

class RemoveDetail extends PieceEdit {
  const RemoveDetail(this.topic, this.question);
  final Topic topic;
  final String question;
}

/// A quick thing of the day: [choice] of kind [kind] ("water_little").
class SetThing extends PieceEdit {
  const SetThing(this.kind, this.choice);
  final String kind;
  final String choice;
}

/// A thing of the day taken off: a quick [kind] (what was tapped and what
/// the words or the model read for it), or one other [thingKey].
class RemoveThing extends PieceEdit {
  const RemoveThing({this.kind, this.thingKey});
  final String? kind;
  final String? thingKey;
}

/// A complaint the words didn't name (or one tapped on the Write sheet).
class AddComplaint extends PieceEdit {
  const AddComplaint(this.topic);
  final Topic topic;
}

class RemoveComplaint extends PieceEdit {
  const RemoveComplaint(this.topic);
  final Topic topic;
}

/// A medicine taken: [medicineId] when it is on the user's list (a dose
/// is marked), else just its [name].
class AddMedicine extends PieceEdit {
  const AddMedicine(this.name, {this.medicineId});
  final String name;
  final String? medicineId;
}

class RemoveMedicine extends PieceEdit {
  const RemoveMedicine(this.name);
  final String name;
}

class SetActivity extends PieceEdit {
  const SetActivity(this.activity, {this.minutes});
  final Activity activity;
  final int? minutes;
}

class RemoveActivity extends PieceEdit {
  const RemoveActivity(this.activity);
  final Activity activity;
}

class AddReading extends PieceEdit {
  const AddReading(this.reading);
  final ReadingCorrection reading;
}

class RemoveReading extends PieceEdit {
  const RemoveReading(this.reading);
  final Reading reading;
}

/// The arm, the time or the position of a blood pressure.
class SetReadingContext extends PieceEdit {
  const SetReadingContext(this.reading, {this.time, this.position, this.arm});
  final Reading reading;
  final ReadingTime? time;
  final ReadingPosition? position;
  final String? arm;
}

/// The answer to one of the app's questions shown as an empty piece.
class AnswerAsk extends PieceEdit {
  const AnswerAsk(this.question, this.answer);
  final ClarifyQuestion question;
  final ClarifyAnswer answer;
}

/// How one entry's pieces stood before an edit: undo puts them back.
class EntrySnapshot {
  const EntrySnapshot({
    required this.chat,
    this.details,
    this.taps = const [],
    this.corrections,
    this.answered = const {},
    this.doses = const [],
  });

  final Chat chat;
  final Object? details;
  final List<String> taps;
  final Map<String, Object?>? corrections;
  final Set<String> answered;

  /// Doses marked from the entry, with their medicine and time, so one
  /// taken back can be marked again.
  final List<({String medicineId, DateTime at, String doseId})> doses;
}

/// The pieces built on the Write sheet before saving: complaints with
/// what they were like, and medicines, exercise and readings. Things of
/// the day travel as [QuickThings] choices, mood and energy as a check-in,
/// as before.
class EntryDraft {
  const EntryDraft(this.edits);

  final List<PieceEdit> edits;

  bool get isEmpty => edits.isEmpty;

  /// The complaints tapped, in order.
  List<Topic> get complaints => [
    for (final e in edits)
      if (e is AddComplaint) e.topic,
  ];

  /// Words for an entry built by taps alone: its complaints, else a
  /// neutral line, in the user's language ([label] names a topic).
  String words(String Function(Topic) label, String Function(String key) tr) {
    final names = [for (final t in complaints) label(t)];
    if (names.isNotEmpty) return names.join(', ');
    final other = [
      for (final e in edits)
        if (e is AddMedicine)
          e.name
        else if (e is SetActivity)
          tr(e.activity.labelKey)
        else if (e is AddReading)
          tr('pieces.reading_kind.${e.reading.kind.name}'),
    ];
    return other.isEmpty ? tr('pieces.tapped_entry') : other.join(', ');
  }

  /// The entry as it is saved from the Write sheet: the typed [text] (or,
  /// with none, words for what was tapped), with each tapped reading
  /// written into the words, so it is read, and checked for a very high
  /// blood pressure, exactly as if typed. What the words cannot say (the
  /// arm, the time, the position) stays as a piece.
  ({String content, EntryDraft draft}) toSave(
    String text, {
    required String languageCode,
    required String Function(Topic) label,
    required String Function(String key) tr,
  }) {
    final readings = [
      for (final e in edits)
        if (e is AddReading) e.reading,
    ];
    final rest = EntryDraft([
      for (final e in edits)
        if (e is! AddReading) e,
    ]);
    final typed = text.trim();
    // A complaint in the user's own words is kept in the words.
    final own = [
      for (final t in rest.complaints)
        if (isFreeText(t)) label(t),
    ];
    final base = typed.isNotEmpty
        ? _sentences([typed, ...own])
        : rest.isEmpty
        ? ''
        : rest.words(label, tr);
    final said = [for (final r in readings) readingWords(r, languageCode)];
    final content = _sentences([if (base.isNotEmpty) base, ...said]);
    return (
      content: content,
      draft: EntryDraft([
        ...rest.edits,
        for (final r in readings)
          if (r.time != null || r.position != null || r.arm != null)
            SetReadingContext(
              Reading(r.kind, r.value, lower: r.lower),
              time: r.time,
              position: r.position,
              arm: r.arm,
            ),
      ]),
    );
  }

  /// Parts joined as sentences: "Headache. blood pressure 150/90".
  static String _sentences(List<String> parts) => parts.fold(
    '',
    (all, p) => all.isEmpty
        ? p
        : RegExp(r'[.!?]$').hasMatch(all)
        ? '$all $p'
        : '$all. $p',
  );

  /// "blood pressure 150/90", "hartslag 71": a reading as the built-in
  /// reader reads it.
  static String readingWords(ReadingCorrection r, String languageCode) {
    final nl = languageCode == 'nl';
    String n(double v) {
      final s = v == v.roundToDouble() ? '${v.round()}' : '$v';
      return nl ? s.replaceAll('.', ',') : s;
    }

    return switch (r.kind) {
      ReadingKind.bloodPressure =>
        '${nl ? 'bloeddruk' : 'blood pressure'} ${n(r.value)}/${n(r.lower ?? 0)}',
      ReadingKind.pulse => '${nl ? 'hartslag' : 'pulse'} ${n(r.value)}',
      ReadingKind.glucose => 'glucose ${n(r.value)}',
      ReadingKind.temperature =>
        '${nl ? 'temperatuur' : 'temperature'} ${n(r.value)}',
    };
  }

  /// A topic that is not one of the user's complaints: what the Write
  /// sheet's "Something else" typed.
  static bool isFreeText(Topic t) => t.domain == HealthDomain.general;
}
